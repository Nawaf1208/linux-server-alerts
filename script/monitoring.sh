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


# CPU usage
cpu_usage() {
	local cpu
	# CPU% (100 - idle) from 2nd snap; split commas/spaces for "ni,100.0", use $(NF-1) to skip space before "id,", prevent set -e
	cpu="$(LC_ALL=C top -bn2 -d 0.5 | grep -i "^%cpu" | tail -n 1 | awk -F'id,' '{print $1}' | awk -F'[, ]+' '{if ($(NF-1) ~ /^[0-9.]+$/) printf "%.0f\n", 100 - $(NF-1)}' || true)"
	echo "$cpu"
}

current_cpu="$(cpu_usage)"

if [[ ! "$current_cpu" =~ ^[0-9]+$ ]]; then
	log "ERROR" "Could not read CPU Usage"
	exit 1
fi

if [[ "$current_cpu" -gt "$cpu_threshold" ]]; then
	log "WARN" "High CPU Usage: ${current_cpu}%, CPU Threshold: ${cpu_threshold}%"
else
	log "INFO" "Normal CPU Usage: ${current_cpu}%, CPU Threshold: ${cpu_threshold}%"
fi


# Mem Usage
mem_usage() {
	local mem
	# MEM% (total - available / total) from $2=total and $7=available; prevent zero-division and set -e
	mem="$(LC_ALL=C free -m | awk '/^Mem:/ {if ($2 > 0 && $7 ~ /^[0-9]+$/) printf "%.0f\n", (($2 - $7) / $2) * 100}' || true)"
	echo "$mem"
}

current_mem="$(mem_usage)"

if [[ ! "$current_mem" =~ ^[0-9]+$ ]]; then
	log "ERROR" "Could not read Mem Usage"
	exit 1
fi

if [[ "$current_mem" -gt "$mem_threshold" ]]; then
	log "WARN" "High Mem Usage: ${current_mem}%, Mem Threshold: ${mem_threshold}%"
else
	log "INFO" "Normal Mem Usage: ${current_mem}%, Mem Threshold: ${mem_threshold}%"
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
	exit 1
fi

if [[ "$current_disk" -gt "$disk_threshold" ]]; then
	log "WARN" "High Disk Usage: ${current_disk}%, Disk Threshold: ${disk_threshold}%"
else
	log "INFO" "Normal Disk Usage: ${current_disk}%, Disk Threshold: ${disk_threshold}%"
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
	exit 1
fi

if awk -v val="$current_load" -v max="$load_avg_threshold" 'BEGIN { exit !(val > max) }'; then
	log "WARN" "High Load Average: ${current_load}, Load Threshold: ${load_avg_threshold}"
else
	log "INFO" "Normal Load Average: ${current_load}, Load Threshold: ${load_avg_threshold}"
fi


# Service check
failed_services=()
missing_services=()

service_check() {
	local svc
	failed_services=()
	missing_services=()

	for svc in "${services[@]}"; do
		if ! systemctl cat "$svc" >/dev/null 2>&1; then
			log "ERROR" "$svc is not installed"
			missing_services+=("$svc")
		elif systemctl is-active --quiet "$svc"; then
			log "INFO" "$svc is running"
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