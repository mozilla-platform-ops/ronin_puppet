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
}
