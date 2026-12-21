#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'Services' -Tag IntegrationTests {
    Context 'Mozilla Maintenance Service' -Skip:(-not $Tester) {
        if (-not $Win10) {
            It 'has the service' { (Get-Service MozillaMaintenance).Name | Should-BeString 'MozillaMaintenance' }
        }
    }

    Context 'Windows services and NXLog' {
        BeforeDiscovery {
            $disabled = @('puppet', 'DiagTrack')
        }

        It 'stops and disables <_>' -ForEach $disabled {
            $service = Get-CimInstance Win32_Service -Filter "Name='$_'"
            $service.State | Should-BeString 'Stopped'
            $service.StartMode | Should-BeString 'Disabled'
        }
        It 'runs NXLog' { (Get-CimInstance Win32_Service -Filter "Name='nxlog'").State | Should-BeString 'Running' }
    }

    Context 'Windows Search' -Skip:(-not $Tester) {
        It 'is stopped and disabled after Puppet convergence' {
            $service = Get-CimInstance Win32_Service -Filter "Name='WSearch'"
            $service.State | Should-BeString 'Stopped'
            $service.StartMode | Should-BeString 'Disabled'
        }
    }

    Context 'Taskcluster' {
        if (-not $Server25) {
            It 'has the worker-runner service' { (Get-Service worker-runner).Name | Should-BeString 'worker-runner' }
        }
    }

    Context 'AppX deployment' -Skip:(-not $DeployedHardware) {
        It 'sets AppXSvc startup mode for the role' {
            $mode = if ($ReferenceWorker) { 'Manual' } else { 'Disabled' }
            (Get-Service -Name AppXSvc).StartType.ToString() | Should-BeString $mode
        }

        It 'has AppXSvc stopped on non-reference workers' -Skip:$ReferenceWorker {
            (Get-Service -Name AppXSvc).Status.ToString() | Should-BeString 'Stopped'
        }
    }

    Context 'Intel Graphics Software' -Skip:(-not $DeployedHardware) {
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
}
