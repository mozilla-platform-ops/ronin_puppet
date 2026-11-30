<#
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at http://mozilla.org/MPL/2.0/.
#>

# Azure worker startup. Puppet runs only during the image build. On the first
# boot of a VM, Initialize-AzureWorker does the few per-VM steps, then the
# worker starts. Later boots only do the per-boot steps.
#
# Windows runs this script from C:\Windows\OEM\SetupComplete2.cmd as soon as
# setup completes on the first boot (-SetupComplete), and from the
# maintain_system boot task on every boot. A lock lets only one copy run.
[CmdletBinding()]
param ([switch] $SetupComplete)

function Write-Log {
  param (
    [string] $message,
    [string] $severity = 'INFO',
    [string] $source = 'MaintainSystem',
    [string] $logName = 'Application'
  )
  if (!([Diagnostics.EventLog]::Exists($logName)) -or !([Diagnostics.EventLog]::SourceExists($source))) {
    New-EventLog -LogName $logName -Source $source
  }
  switch ($severity) {
    'DEBUG' {
      $entryType = 'SuccessAudit'
      $eventId = 2
      break
    }
    'WARN' {
      $entryType = 'Warning'
      $eventId = 3
      break
    }
    'ERROR' {
      $entryType = 'Error'
      $eventId = 4
      break
    }
    default {
      $entryType = 'Information'
      $eventId = 1
      break
    }
  }
  Write-EventLog -LogName $logName -Source $source -EntryType $entryType -Category 0 -EventID $eventId -Message $message
  if ([Environment]::UserInteractive) {
    $fc = @{ 'Information' = 'White'; 'Error' = 'Red'; 'Warning' = 'DarkYellow'; 'SuccessAudit' = 'DarkGray' }[$entryType]
    Write-Host -object $message -ForegroundColor $fc
  }
}

function Get-AzureInstanceCompute {
  $splat = @{
    Headers = @{ Metadata = 'true' }
    Method  = 'Get'
    URI     = 'http://169.254.169.254/metadata/instance/compute?api-version=2021-12-13'
  }
  Invoke-RestMethod @splat
}

function Get-AzureTag {
  param ([object] $Compute, [string] $Name)
  ($Compute.tagsList | Where-Object { $_.name -eq $Name } | Select-Object -First 1).value
}

function Clear-OldLog {
  Get-ChildItem "$env:systemdrive\logs\old" -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object CreationTime -lt (Get-Date).AddDays(-7) | Remove-Item -Force
  # Bug 2096461: mozcrash reports every dump here as a crash of the current task.
  Get-ChildItem "$env:systemdrive\error-dumps" -File -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
}

function Test-VolumeExists {
  param ([char[]] $driveLetter)
  return (@(Get-Volume -DriveLetter $driveLetter -ErrorAction 'SilentlyContinue').Length -eq $driveLetter.Length)
}

function Set-AzVMName {
  param ([string] $Name)
  if ($Name -and ($Name -notlike $env:computername)) {
    Write-Log -message ('{0} :: The Azure VM name is {1}' -f $MyInvocation.MyCommand.Name, $Name) -severity 'DEBUG'
    [Environment]::SetEnvironmentVariable('COMPUTERNAME', $Name, 'Machine')
    $env:COMPUTERNAME = $Name
    # The generic-worker reboot for the first task user applies the new name.
    Rename-Computer -NewName $Name -Force
  }
}

function Test-LegacyYDriveRequired {
  param ([string] $WorkerPoolId)
  if ([string]::IsNullOrEmpty($WorkerPoolId)) {
    return $false
  }
  return ($WorkerPoolId -match '(^|/)win10-64-2009($|-)' -or
    $WorkerPoolId -match '(^|/)win11-64-2009($|-)' -or
    $WorkerPoolId -match '(^|/)b-win2022($|-)')
}

