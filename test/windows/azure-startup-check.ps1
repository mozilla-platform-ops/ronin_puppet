$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$path = Join-Path $PSScriptRoot '../../modules/win_scheduled_tasks/files/azure-maintainsystem.ps1'
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Test-NvidiaDriverReady', 'Assert-AzureGpuReady', 'Install-AzureGpuDriver', 'Test-VolumeExists', 'Initialize-AzureWorker', 'Write-BootTimeline')) {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
}
function Write-Log { param($message, $severity) }
function Get-CimInstance { param($ClassName, $ErrorAction) return $script:controllers }
function Get-ItemProperty { param($Path, $ErrorAction) return $script:uninstall }
function Test-Path { param($LiteralPath, $PathType) return $true }
function Start-Process { param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru) $script:installs++; [pscustomobject]@{ ExitCode = $script:exitCode } }

function Start-Sleep { param($Seconds) $script:controllers = New-Controller $script:afterSleep }
function pnputil.exe { $script:scans++ }
function New-Controller([string] $case) {
    if ($case -eq 'missing') { return @() }
    @([pscustomobject]@{
            Name = $case; PNPDeviceID = 'PCI\VEN_10DE&DEV_1234'; DriverVersion = 'test'
            ConfigManagerErrorCode = $(switch ($case) { 'broken' { 43 } 'restart' { 14 } default { 0 } })
            InstalledDisplayDrivers = $(if ($case -eq 'basic') { 'BasicDisplay.sys' } else { 'nvgridumx.dll' })
        })
}

# Startup is blocked unless a GPU worker has an active NVIDIA driver.
$script:controllers = @()
Assert-AzureGpuReady 'win11-64-25h2-alpha'
foreach ($case in @('missing', 'basic', 'broken', 'healthy')) {
    $script:controllers = New-Controller $case
    $blocked = $false
    try { Assert-AzureGpuReady 'win11-64-25h2-gpu-alpha' } catch { $blocked = $true }
    if ($blocked -ne ($case -ne 'healthy')) { throw "Bad GPU readiness decision: $case" }
}

# The driver installs only on a GPU worker without it, and asks for one reboot.
foreach ($t in @(
        @{ Pool = 'win11-64-25h2'; Case = 'basic'; Installed = $false; Exit = 0; Reboot = $false; Installs = 0; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'healthy'; Installed = $false; Exit = 0; Reboot = $false; Installs = 0; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Installed = $true; Exit = 0; Reboot = $true; Installs = 0; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Installed = $false; Exit = 0; Reboot = $true; Installs = 1; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Installed = $false; Exit = 3010; Reboot = $true; Installs = 1; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Installed = $false; Exit = 1; Reboot = $null; Installs = 1; Throws = $true }
        # Windows installs the staged driver, with or without a restart.
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Staged = 'x'; After = 'healthy'; Installed = $false; Exit = 0; Reboot = $false; Installs = 0; Throws = $false }
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Staged = 'x'; After = 'restart'; Installed = $false; Exit = 0; Reboot = $true; Installs = 0; Throws = $false }
        # The staged driver does not install in time, so the installer runs.
        @{ Pool = 'win11-64-25h2-gpu'; Case = 'basic'; Staged = 'x'; Wait = 0; Installed = $false; Exit = 0; Reboot = $true; Installs = 1; Throws = $false }
    )) {
    $script:controllers = New-Controller $t.Case
    $script:uninstall = if ($t.Installed) { @([pscustomobject]@{ DisplayName = 'NVIDIA Graphics Driver 573.96' }) } else { @() }
    $script:exitCode = $t.Exit; $script:installs = 0
    $script:afterSleep = if ($t.ContainsKey('After')) { $t.After } else { $t.Case }
    $staged = if ($t.ContainsKey('Staged')) { $t.Staged } else { $null }
    $wait = if ($t.ContainsKey('Wait')) { $t.Wait } else { 120 }
    $reboot = $null; $threw = $false; $script:scans = 0
    try { $reboot = Install-AzureGpuDriver -WorkerPoolId $t.Pool -Installer 'C:\RoninPackages\driver.exe' -StagedDriver $staged -WaitSeconds $wait } catch { $threw = $true }
    if ($threw -ne $t.Throws -or $script:installs -ne $t.Installs -or (-not $threw -and $reboot -ne $t.Reboot)) {
        throw "Bad GPU install decision: $($t | ConvertTo-Json -Compress)"
    }
    # Ask Plug and Play to install the staged driver before waiting for it.
    if ($script:scans -ne [int]$t.ContainsKey('Staged')) { throw "Bad device scan count: $($t | ConvertTo-Json -Compress)" }
}

