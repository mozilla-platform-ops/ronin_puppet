#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'Maintenance ACLs' -Tag IntegrationTests {
    It 'protects maintenance directories' {
        & "$RoninSource/test/windows_maintenance.ps1"
    }
}