function Set-LegacyYDriveMapping {
  param (
    [string] $WorkerPoolId,
    [ValidateSet('C:', 'D:')][string] $TaskDrive = 'D:'
  )
  if (-not (Test-LegacyYDriveRequired -WorkerPoolId $WorkerPoolId)) {
    return
  }
  if ((Test-VolumeExists -DriveLetter $TaskDrive.TrimEnd(':')) -and (-not (Test-VolumeExists -DriveLetter 'Y'))) {
    subst Y: "$TaskDrive\"
    Write-Log -message ('{0} :: mapped Y: to {1} for legacy worker pool: {2}' -f $MyInvocation.MyCommand.Name, $TaskDrive, $WorkerPoolId) -severity 'INFO'
  }
}

function Test-AzureNvmeTemporaryDriveRequired {
  param (
    [string] $vmSize,
    [string] $TaskDrive = 'D:'
  )
  if ($TaskDrive -eq 'C:') {
    return $false
  }
  return @(
    'Standard_D32ads_v7'
    'Standard_F8alds_v7'
    'Standard_F8ads_v7'
  ) -contains $vmSize
}

# Create D: from unused local NVMe disks. The script returns at once when D:
# exists, so it is safe on every boot and on VM sizes without NVMe disks.
function Initialize-AzureTemporaryDrive {
  param (
    [string] $vmSize,
    [string] $TaskDrive = 'D:',
    [string] $scriptPath = "$env:programdata\PuppetLabs\ronin\configure_nvme_disk.ps1"
  )
  $required = Test-AzureNvmeTemporaryDriveRequired -vmSize $vmSize -TaskDrive $TaskDrive
  if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    if ($required) { throw ('Required Azure NVMe setup script is missing: {0}' -f $scriptPath) }
    return
  }
  if ($required) {
    & $scriptPath -Required -WaitSeconds 300 -RetrySeconds 5
    $volume = Get-Volume -DriveLetter D -ErrorAction SilentlyContinue
    if (-not $volume -or $volume.DriveType -ne 'Fixed' -or $volume.FileSystem -ne 'NTFS') {
      throw ('D: is not a ready fixed NTFS volume for VM size {0}' -f $vmSize)
    }
  }
  else {
    & $scriptPath
  }
}

function Test-NvidiaDriverReady {
  $script:videoControllers = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
  return [bool]@($script:videoControllers | Where-Object {
      $_.PNPDeviceID -like 'PCI\VEN_10DE*' -and
      $_.ConfigManagerErrorCode -eq 0 -and
      ($_.InstalledDisplayDrivers -join ',') -match 'nvgrid|nvlddmkm'
    }).Count
}

function Assert-AzureGpuReady {
  param([string] $WorkerPoolId)
  if ($WorkerPoolId -notlike '*gpu*') { return }
  if (-not (Test-NvidiaDriverReady)) {
    $details = ($script:videoControllers | ForEach-Object {
        "$($_.Name): status=$($_.ConfigManagerErrorCode), driver=$($_.DriverVersion), files=$($_.InstalledDisplayDrivers)"
      }) -join '; '
    Write-Log -message "NVIDIA driver is not ready; worker startup blocked. $details" -severity ERROR
    throw 'GPU worker requires an active NVIDIA display driver.'
  }
  Write-Log -message 'NVIDIA driver ready.'
}

