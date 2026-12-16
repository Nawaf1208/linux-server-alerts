#!/bin/bash

set -euo pipefail


script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "$script_dir/.." && pwd)"


# Logging file
log_dir="$project_root/logs"
log_file="$log_dir/monitoring.log"

mkdir -p "$log_dir"
touch "$log_file"


log() {
	local level="$1"
	local message="$2"
	local timestamp
	timestamp="$(date +'%Y-%m-%d %H:%M:%S')"
	echo "$level [$timestamp] $message" | tee -a "$log_file"
}


# Configuration file
conf_file="$project_root/config/monitor.conf"

if [[ ! -f "$conf_file" ]]; then
	log "ERROR" "Config file missing: $conf_file"
	exit 1
fi


source "$conf_file"


# 3 checks in row
state_dir="$project_root/state"

mkdir -p "$state_dir"

consecutive_check() {
	local item="$1"
	local status="$2"
	local item_state_file="$state_dir/${item}.count"
	local count=0

	if [[ -f "$item_state_file" ]]; then
		read -r count < "$item_state_file" || true
		if [[ ! "$count" =~ ^[0-9]+$ ]]; then
			log "WARN" "Corrupted or Empty state file for $item ('$count'). Treating as 0" >&2
			count=0
		fi
	fi

	if [[ "$status" == "bad" ]]; then
		count=$((count + 1))
	else
		count=0
	fi

	printf '%s\n' "$count" > "${item_state_file}.tmp" && mv "${item_state_file}.tmp" "$item_state_file"
	echo "$count"
}


# Env file
env_file="$project_root/.env"

if [[ -f "$env_file" ]]; then
	source "$env_file"
else
	log "WARN" "Environment file missing: $env_file, Alerts can't be sent"
fi


# Slack Alert Sent
slack_alert() {
	local subject="$1"
	local message="$2"
	local host
	host=$(hostname)

	if [[ -z "${slack_webhook:-}" ]]; then
		log "WARN" "Slack Webhook URL not set, skipping alert"
		return 0
	fi

	local text="[$host] $subject: $message"
	text="${text//\\/\\\\}"
	text="${text//\"/\'}"
	text="${text//$'\n'/ }"

	if curl -sf -H 'Content-Type: application/json' --max-time 10 \
		--data "{\"text\":\"$text\"}" "$slack_webhook" > /dev/null; then
		log "INFO" "Slack alert sent: $subject"
	else
		log "ERROR" "Failed to send Slack alert: $subject"
	fi
}


# Gmail Alert Sent
gmail_alert() {
	local subject="$1"
	local message="$2"
	local host
	host=$(hostname)

	if [[ -z "${gmail_from:-}" || -z "${gmail_to:-}" || -z "${gmail_app_pw:-}" ]]; then
		log "WARN" "Gmail credentials not set, skipping gmail alert"
		return 0
	fi

	# Strips all \r and \n characters from $SUBJECT
	local clean_subject="${subject//[$'\r\n']/ }"

	local gmail_data
	gmail_data="$(printf '%s\n' \
		"From: $gmail_from" \
		"To: $gmail_to" \
		"Subject: [$host] $clean_subject" \
		"" \
		"$message")"

	if curl -sf --max-time 15 \
		--url "smtps://smtp.gmail.com:465" \
		--mail-from "$gmail_from" \
		--mail-rcpt "$gmail_to" \
		--user "$gmail_from:$gmail_app_pw" \
		--upload-file - <<< "$gmail_data" > /dev/null; then
		log "INFO" "Gmail alert sent: $clean_subject"
	else
		log "ERROR" "Failed to send gmail alert: $clean_subject"
	fi
}

send_alert() {
	local subject="$1"
	local message="$2"

	slack_alert "$subject" "$message"
	gmail_alert "$subject" "$message"
}

# CPU usage
cpu_usage() {
	local cpu
	# CPU% (100 - idle) from 2nd snap; split commas/spaces for "ni,100.0", use $(NF-1) to skip space before "id,", prevent set -e
	cpu="$(LC_ALL=C top -bn2 -d 0.5 | grep -i "^%cpu" | tail -n 1 | awk -F'id,' '{print $1}' | awk -F'[, ]+' '{if ($(NF-1) ~ /^[0-9.]+$/) printf "%.0f\n", 100 - $(NF-1)}' || true)"
	echo "$cpu"
}

current_cpu="$(cpu_usage)"

# Reset breach count to 0 on failed readings, since breaches must be consecutive
if [[ ! "$current_cpu" =~ ^[0-9]+$ ]]; then
	log "ERROR" "Could not read CPU Usage"
	consecutive_check "cpu" "fine" > /dev/null
elif [[ "$current_cpu" -gt "$cpu_threshold" ]]; then
	log "WARN" "High CPU Usage: ${current_cpu}%, CPU Threshold: ${cpu_threshold}%"
	cpu_count="$(consecutive_check "cpu" "bad")"
	if [[ "$cpu_count" -eq "$consecutive_checks" ]]; then
		log "ALERT" "CPU usage has exceeded ${cpu_threshold}% for ${consecutive_checks} consecutive runs (Current: ${current_cpu}%)"
		send_alert "High CPU" "CPU usage at ${current_cpu}% (threshold: ${cpu_threshold}%)"
	fi
else
	log "INFO" "Normal CPU Usage: ${current_cpu}%, CPU Threshold: ${cpu_threshold}%"
	consecutive_check "cpu" "fine" > /dev/null
fi


