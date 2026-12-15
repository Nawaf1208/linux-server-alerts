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

log "TEST" "Testing wheather this script works"
