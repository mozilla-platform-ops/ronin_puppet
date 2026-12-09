$ErrorActionPreference = 'Stop'
$tokens = $null; $errors = $null
$path = Join-Path (Split-Path -Parent $PSScriptRoot) '.kitchen/provision_windows.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$definition = $ast.Find({ param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Install-KitchenGit'
}, $true)
. ([scriptblock]::Create($definition.Extent.Text))
function Test-Path { return $script:installed }
function Invoke-WebRequest {
    $script:downloads++
    if ($script:downloads -le $script:networkFailures) { throw 'download failed' }
}
function Start-Process {
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru)
    if (-not $Wait -or -not $PassThru) { throw 'Installer must wait and return its exit code.' }
    $script:installs++
    $script:installed = -not $script:missingGit
    return [pscustomobject]@{ ExitCode = $script:exitCode }
}
function Remove-Item { }
function Start-Sleep { }
$oldPath = $env:PATH
$oldTemp = $env:TEMP
$env:TEMP = [IO.Path]::GetTempPath()
try {
    foreach ($case in @(
        @{ name = 'fresh'; downloads = 1; installs = 1 },
        @{ name = 'already installed'; installed = $true; downloads = 0; installs = 0 },
        @{ name = 'transient download failure'; networkFailures = 1; downloads = 2; installs = 1 },
        @{ name = 'download retries exhausted'; networkFailures = 3; downloads = 3; installs = 0; failure = 'download failed' },
        @{ name = 'installer failed'; exitCode = 1603; downloads = 1; installs = 1; failure = 'rc=1603' },
        @{ name = 'missing executable'; missingGit = $true; downloads = 1; installs = 1; failure = 'did not produce git.exe' },
        @{ name = 'reboot requested'; exitCode = 3010; downloads = 1; installs = 1 }
    )) {
        $script:installed = $case.installed; $script:networkFailures = $case.networkFailures
        $script:missingGit = $case.missingGit; $script:exitCode = if ($case.exitCode) { $case.exitCode } else { 0 }
        $script:downloads = 0; $script:installs = 0
        $failure = ''
        try { Install-KitchenGit } catch { $failure = $_.Exception.Message }
        if (($case.failure -and $failure -notmatch $case.failure) -or (-not $case.failure -and $failure) -or
            $script:downloads -ne $case.downloads -or $script:installs -ne $case.installs) {
            throw "$($case.name): downloads=$script:downloads installs=$script:installs error=$failure"
        }
    }
} finally { $env:PATH = $oldPath; $env:TEMP = $oldTemp }
Write-Host 'Windows Kitchen Git bootstrap checks passed.'

$factPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'modules/win_shared/facts.d/facts_win.ps1'
$factAst = [System.Management.Automation.Language.Parser]::ParseFile($factPath, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$definition = $factAst.Find({ param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-GitVersion'
}, $true)
. ([scriptblock]::Create($definition.Extent.Text))
function Get-Command { return [pscustomobject]@{ Version = [version]$script:gitVersion } }
foreach ($version in @('2.49.0.0', '2.56.0.2', '0.0.0')) {
    $script:installed = $version -ne '0.0.0'
    $script:gitVersion = $version
    $output = Get-GitVersion
    if ($output -ne $version) { throw "Git fact lost version detail: $output" }
}
Write-Host 'Windows Git version fact checks passed.'

$roleFacts = & {
    function Get-ItemProperty {
        param($Path, $ErrorAction)
        switch -Wildcard ($Path) {
            '*Mozilla*' { [pscustomobject]@{ role = 'win116424h2hwperfdebug'; workerType = 'wintest'; worker_pool_id = 'win11-64-24h2-hw-perf-debug'; bootstrap_stage = 'setup' } }
            '*CurrentVersion' { [pscustomobject]@{ ReleaseId = '2009'; DisplayVersion = '24H2' } }
            '*Tcpip*' { [pscustomobject]@{ DhcpDomain = 'wintest2.releng.mdc1.mozilla.com' } }
        }
    }
    function Get-CimInstance {
        param($ClassName, $Property, $Filter)
        if ($ClassName -eq 'SoftwareLicensingProduct') {
            if ($Filter -notmatch 'ApplicationID=.*PartialProductKey IS NOT NULL') { throw 'Licensing query must be filtered.' }
            [pscustomobject]@{ LicenseStatus = 1 }
        }
        else {
            [pscustomobject]@{ Caption = 'Microsoft Windows 11 Enterprise'; OSArchitecture = '64-bit' }
        }
    }
    function Test-Path { param($Path) return $Path -eq 'D:\' }
    function Get-NetConnectionProfile { [pscustomobject]@{ NetworkCategory = 'Private' } }
    function Get-Service { param($Name, $ErrorAction) if ($Name -eq 'worker-runner') { [pscustomobject]@{ Name = $Name } } }
    function netsh { 'ON' }
    & $factPath
}
foreach ($expected in @('custom_win_role=win116424h2hwperfdebug', 'custom_win_gw_workertype=wintest',
    'custom_win_worker_pool_id=win11-64-24h2-hw-perf-debug', 'custom_win_bootstrap_stage=setup',
    'custom_win_location=datacenter', 'custom_win_mozspace=mdc1', 'custom_win_kms_activated=activated',
    'custom_win_runner_service=present')) {
    if ($roleFacts -notcontains $expected) { throw "Consolidated Windows facts lost $expected" }
}
Write-Host 'Windows role and worker-type fact checks passed.'