# Mem Usage
mem_usage() {
	local mem
	# MEM% (total - available / total) from $2=total and $7=available; prevent zero-division and set -e
	mem="$(LC_ALL=C free -m | awk '/^Mem:/ {if ($2 > 0 && $7 ~ /^[0-9]+$/) printf "%.0f\n", (($2 - $7) / $2) * 100}' || true)"
	echo "$mem"
}

current_mem="$(mem_usage)"

# Reset breach count to 0 on failed readings, since breaches must be consecutive
if [[ ! "$current_mem" =~ ^[0-9]+$ ]]; then
	log "ERROR" "Could not read Mem Usage"
	consecutive_check "memory" "fine" > /dev/null
elif [[ "$current_mem" -gt "$mem_threshold" ]]; then
	log "WARN" "High Mem Usage: ${current_mem}%, Mem Threshold: ${mem_threshold}%"
	mem_count="$(consecutive_check "memory" "bad")"
	if [[ "$mem_count" -eq "$consecutive_checks" ]]; then
		log "ALERT" "Memory usage has exceeded ${mem_threshold}% for ${consecutive_checks} consecutive runs (Current: ${current_mem}%)"
		send_alert "High Memory" "Memory usage at ${current_mem}% (threshold: ${mem_threshold}%)"
	fi
else
	log "INFO" "Normal Mem Usage: ${current_mem}%, Mem Threshold: ${mem_threshold}%"
	consecutive_check "memory" "fine" > /dev/null
fi


# Disk Usage
disk_usage() {
	local disk
	# DISK% (/); -P keeps output on one line; $5=use; strip '%' and prevent set -e
	disk="$(LC_ALL=C df -P / | awk 'NR==2 {gsub(/%/, "", $5); print $5}' || true)"
	echo "$disk"
}

current_disk="$(disk_usage)"

if [[ ! "$current_disk" =~ ^[0-9]+$ ]]; then
	log "ERROR" "Could not read Disk Usage"
	consecutive_check "disk" "fine" > /dev/null
elif [[ "$current_disk" -gt "$disk_threshold" ]]; then
	log "WARN" "High Disk Usage: ${current_disk}%, Disk Threshold: ${disk_threshold}%"
	disk_count="$(consecutive_check "disk" "bad")"
	if [[ "$disk_count" -eq "$consecutive_checks" ]]; then
		log "ALERT" "Disk usage has exceeded ${disk_threshold}% for ${consecutive_checks} consecutive runs (Current: ${current_disk}%)"
		send_alert "High Disk" "Disk usage at ${current_disk}% (threshold: ${disk_threshold}%)"
	fi
else
	log "INFO" "Normal Disk Usage: ${current_disk}%, Disk Threshold: ${disk_threshold}%"
	consecutive_check "disk" "fine" > /dev/null
fi


# Load Avg Usage
load_avg_usage() {
	local load
	# 1-min load avg from /proc/loadavg ($1) to catch spikes early; prevents set -e
	load="$(LC_ALL=C awk '{if ($1 ~ /^[0-9.]+$/) printf "%.2f\n", $1}' /proc/loadavg 2>/dev/null || true)"
	echo "$load"
}

current_load="$(load_avg_usage)"

if [[ ! "$current_load" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
	log "ERROR" "Could not read Load Usage"
	consecutive_check "load" "fine" > /dev/null
elif awk -v val="$current_load" -v max="$load_avg_threshold" 'BEGIN { exit !(val > max) }'; then
	log "WARN" "High Load Average: ${current_load}, Load Threshold: ${load_avg_threshold}"
	load_count="$(consecutive_check "load" "bad")"
	if [[ "$load_count" -eq "$consecutive_checks" ]]; then
		log "ALERT" "Load average has exceeded ${load_avg_threshold} for ${consecutive_checks} consecutive runs (Current: ${current_load})"
		send_alert "High Load Average" "Load average at ${current_load} (threshold: ${load_avg_threshold})"
	fi
else
	log "INFO" "Normal Load Average: ${current_load}, Load Threshold: ${load_avg_threshold}"
	consecutive_check "load" "fine" > /dev/null
fi


# Service check
healthy_services=()
failed_services=()
missing_services=()

service_check() {
	local svc
	healthy_services=()
	failed_services=()
	missing_services=()

	for svc in "${services[@]}"; do
		if ! systemctl cat "$svc" >/dev/null 2>&1; then
			log "ERROR" "$svc is not installed"
			missing_services+=("$svc")
		elif systemctl is-active --quiet "$svc"; then
			log "INFO" "$svc is running"
			healthy_services+=("$svc")
		else
			log "WARN" "$svc is not running"
			failed_services+=("$svc")
		fi
	done

	if [[ ${#missing_services[@]} -gt 0 ]]; then
		log "ERROR" "Missing services in config: ${missing_services[*]}"
	fi
}

service_check

if [[ ${#failed_services[@]} -gt 0 ]]; then
	for svc in "${failed_services[@]}"; do
		svc_count="$(consecutive_check "service_${svc}" "bad")"
		if [[ "$svc_count" -eq "$consecutive_checks" ]]; then
			log "ALERT" "Service '$svc' has been down for ${consecutive_checks} consecutive runs"
			send_alert "Service Down" "Service '${svc}' down"
		fi
	done
fi

if [[ ${#healthy_services[@]} -gt 0 ]]; then
	for svc in "${healthy_services[@]}"; do
		consecutive_check "service_${svc}" "fine" > /dev/null
	done
fi