# The image is built on a VM without a GPU. Puppet adds the driver to the
# driver store, so Windows installs it when the GPU appears. If that does not
# happen, run the full installer. Returns $true when a reboot is needed.
function Install-AzureGpuDriver {
  param(
    [string] $WorkerPoolId,
    [string] $Installer,
    [string] $StagedDriver,
    [int] $WaitSeconds = 30
  )
  $script:gpuWaitSeconds = 0
  if ($WorkerPoolId -notlike '*gpu*' -or (Test-NvidiaDriverReady)) { return $false }
  if ($StagedDriver) {
    $start = Get-Date
    # Ask Plug and Play to install drivers for new devices now. Windows 10 2004+.
    & pnputil.exe /scan-devices | Out-Null
    $deadline = $start.AddSeconds($WaitSeconds)
    while ($true) {
      if (Test-NvidiaDriverReady) {
        $script:gpuWaitSeconds = [int]((Get-Date) - $start).TotalSeconds
        Write-Log -message "Windows installed the staged NVIDIA driver $StagedDriver in $($script:gpuWaitSeconds) s."
        return $false
      }
      # Code 14: the device needs a restart to use the new driver.
      if (@($script:videoControllers | Where-Object { $_.PNPDeviceID -like 'PCI\VEN_10DE*' -and $_.ConfigManagerErrorCode -eq 14 })) {
        $script:gpuWaitSeconds = [int]((Get-Date) - $start).TotalSeconds
        return $true
      }
      if ((Get-Date) -ge $deadline) { break }
      Start-Sleep -Seconds 2
    }
    $script:gpuWaitSeconds = [int]((Get-Date) - $start).TotalSeconds
    Write-Log -message "Staged NVIDIA driver $StagedDriver did not install in $WaitSeconds s; running the installer." -severity 'WARN'
  }
  $installed = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like 'NVIDIA Graphics Driver*' }
  if ($installed) { return $true }
  if (-not $Installer -or -not (Test-Path -LiteralPath $Installer -PathType Leaf)) {
    throw "NVIDIA driver installer is missing: $Installer"
  }
  Write-Log -message "Installing NVIDIA driver from $Installer."
  $process = Start-Process -FilePath $Installer -ArgumentList '-s', '-noreboot' -Wait -PassThru
  if ($process.ExitCode -notin @(0, 1641, 3010)) {
    throw "NVIDIA driver install failed (exit $($process.ExitCode))."
  }
  return $true
}

# Per-VM steps that cannot be done in the image. Puppet applies everything else
# during the image build.
function Initialize-AzureWorker {
  param (
    [string] $WorkerPoolId,
    [ValidateSet('C:', 'D:')][string] $TaskDrive = 'D:',
    [string] $RoninKey = 'HKLM:\SOFTWARE\Mozilla\ronin_puppet',
    [string] $RoninData = "$env:programdata\PuppetLabs\ronin",
    [string] $NxlogConf = "${env:ProgramFiles(x86)}\nxlog\conf\nxlog.conf"
  )
  $ErrorActionPreference = 'Stop'
  if ($WorkerPoolId) {
    Set-ItemProperty -Path $RoninKey -Name worker_pool_id -Value $WorkerPoolId
  }

  # The image build logs at the verbose level. Workers use the hiera log level.
  $workerConf = $NxlogConf -replace 'nxlog\.conf$', 'nxlog-worker.conf'
  if (Test-Path -LiteralPath $workerConf) {
    Move-Item -LiteralPath $workerConf -Destination $NxlogConf -Force
    Restart-Service -Name nxlog
  }

  # Sysprep and OOBE enable these services again.
  foreach ($service in @('wuauserv', 'WaaSMedicSvc')) {
    $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$service"
    try {
      if (Test-Path $key) { Set-ItemProperty -Path $key -Name Start -Value 4 -Type DWord }
    }
    catch {
      Write-Log -message "Could not disable ${service}: $_" -severity 'WARN'
    }
  }
  $disableTasks = "$RoninData\disable_scheduled_tasks.ps1"
  if (Test-Path -LiteralPath $disableTasks) { & $disableTasks }

  # A new VM has a new network profile.
  Get-NetConnectionProfile | Where-Object NetworkCategory -ne 'Private' |
    Set-NetConnectionProfile -NetworkCategory Private

  # Azure moves the page file during provisioning. Bugs 1863711 and 1305485.
  $cacheDrive = if ($TaskDrive -eq 'C:') { 'C:' } elseif (Test-VolumeExists -DriveLetter 'D') { 'D:' } else { $null }
  if ($cacheDrive) {
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' `
      -Name PagingFiles -Value @("$cacheDrive\pagefile.sys 8192 8192") -Type MultiString
  }
  # The temporary disk is empty on a new VM. C: keeps the image build state.
  if ($cacheDrive -eq 'D:') {
    $hgShared = 'D:\hg-shared'
    New-Item -ItemType Directory -Path $hgShared -Force | Out-Null
    & icacls.exe $hgShared /grant '*S-1-1-0:(OI)(CI)F' /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed on $hgShared (exit $LASTEXITCODE)." }
  }

  $ronin = Get-ItemProperty -Path $RoninKey -ErrorAction SilentlyContinue
  $installer = if ($ronin -and $ronin.PSObject.Properties['gpu_driver_installer']) { $ronin.gpu_driver_installer } else { $null }
  $staged = if ($ronin -and $ronin.PSObject.Properties['gpu_driver_staged']) { $ronin.gpu_driver_staged } else { $null }
  $rebootRequired = Install-AzureGpuDriver -WorkerPoolId $WorkerPoolId -Installer $installer -StagedDriver $staged

  Set-ItemProperty -Path $RoninKey -Name inmutable -Value 'true'
  return $rebootRequired
}

