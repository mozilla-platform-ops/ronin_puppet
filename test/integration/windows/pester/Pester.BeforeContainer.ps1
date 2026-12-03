# Pester loads this file before each test file in this directory.
$windowsSetup = {
    $ErrorActionPreference = 'Stop'
    $Role = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Mozilla\ronin_puppet' role
    if (-not $Role -or ($env:PUPPET_ROLE -and $env:PUPPET_ROLE -ne $Role)) {
        throw "Installed Puppet role '$Role' does not match requested role '$env:PUPPET_ROLE'."
    }
    $env:FACTER_custom_win_role = $Role
    $Hardware = $Role -like 'win116424h2hw*'
    $DeployedHardware = $Hardware -and $Role -ne 'win116424h2hwbake'
    $ReferenceWorker = $Role -in 'win116424h2hwref', 'win116424h2hwrefalpha'
    $Azure = $Role -like '*azure*'
    $RoninSource = if ($Hardware) { 'C:/ronin' } else { 'C:/ronin_puppet' }

    function Get-HieraValue {
        param([string[]]$Keys, [string]$Default)
        $options = @()
        if ($PSBoundParameters.ContainsKey('Default')) { $options += @('--default', $Default) }
        $value = & "$env:ProgramFiles\Puppet Labs\Puppet\bin\puppet.bat" lookup @Keys @options `
            --hiera_config "$RoninSource/hiera.yaml" --render-as json
        if ($LASTEXITCODE -ne 0) { throw "Hiera lookup failed for $($Keys -join ', ') (exit $LASTEXITCODE)." }
        $value | ConvertFrom-Json
    }

    $Tester = (Get-HieraValue 'win-worker.function') -eq 'tester'
    $Arm = $Role -like '*a64*'
    $Server = $Role -like 'win202*'
    $Win10 = $Role -eq 'win10642009azure'
    $Win25 = $Role -eq 'win116425h2azure'
    $Server25 = $Role -eq 'win20256424h2azure'
    $Ronin = 'C:\ProgramData\PuppetLabs\ronin'
    $DxSdk = 'C:\Program Files (x86)\Microsoft DirectX SDK (June 2010)'
}

BeforeDiscovery $windowsSetup
BeforeAll $windowsSetup
