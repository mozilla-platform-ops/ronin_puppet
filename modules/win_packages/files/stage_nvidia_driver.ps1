# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Add the NVIDIA driver to the driver store during the image build. The image
# is built without a GPU. Windows then installs the driver when the GPU appears
# on the first boot of the worker.
param (
    [Parameter(Mandatory)][string] $Installer,
    [Parameter(Mandatory)][string] $DriverName
)
$ErrorActionPreference = 'Stop'
$sevenZip = "$env:ProgramFiles\7-Zip\7z.exe"
$dir = Join-Path $env:TEMP "nvidia-$DriverName"
# 573.96 is driver version 32.0.15.7396.
$version = $DriverName.Split('_')[0].Replace('.', '')
Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
try {
    & $sevenZip x -y "-o$dir" $Installer | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7-Zip failed (exit $LASTEXITCODE)." }
    & pnputil.exe /add-driver "$dir\*.inf" /subdirs
    $pnputilExit = $LASTEXITCODE
    $staged = Get-WindowsDriver -Online | Where-Object {
        $_.ProviderName -like 'NVIDIA*' -and $_.ClassName -eq 'Display' -and $_.Version.Replace('.', '').EndsWith($version)
    }
    if (-not $staged) { throw "pnputil did not stage NVIDIA display driver $DriverName (exit $pnputilExit)." }
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Mozilla\ronin_puppet' -Name gpu_driver_staged -Value $DriverName
}
finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
