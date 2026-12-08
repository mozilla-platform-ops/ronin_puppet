# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Custom Windows facts. Keep this in one script: Facter starts a new PowerShell
# process for each script. Only add facts that Puppet code uses, and avoid slow
# calls such as unfiltered WMI queries and external programs.

function Get-GitVersion {
    $git = "$env:ProgramFiles\Git\bin\git.exe"
    if (Test-Path $git) { (Get-Command $git).Version.ToString() } else { '0.0.0' }
}

$facts = [ordered]@{}
$ronin = Get-ItemProperty 'HKLM:\SOFTWARE\Mozilla\ronin_puppet' -ErrorAction SilentlyContinue
$current = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$tcpip = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'

# Directories
$systemdrive = $env:SystemDrive
$facts.custom_win_systemdrive = $systemdrive
$facts.custom_win_system32 = "$systemdrive\windows\system32"
$facts.custom_win_programdata = $env:ProgramData
$facts.custom_win_programfiles = $env:ProgramW6432
$facts.custom_win_programfilesx86 = "$systemdrive\Program Files (x86)"
$facts.custom_win_roninprogramdata = "$env:ProgramData\PuppetLabs\ronin"
$facts.custom_win_roninsemaphoredir = "$env:ProgramData\PuppetLabs\ronin\semaphore"
$facts.custom_win_roninslogdir = "$systemdrive\logs"
$facts.custom_win_temp_dir = "$systemdrive\Windows\Temp"

# Location
$dhcpDomain = $tcpip.DhcpDomain
$nvDomain = $tcpip.'NV Domain'
if ($nvDomain -like '*bitbar*') { $location = 'bitbar'; $mozspace = 'bitbar' }
elseif ($dhcpDomain -like '*ec2*') { $location = 'aws' }
elseif ($dhcpDomain -like '*cloudapp.net' -or $dhcpDomain -like '*microsoft*') { $location = 'azure' }
else { $location = 'datacenter' }
if ($location -eq 'datacenter') {
    $mozspace = switch -Wildcard ($dhcpDomain) { '*MDC1*' { 'mdc1' } '*MDC2*' { 'mdc2' } '*MTV2*' { 'mtv2' } default { 'unkown' } }
}
$facts.custom_win_location = $location
$facts.custom_win_mozspace = $mozspace

# OS
$releaseId = $current.ReleaseId
$os = Get-CimInstance Win32_OperatingSystem -Property Caption, OSArchitecture
$osCaption = $os.Caption.ToLower() -replace ' ', '_'
if ($osCaption -like '*windows_10*') { $osVersion = "win_10_$releaseId"; $purpose = 'tester' }
elseif ($osCaption -like '*windows_11*') { $osVersion = "win_11_$releaseId"; $purpose = 'tester' }
elseif ($osCaption -like '*2012*') { $osVersion = 'win_2012'; $purpose = 'builder' }
elseif ($osCaption -like '*2022*') { $osVersion = "win_2022_$releaseId"; $purpose = 'builder' }
elseif ($osCaption -like '*2025*') { $osVersion = "win_2025_$releaseId"; $purpose = 'builder' }
else { $osVersion = $null; $purpose = $null }
$facts.custom_win_display_version = $current.DisplayVersion
$facts.custom_win_release_id = $releaseId
$facts.custom_win_os_caption = $osCaption
$facts.custom_win_os_version = $osVersion
$facts.custom_win_purpose = $purpose
$facts.custom_win_os_arch = if ($os.OSArchitecture -like '*ARM*') { 'aarch64' } else { 'x64' }

# Filter on the Windows application ID. Without this filter the query takes 7+ s.
$status = (Get-CimInstance -ClassName SoftwareLicensingProduct -Property LicenseStatus `
        -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL").LicenseStatus
$facts.custom_win_kms_activated = if ($status -eq 1) { 'activated' } else { 'needs_activation' }
$facts.custom_win_net_category = if ((Get-NetConnectionProfile).NetworkCategory -contains 'Private') { 'private' } else { 'other' }
$facts.custom_win_firewall_status = if ((netsh advfirewall show domain state) -like '*off*') { 'off' } else { 'running' }

# Ronin
$workerPoolId = if ($ronin) { $ronin.worker_pool_id } else { $null }
$facts.custom_win_role = if ($ronin) { $ronin.role } else { $null }
$facts.custom_win_worker_pool_id = $workerPoolId
$facts.custom_win_gpu = if ($workerPoolId -like '*gpu*') { 'yes' } else { 'no' }
if ($ronin) {
    $facts.custom_win_bootstrap_stage = $ronin.bootstrap_stage
    # The Windows Hiera hierarchy and GPG file selection still consume this fact.
    $facts.custom_win_gw_workertype = $ronin.workerType
}

# Drives
if (Test-Path 'D:\') { $facts.custom_win_d_drive = 'exists' }

# Applications
$facts.custom_win_git_version = Get-GitVersion
$gw = "$systemdrive\generic-worker\generic-worker.exe"
$facts.custom_win_genericworker_version = if (Test-Path $gw) { "$(& $gw --short-version)" } else { '0.0' }
$facts.custom_win_runner_service = if (Get-Service 'worker-runner' -ErrorAction SilentlyContinue) { 'present' } else { 'missing' }

# GitHub token for datacenter deploys and image builds.
$facts.custom_win_github_pat = if (Test-Path 'D:\secrets\pat.txt') { Get-Content 'D:\secrets\pat.txt' } elseif ($env:custom_win_github_pat) { $env:custom_win_github_pat } else { $null }

foreach ($fact in $facts.GetEnumerator()) { Write-Output ('{0}={1}' -f $fact.Key, $fact.Value) }
