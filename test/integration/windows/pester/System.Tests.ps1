#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'System' -Tag IntegrationTests {
    Context 'Windows settings' {
        It 'uses the configured time zone' {
            $expected = if ($Hardware) { 'Greenwich Standard Time' } else { 'UTC' }
            (Get-TimeZone).Id | Should-BeString $expected
        }
        It 'uses the configured performance power plan' {
            $guid = if ($Hardware) { 'e9a42b02-d5df-448d-aa00-03f14749eb61' } else { '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
            $output = powercfg.exe /getactivescheme
            $LASTEXITCODE | Should-Be 0
            $output | Should-MatchString $guid
        }
    }

    Context 'Task-user sign-in' -Skip:(-not $DeployedHardware) {
        It 'has a local generic-worker task user signed in at the console' {
            $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
            $localTaskUser = '^{0}\\task_[0-9]+$' -f [regex]::Escape($computer.Name)
            [string]$computer.UserName | Should-MatchString $localTaskUser -Because 'worker-runner needs an interactive task-user session'
        }
    }

    Context 'NUC13 BIOS outcome' -Skip:(-not $DeployedHardware -or $ReferenceWorker) {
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
