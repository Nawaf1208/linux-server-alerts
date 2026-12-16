#!/bin/bash

set -euo pipefail


script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "$script_dir/.." && pwd)"


# Logging file
log_dir="$project_root/logs"
log_file="$log_dir/monitoring.log"

mkdir -p "$log_dir"
touch "$log_file"


# Log function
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


# Soon to be removed
log "INFO" "Config loaded: CPU=${cpu_threshold}% MEM=${mem_threshold}% DISK=${disk_threshold}% LOAD=${load_avg_threshold}"
