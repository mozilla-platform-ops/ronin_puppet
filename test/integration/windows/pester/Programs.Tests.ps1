#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'Programs' -Tag IntegrationTests {
    BeforeAll {
        $Software = Get-ItemProperty -Path @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        ) -ErrorAction SilentlyContinue
    }

    Context 'Azure VM Agent' -Skip:(-not $Azure) {
        It 'has the configured Azure VM Agent' {
            $agent = $Software | Where-Object DisplayName -Like 'Windows Azure VM Agent*' | Select-Object -First 1
            $agent.DisplayVersion | Should-BeString ((Get-HieraValue 'windows.azure.vm_agent.version').Split('_')[0])
        }
    }

    Context 'Microsoft tools' {
        It 'has the Windows Performance Toolkit' {
            ($Software | Where-Object DisplayName -Like 'WPTx64*' | Select-Object -First 1).DisplayName |
                Should-MatchString '^WPTx64'
        }
        if ($Win25) {
            It 'has the Visual C++ runtime for <_>' -ForEach @('x86', 'x64') {
                ($Software | Where-Object DisplayName -Match "^Microsoft Visual C\+\+ 2015-2022 Redistributable \($_\)" |
                    Select-Object -First 1).DisplayVersion | Should-MatchString '^14\.\d+\.\d+(?:\.\d+)?$'
            }
        }
        if ($Server -or ($Arm -and -not $Tester)) {
            It 'does not have the legacy DirectX SDK' {
                [string][Environment]::GetEnvironmentVariable('DXSDK_DIR', 'Machine') | Should-BeEmptyString
                Test-Path $DxSdk | Should-BeFalse
            }
            It 'has BinScope 2014' {
                ($Software | Where-Object DisplayName -EQ 'Microsoft BinScope 2014' | Select-Object -First 1).DisplayVersion |
                    Should-BeString '7.0.7000.0'
            }
        }
        if ($Arm -and -not $Tester) {
            It 'has <Name>' -ForEach @(
                @{ Name = 'Microsoft Visual C++ 2015 Redistributable (x86) - 14.0.23918'; Version = '^14\.0\.23918(?:\.0)?$' }
                @{ Name = 'Microsoft Visual C++ 2022 Arm64 Runtime - 14.42.34438'; Version = '^14\.42\.34438(?:\.0)?$' }
                @{ Name = 'Microsoft Visual C++ 2022 Redistributable (Arm64) - 14.42.34438'; Version = '^14\.42\.34438(?:\.0)?$' }
            ) {
                ($Software | Where-Object DisplayName -EQ $Name | Select-Object -First 1).DisplayVersion | Should-MatchString $Version
            }
        }
    }

    Context 'MozillaBuild and caches' {
        It 'has the configured MozillaBuild version' {
            (Get-Content 'C:\mozilla-build\VERSION' -Raw).Trim() | Should-BeString (Get-HieraValue 'windows.mozilla_build.version')
        }
        It 'has the configured <Package> version' -ForEach @(
            @{ Package = 'psutil'; Key = 'psutil_version' }
            @{ Package = 'zstandard'; Key = 'zstandard_version' }
            @{ Package = 'pip'; Key = 'py3_pip_version' }
        ) {
            $output = & 'C:\mozilla-build\python3\python.exe' -m pip show $Package
            $LASTEXITCODE | Should-Be 0
            $version = $output | Select-String '^Version:' | ForEach-Object { $_.ToString().Split(':', 2)[1].Trim() }
            $version | Should-BeString (Get-HieraValue "windows.mozilla_build.$Key")
        }
    }

    Context 'Mozilla Maintenance Service' -Skip:(-not $Tester) {
        It 'is installed' {
            ($Software | Where-Object DisplayName -EQ 'Mozilla Maintenance Service' | Select-Object -First 1).DisplayName |
                Should-BeString 'Mozilla Maintenance Service'
        }
    }

    Context 'NXLog' {
        It 'has NXLog 2.10.2150' {
            ($Software | Where-Object DisplayName -EQ 'NXLog-CE' | Select-Object -First 1).DisplayVersion |
                Should-MatchString '^2\.10\.2150(?:\.\d+)?$'
        }
    }

    Context '7-Zip' {
        It 'has 7-Zip 25.00' {
            ($Software | Where-Object DisplayName -Like '*Zip*' | Select-Object -First 1).DisplayVersion |
                Should-MatchString '^25\.00'
        }
    }

    Context 'Taskcluster' {
        if (-not $Server25) {
            It 'has NSSM' {
                Test-Path "C:\nssm\nssm-$(Get-HieraValue 'windows.nssm.version')\win64\nssm.exe" | Should-BeTrue
            }
            It 'has the configured version of <_>' -ForEach @(
                'C:\generic-worker\generic-worker.exe'
                'C:\worker-runner\start-worker.exe'
                'C:\generic-worker\taskcluster-proxy.exe'
                'C:\generic-worker\livelog.exe'
            ) {
                Test-Path $_ | Should-BeTrue
                # ARM binaries write startup diagnostics to stderr. Redirect before PowerShell 5.1 sees them.
                $version = cmd.exe /c "`"$_`" --short-version 2>nul"
                $LASTEXITCODE | Should-Be 0
                $defaultKey = if ($Hardware) { 'windows.taskcluster.hw_version' } else { 'windows.taskcluster.version' }
                $version | Should-BeString (Get-HieraValue 'win-worker.variant.taskcluster.version', $defaultKey)
            }
        }
    }

    Context 'Git and Mercurial' {
        if (-not $Server25) {
            It 'has Git' {
                ($Software | Where-Object DisplayName -Match '^Git' | Select-Object -First 1).DisplayName |
                    Should-MatchString '^Git'
            }
            It 'has the configured Mercurial version' {
                Test-Path 'C:\Program Files\Mercurial\hg.exe' | Should-BeTrue
                $output = & 'C:\Program Files\Mercurial\hg.exe' --version
                $LASTEXITCODE | Should-Be 0
                $version = ($output | Select-String '\(version ([^)]+)\)' | Select-Object -First 1).Matches[0].Groups[1].Value
                $version | Should-BeString (Get-HieraValue 'win-worker.variant.hg.version', 'windows.hg.version')
            }
        }
    }

    Context 'Hardware AppX removal' -Skip:(-not $DeployedHardware) {
        BeforeAll {
            # Read the deployed policy without executing the removal script on a live worker.
            $path = 'C:\ronin\modules\win_disable_services\files\appxpackages\win_uninstall_appx_packages.ps1'
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $path -ErrorAction Stop).ProviderPath, [ref]$null, [ref]$errors)
            if ($errors.Count) { throw "Cannot parse AppX removal policy: $errors" }
            $isRemovalPolicy = {
                param($node)
                $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left.Extent.Text -eq '$Script:AppxRemovalKeys'
            }
            $policy = $ast.Find($isRemovalPolicy, $true)
            $keys = @($policy.Right.Expression.SafeGetValue().Keys)
            if (-not $keys.Count) { throw 'Empty AppX removal policy' }
        }

        It 'has no targeted packages provisioned for new users' {
            $names = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Select-Object -ExpandProperty PackageName)
            $remaining = foreach ($key in $keys) { $names -like "*$key*" }
            ($remaining -join ', ') | Should-BeEmptyString
        }

        It 'has no targeted packages installed for any user' {
            $names = @(Get-AppxPackage -AllUsers -ErrorAction Stop | Select-Object -ExpandProperty PackageFullName)
            $remaining = foreach ($key in $keys) { $names -like "*$key*" }
            ($remaining -join ', ') | Should-BeEmptyString
        }
    }
}
