#!/usr/bin/env bash

# Retry only infrastructure failures a new VM can fix; Puppet
# convergence failures need a code/dependency fix. This includes
# gallery downloads and WinRM auth before guest startup completes.
# Test Kitchen 3.9.1 masks remote-hook auth failures with a NameError.
grep -Eqi \
  'execution expired|WinRM::WinRMHTTPTransportError|WinRM::WinRMAuthorizationError|Errno::(ECONNREFUSED|ECONNRESET|ETIMEDOUT)|OperationPreempted|\bevicted\b|AllocationFailed|OverconstrainedAllocationRequest|SkuNotAvailable|InternalServerError|Error trying to download nupkg|Azure returned HTTP 429|TooManyRequests' \
  "$1" && exit 0

# Only retry a gateway timeout for the archive request in provision_windows.ps1.
awk '
  /Failed to complete #create action: .*"code" => "VMOperationFailedOnHost", "message" => "An internal execution error occurred[.] Please retry later[.]"/ { retry = 1; exit }
  /^[[:space:]]*Invoke-WebRequest[[:space:]]*:[[:space:]]*504 Gateway Time-out[[:space:]]*$/ { timeout_line = NR }
  # PowerShell can print the response and script location before the command.
  timeout_line && NR <= timeout_line + 3 && /^[[:space:]]*[+] Invoke-WebRequest -Uri [$]zipUrl -OutFile C:\\ronin_puppet[.]zip / {
    retry = 1
    exit
  }
  END { exit !retry }
' "$1"