# Log one line with the boot timeline. NXLog starts after Windows, and Papertrail
# shows the time it gets each event, so read the early times from the event log.
function Write-BootTimeline {
  param (
    [object] $Compute,
    [string] $WorkerPoolId,
    [bool] $FirstBoot,
    [datetime] $ScriptStart,
    [Nullable[datetime]] $SetupDone,
    [datetime] $WorkerStart,
    [string] $Trigger = 'task',
    [object] $GpuWaitSeconds = $null
  )
  $since = $ScriptStart.AddHours(-2)
  $osStarts = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 12; StartTime = $since } -ErrorAction SilentlyContinue |
      Sort-Object TimeCreated)
  $nxlog = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Id = 7036; StartTime = $since } -ErrorAction SilentlyContinue |
    Where-Object { $_.Message -match '^The nxlog service entered the running state' } | Sort-Object TimeCreated | Select-Object -First 1
  $fmt = { param($t) if ($t) { $t.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { 'none' } }
  $sec = { param($a, $b) if ($a -and $b) { [int]($b - $a).TotalSeconds } else { 'none' } }
  $firstOs = if ($osStarts) { $osStarts[0].TimeCreated } else { $null }
  $thisOs = if ($osStarts) { $osStarts[-1].TimeCreated } else { $null }
  $fields = [ordered]@{
    vm                     = $Compute.name
    pool                   = $WorkerPoolId
    size                   = $Compute.vmSize
    first_boot             = $FirstBoot.ToString().ToLower()
    trigger                = $Trigger
    boots                  = $osStarts.Count
    first_os_start         = & $fmt $firstOs
    os_start               = & $fmt $thisOs
    nxlog_start            = & $fmt $nxlog.TimeCreated
    script_start           = & $fmt $ScriptStart
    setup_done             = & $fmt $SetupDone
    worker_start           = & $fmt $WorkerStart
    os_to_script_s         = & $sec $thisOs $ScriptStart
    setup_s                = & $sec $ScriptStart $SetupDone
    script_to_worker_s     = & $sec $ScriptStart $WorkerStart
    first_os_to_worker_s   = & $sec $firstOs $WorkerStart
    gpu_wait_s             = if ($null -ne $GpuWaitSeconds) { $GpuWaitSeconds } else { 'none' }
  }
  Write-Log -message ('boot-timeline ' + (($fields.GetEnumerator() | ForEach-Object { '{0}={1}' -f $_.Key, $_.Value }) -join ' '))
}

function Start-WorkerRunner {
  ## A work around for https://bugzilla.mozilla.org/show_bug.cgi?id=1913293#c19
  $filePath = 'C:\generic-worker\ed25519-private.key'
  $acl = Get-Acl -Path $filePath
  $otherAccessRules = $acl.Access | Where-Object {
    $_.IdentityReference -notlike 'NT AUTHORITY\SYSTEM' -and
    $_.IdentityReference -notlike 'BUILTIN\Administrators'
  }
  if ($otherAccessRules.Count -gt 0) {
    $acl.Access | ForEach-Object { $acl.RemoveAccessRule($_) }
    $systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule('NT AUTHORITY\SYSTEM', 'FullControl', 'Allow')
    $adminRule = New-Object System.Security.AccessControl.FileSystemAccessRule('BUILTIN\Administrators', 'FullControl', 'Allow')
    $acl.AddAccessRule($systemRule)
    $acl.AddAccessRule($adminRule)
    Set-Acl -Path $filePath -AclObject $acl
  }
  Start-Service -Name worker-runner
}

if ($MyInvocation.InvocationName -eq '.') {
  return
}

