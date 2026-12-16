#!/usr/bin/env bash

set -eu -o pipefail

matcher="$(dirname "$0")/kitchen_windows_transient.sh"
log=$(mktemp)
trap 'rm -f "$log"' EXIT

check() {
  local expected=$1 actual=0
  shift
  printf '%s\n' "$@" > "$log"
  bash "$matcher" "$log" || actual=$?
  if [[ $actual != "$expected" ]]; then
    echo "Expected $expected, got $actual for: $*" >&2
    exit 1
  fi
}

host_error='[{"status" => "Failed", "error" => {"code" => "VMOperationFailedOnHost", "message" => "An internal execution error occurred. Please retry later."}}]'
check 0 ">>>>>>     Failed to complete #create action: $host_error on windows-win2025-64-24h2-gpu"
check 1 "Failed to complete #converge action: $host_error"
check 1 'Failed to complete #create action: An internal execution error occurred. Please retry later.'
check 0 'Azure returned HTTP 429'
check 1 'Error: Could not compile catalog at line 504'
check 1 'Failed to complete #converge action: package dependency not found'

timeout='       Invoke-WebRequest : 504 Gateway Time-out'
location=("The server didn't respond in time." 'At C:\Windows\Temp\kitchen-provision-system.ps1:181 char:1')
archive="       + Invoke-WebRequest -Uri \$zipUrl -OutFile C:\\ronin_puppet.zip -UseBasic ..."
check 0 "$timeout" "${location[@]}" "$archive"
check 1 'Invoke-WebRequest : 404 Not Found' "${location[@]}" "$archive"
check 1 'Downloading ronin_puppet at ref abc...' 'Extracting ronin_puppet...' \
  "$timeout" "${location[@]}" "+ Invoke-WebRequest -Uri \$url -OutFile C:\\dependency.zip"
