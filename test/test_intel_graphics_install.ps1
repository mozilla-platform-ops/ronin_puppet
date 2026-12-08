$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot '../modules/win_intel_graphics_software/files/install_intel_graphics_software.ps1'
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$errors)
if ($errors) { throw ($errors | Out-String) }
foreach ($name in 'Test-IntelGraphicsDriver','Install-IntelGraphicsComponents') {
    $definition = $ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name}, $false)
    . ([scriptblock]::Create($definition.Extent.Text.Replace('& $sevenZip x "-o$stage" -y -- $Bundle.FullName @components', 'Invoke-TestExtract -Destination $stage -Files $components').Replace('& $pnputil /add-driver $inf /subdirs /install', 'Invoke-TestPnP')))
}
function Get-CimInstance {
    [pscustomobject]@{PNPDeviceID='PCI\VEN_8086&DEV_A7A0';DriverVersion=$script:activeVersion;Status='OK'}
    [pscustomobject]@{PNPDeviceID='PCI\VEN_10DE&DEV_1234';DriverVersion='32.0.101.7088';Status='OK'}
}
function Get-GraphicsSoftwareService {
    if ($script:serviceExists) { [pscustomobject]@{Status='Running'} }
}
function Invoke-TestExtract($Destination, $Files) {
    $script:extracted = $Files
    $script:staging = $Destination
    if ($Files -contains 'Resources\Extras\IntelGraphicsSoftware_*_Release.exe') {
        $appDir = New-Item (Join-Path $Destination 'Resources/Extras') -ItemType Directory -Force
        New-Item (Join-Path $appDir.FullName 'IntelGraphicsSoftware_26.18.2353.2_Release.exe') | Out-Null
    }
    $global:LASTEXITCODE = 0
}
function Invoke-TestPnP {
    $script:driverCalls++
    if ($script:activate) { $script:activeVersion = '32.0.101.7088' }
    $global:LASTEXITCODE = 0
}
function Start-Process {
    param($FilePath,$ArgumentList,[switch]$Wait,[switch]$PassThru,$ErrorAction)
    if ($ArgumentList -notcontains '-norestart') { throw 'App installer must suppress automatic reboot' }
    $script:appCalls++
    $script:serviceExists = $true
    [pscustomobject]@{ExitCode=3010}
}
$originalProgramFiles = $env:ProgramFiles
$originalSystemRoot = $env:SystemRoot
$envRoot = New-Item (Join-Path ([IO.Path]::GetTempPath()) ('intel-test-' + [guid]::NewGuid())) -ItemType Directory
try {
    $env:ProgramFiles = $envRoot.FullName
    $env:SystemRoot = $envRoot.FullName
    New-Item (Join-Path $envRoot.FullName '7-Zip') -ItemType Directory | Out-Null
    New-Item (Join-Path $envRoot.FullName '7-Zip/7z.exe') | Out-Null
    $bundle = New-Item (Join-Path $envRoot.FullName 'gfx_win_101.7088.exe')
    $script:activeVersion = '32.0.101.7085'
    $script:activate = $false
    $script:driverCalls = $script:appCalls = 0
    $failed = $false
    try { Install-IntelGraphicsComponents -Bundle $bundle -Version '101.7088' -ServiceName IntelGraphicsSoftwareService -DriverReady $false }
    catch { $failed = $_.Exception.Message -match 'Could not verify active Intel driver' }
    if (-not $failed -or $script:appCalls -or (Test-Path $script:staging)) { throw 'Unbound driver must trigger fallback and clean staged files' }

    $script:activate = $true
    Install-IntelGraphicsComponents -Bundle $bundle -Version '101.7088' -ServiceName IntelGraphicsSoftwareService -DriverReady $false
    if ($script:driverCalls -ne 2 -or $script:appCalls -ne 1 -or (Test-Path $script:staging)) { throw 'Split driver and app install failed' }
    $script:serviceExists = $false
    Install-IntelGraphicsComponents -Bundle $bundle -Version '101.7088' -ServiceName IntelGraphicsSoftwareService -DriverReady $true
    if ($script:driverCalls -ne 2 -or $script:appCalls -ne 2 -or $script:extracted -contains 'Graphics\*') { throw 'Current driver was unnecessarily changed' }
    'Split Intel tests passed.'
} finally {
    $env:ProgramFiles = $originalProgramFiles
    $env:SystemRoot = $originalSystemRoot
    Remove-Item -LiteralPath $envRoot.FullName -Recurse -Force
}