# SetupComplete2.cmd and the boot task can both start on the first boot. The
# second copy waits, then sees that first-boot setup is done.
$lock = New-Object System.Threading.Mutex($false, 'Global\RoninAzureWorkerStartup')
try { $null = $lock.WaitOne() } catch [System.Threading.AbandonedMutexException] { }
$trigger = if ($SetupComplete) { 'setupcomplete' } else { 'task' }

$ronin_key = 'HKLM:\SOFTWARE\Mozilla\ronin_puppet'
$ronin = Get-ItemProperty -Path $ronin_key
## Packer sets hand_off_ready right before sysprep.
if ($ronin.hand_off_ready -ne 'yes') {
  Write-Log -message 'Bootstrap has not completed. EXITING!' -severity 'DEBUG'
  exit
}

$compute = Get-AzureInstanceCompute
while ($null -eq (Get-AzureTag -Compute $compute -Name 'managed-by')) {
  Write-Log -message 'Waiting for metadata availability' -severity 'DEBUG'
  Start-Sleep -Seconds 5
  $compute = Get-AzureInstanceCompute
}
if ((Get-AzureTag -Compute $compute -Name 'managed-by') -ne 'taskcluster') {
  Write-Log -message 'VM is not managed by Taskcluster. EXITING!' -severity 'DEBUG'
  exit
}
$worker_pool_id = Get-AzureTag -Compute $compute -Name 'worker-pool-id'
if ([string]::IsNullOrWhiteSpace($worker_pool_id)) { throw 'Azure worker-pool-id tag is missing.' }

$script_start = Get-Date
Write-Log -message ('Azure worker startup begin - {0:o}' -f $script_start.ToUniversalTime()) -severity 'DEBUG'
Set-AzVMName -Name $compute.name
$task_drive = if ([string]::IsNullOrEmpty($ronin.task_drive)) { 'D:' } else { $ronin.task_drive }
# Workers that use C: for tasks do not need D:.
if ($ronin.work_volume -ne 1 -and $task_drive -ne 'C:') {
  Initialize-AzureTemporaryDrive -vmSize $compute.vmSize -TaskDrive $task_drive
}
Clear-OldLog

$first_boot = $ronin.inmutable -ne 'true'
$setup_done = $null
if ($first_boot) {
  try {
    $reboot = Initialize-AzureWorker -WorkerPoolId $worker_pool_id -TaskDrive $task_drive
  }
  catch {
    Write-Log -message "First boot setup failed; worker startup blocked. $_" -severity 'ERROR'
    # Give NXLog time to forward the failure and avoid a tight reboot loop.
    & shutdown.exe /r /t 600 /f /c 'First boot setup failed; retrying after reboot'
    throw
  }
  if ($reboot) {
    Write-Log -message 'GPU driver installed; rebooting before worker startup.'
    & shutdown.exe /r /t 10 /f /c 'Activate NVIDIA driver before accepting tasks'
    exit
  }
  $setup_done = Get-Date
  Write-Log -message ('First boot setup complete - {0:o}' -f $setup_done.ToUniversalTime()) -severity 'DEBUG'
}

Set-LegacyYDriveMapping -WorkerPoolId $worker_pool_id -TaskDrive $task_drive
Assert-AzureGpuReady -WorkerPoolId $worker_pool_id
if ($ronin.work_volume -eq 1) {
  # Set up task storage before taking tasks.
  $ErrorActionPreference = 'Stop'
  try {
    & "$env:programdata\PuppetLabs\ronin\configure_work_volume.ps1"
  }
  catch {
    Write-Log -message "Task storage setup failed: $_" -severity 'ERROR'
    throw
  }
}
Start-WorkerRunner
$worker_start = Get-Date
Write-Log -message ('Azure worker startup end - {0:o}' -f $worker_start.ToUniversalTime()) -severity 'DEBUG'
try {
  Write-BootTimeline -Compute $compute -WorkerPoolId $worker_pool_id -FirstBoot $first_boot `
    -ScriptStart $script_start -SetupDone $setup_done -WorkerStart $worker_start `
    -Trigger $trigger -GpuWaitSeconds $(if ($first_boot) { $script:gpuWaitSeconds } else { $null })
}
catch {
  Write-Log -message "boot-timeline failed: $_" -severity 'WARN'
}
