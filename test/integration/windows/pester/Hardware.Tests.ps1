#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'Deployed Windows hardware' -Tag IntegrationTests -Skip:(-not $Hardware -or $Role -eq 'win116424h2hwbake') -ForEach @(
    @{ ReferenceWorker = $Role -in @('win116424h2hwref', 'win116424h2hwrefalpha') }
) {
    Context 'Task-user sign-in' {
        It 'has a local generic-worker task user signed in at the console' {
            $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
            $localTaskUser = '^{0}\\task_[0-9]+$' -f [regex]::Escape($computer.Name)
            [string]$computer.UserName | Should-MatchString $localTaskUser -Because 'worker-runner needs an interactive task-user session'
        }
    }

    Context 'AppX deployment' {
        It 'sets AppXSvc startup mode for the role' {
            $mode = if ($ReferenceWorker) { 'Manual' } else { 'Disabled' }
            (Get-Service -Name AppXSvc).StartType.ToString() | Should-BeString $mode
        }

        It 'has AppXSvc stopped on non-reference workers' -Skip:$ReferenceWorker {
            (Get-Service -Name AppXSvc).Status.ToString() | Should-BeString 'Stopped'
        }

        Context 'AppXSvc hardening task' {
            BeforeAll {
                $task = Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\Hardening\' -and $_.TaskName -eq 'Hard-Disable-AppXSvc' }
            }

            It 'applies the AppXSvc hardening task policy' {
                if ($ReferenceWorker) {
                    $task | Should-BeNull -Because 'AppXSvc registers codecs for reference task users'
                } else {
                    $task.Settings.Enabled | Should-BeTrue
                }
            }

            It 'has an enabled boot trigger' -Skip:$ReferenceWorker {
                $trigger = $task.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' -and $_.Enabled } |
                    Select-Object -First 1
                $trigger | Should-NotBeNull
            }

            It 'uses a staged AppXSvc hardening script' -Skip:$ReferenceWorker {
                $script = Join-Path $env:ProgramData 'AppXLock\Disable-AppXSvc.ps1'
                ($task.Actions | Select-Object -First 1).Arguments | Should-MatchString ([regex]::Escape($script))
                Test-Path -LiteralPath $script -PathType Leaf | Should-BeTrue
            }
        }
    }

    Context 'Intel graphics' {
        It 'uses a working Intel display controller' {
            $controller = Get-CimInstance -ClassName Win32_VideoController |
                Where-Object { $_.PNPDeviceID -like 'PCI\VEN_8086&*' -and $_.Name -like 'Intel*' } |
                Select-Object -First 1
            $controller | Should-NotBeNull -Because 'Microsoft Basic Display Adapter is not the Intel driver'
            $controller.ConfigManagerErrorCode | Should-Be 0
        }

        It 'honors the Intel Graphics Software service policy' {
            $name = Get-HieraValue 'windows.intel_graphics_software.service_name'
            $service = Get-Service | Where-Object Name -EQ $name
            if ($ReferenceWorker -or (Get-HieraValue 'windows.intel_graphics_software.ensure') -eq 'absent') {
                $service | Should-BeNull
                return
            }

            $required = Get-HieraValue 'windows.intel_graphics_software.fail_if_missing'
            $installer = Get-HieraValue 'windows.intel_graphics_software.installer_path'
            if (-not $service -and -not $required -and -not (Test-Path -Path $installer -PathType Leaf)) {
                Set-ItResult -Skipped -Because 'the optional Intel Graphics Software installer was not staged'
                return
            }
            $service | Should-NotBeNull
        }
    }

    Context 'NUC13 BIOS provisioning' -Skip:$ReferenceWorker {
        BeforeAll {
            $managementScripts = Join-Path $env:SystemDrive 'management_scripts'
        }

        It 'stages <_> for BIOS provisioning' -ForEach @('iSetupCfgWin64.exe', 'amigendrv64.sys', 'apply_bios_nuc13.ps1') {
            Test-Path -LiteralPath (Join-Path $managementScripts $_) -PathType Leaf | Should-BeTrue
        }

        It 'stages the configured BIOS export' {
            $date = Get-HieraValue 'windows.bios.NUC13.date'
            Test-Path -LiteralPath (Join-Path $managementScripts "${date}_nuc_bios.txt") -PathType Leaf | Should-BeTrue
        }

        It 'records a successful BIOS apply in the latest retained outcome' {
            try {
                $outcome = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'BootStrap'; Id = 1, 4 } |
                    Where-Object Message -Match '^Invoke-BiosApply :: (BIOS config applied successfully|FAILED to apply BIOS settings|timed out after )' |
                    Select-Object -First 1
            } catch {
                if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound,*') { throw }
            }
            if (-not $outcome) {
                Set-ItResult -Skipped -Because 'no BIOS apply outcome remains in the Application log'
                return
            }
            $outcome.Message | Should-BeString 'Invoke-BiosApply :: BIOS config applied successfully'
        }
    }
}
