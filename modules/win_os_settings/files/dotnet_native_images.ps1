# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Compile .NET Framework native images during the image build. Without this,
# new workers compile them in the background on first boot, and PowerShell
# starts slower. GitHub's runner-images do the same (Install-NativeImages.ps1).
foreach ($framework in @('Framework64', 'Framework', 'FrameworkArm64')) {
    $ngen = "$env:SystemRoot\Microsoft.NET\$framework\v4.0.30319\ngen.exe"
    if (-not (Test-Path -LiteralPath $ngen)) { continue }
    Write-Output "$ngen update"
    & $ngen update /nologo /silent | Out-Null
    & $ngen executeQueuedItems /nologo /silent | Out-Null
}
# Some assemblies always fail to compile. That is not an image build failure.
exit 0