# First boot does the per-VM steps, then marks the VM as set up.
function Install-AzureGpuDriver { param($WorkerPoolId, $Installer, $StagedDriver) $script:calls += 'gpu'; return $false }
function Set-ItemProperty { param($Path, $Name, $Value, $Type) $script:calls += "set:${Name}=$($Value -join ',')" }
function Move-Item { param($LiteralPath, $Destination, [switch]$Force) $script:calls += 'nxlog-conf' }
function Restart-Service { param($Name) $script:calls += "restart:$Name" }
function Get-NetConnectionProfile { [pscustomobject]@{ NetworkCategory = 'Public' } }
function Set-NetConnectionProfile { param([Parameter(ValueFromPipeline)]$InputObject, $NetworkCategory) process { $script:calls += "net:$NetworkCategory" } }
function Get-Volume { param($DriveLetter, $ErrorAction) if ($script:hasD) { [pscustomobject]@{ DriveLetter = 'D' } } }
function New-Item { param($ItemType, $Path, [switch]$Force) $script:calls += "mkdir:$Path" }
function icacls.exe { $global:LASTEXITCODE = 0; $script:calls += "icacls:$($args[0])" }
function Get-ItemProperty { param($Path, $Name, $ErrorAction) [pscustomobject]@{ gpu_driver_staged = 'x' } }
function Test-Path { param($LiteralPath, $PathType) $LiteralPath -notlike '*disable_scheduled_tasks.ps1' }
foreach ($t in @(@{ Drive = 'C:'; HasD = $true; Page = 'C:'; Hg = $false }, @{ Drive = 'D:'; HasD = $true; Page = 'D:'; Hg = $true }, @{ Drive = 'D:'; HasD = $false; Page = $null; Hg = $false })) {
    $script:calls = @(); $script:hasD = $t.HasD
    $null = Initialize-AzureWorker -WorkerPoolId 'gecko-t/win11-64-25h2' -TaskDrive $t.Drive -NxlogConf 'C:\nxlog\conf\nxlog.conf' -RoninData 'C:\ronin'
    $expected = @('set:worker_pool_id=gecko-t/win11-64-25h2', 'nxlog-conf', 'restart:nxlog', 'set:Start=4', 'set:Start=4', 'net:Private')
    if ($t.Page) { $expected += "set:PagingFiles=$($t.Page)\pagefile.sys 8192 8192" }
    if ($t.Hg) { $expected += 'mkdir:D:\hg-shared', 'icacls:D:\hg-shared' }
    $expected += 'gpu', 'set:inmutable=true'
    if (Compare-Object $expected $script:calls) { throw "Bad first boot steps for $($t.Drive): $($script:calls -join ' | ')" }
}

# The boot timeline reads early times from the event log and logs one line.
$t0 = [datetime]'2026-11-30T19:06:50Z'
function Get-WinEvent {
    param($FilterHashtable, $ErrorAction)
    if ($FilterHashtable.Id -eq 12) { @([pscustomobject]@{ TimeCreated = $t0.AddMinutes(3) }, [pscustomobject]@{ TimeCreated = $t0 }) }
    else { @([pscustomobject]@{ TimeCreated = $t0.AddSeconds(32); Message = 'The nxlog service entered the running state.' }) }
}
function Write-Log { param($message, $severity) $script:logged = $message }
Write-BootTimeline -Compute ([pscustomobject]@{ name = 'vm-test'; vmSize = 'Standard_F8alds_v7' }) -WorkerPoolId 'gecko-t/win11-64-25h2' `
    -FirstBoot $true -ScriptStart $t0.AddSeconds(70) -SetupDone $t0.AddSeconds(82) -WorkerStart $t0.AddSeconds(84) `
    -Trigger 'setupcomplete' -GpuWaitSeconds 4
foreach ($want in @('boot-timeline vm=vm-test ', 'first_boot=true', 'boots=2', 'first_os_start=2026-11-30T19:06:50Z',
        'os_start=2026-11-30T19:09:50Z', 'nxlog_start=2026-11-30T19:07:22Z', 'setup_s=12', 'script_to_worker_s=14', 'first_os_to_worker_s=84', 'trigger=setupcomplete', 'gpu_wait_s=4')) {
    if (-not $script:logged.Contains($want)) { throw "Boot timeline is missing '$want': $script:logged" }
}
Write-BootTimeline -Compute ([pscustomobject]@{ name = 'vm-test'; vmSize = 'x' }) -WorkerPoolId 'p' -FirstBoot $false `
    -ScriptStart $t0 -SetupDone $null -WorkerStart $t0.AddSeconds(2)
if (-not $script:logged.Contains('setup_done=none') -or -not $script:logged.Contains('trigger=task') -or -not $script:logged.Contains('gpu_wait_s=none')) { throw "Bad later-boot timeline: $script:logged" }
'Azure startup checks passed'
