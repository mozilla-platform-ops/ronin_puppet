#Requires -Module @{ ModuleName = "Pester"; ModuleVersion = "6.2.0" }

Describe 'Storage' -Tag IntegrationTests {
    Context 'Task storage' {
        if ($Tester) {
            BeforeAll {
                $TaskDrive = Get-HieraValue 'windows_task_drive' -Default 'D:'
                $roninKey = 'HKLM:\SOFTWARE\Mozilla\ronin_puppet'
            }
            if ($Hardware) {
                It 'sets the hardware task drive from Hiera' {
                    (Get-ItemPropertyValue $roninKey task_drive) | Should-BeString $TaskDrive
                }
                It 'sets the hardware work-volume flag from Hiera' {
                    $workVolume = (Get-HieraValue 'windows_work_volume' -Default 'false') -eq $true
                    (Get-ItemPropertyValue $roninKey work_volume) | Should-Be ([int]$workVolume)
                }
            } else {
                It 'keeps testers on the Windows profile storage layout' {
                    (Get-ItemPropertyValue $roninKey work_volume) | Should-Be 0
                    $TaskDrive | Should-BeString 'C:'
                }
            }
            It 'uses a fixed NTFS task volume' {
                $volume = Get-Volume -DriveLetter $TaskDrive[0]
                $volume.DriveType.ToString() | Should-BeString 'Fixed'
                $volume.FileSystem | Should-BeString 'NTFS'
            }
        }
        if ($Win25) {
            It 'selects the Azure VM sizes that require NVMe setup' {
                . "$Ronin\maintainsystem.ps1"
                foreach ($size in @('Standard_D32ads_v7', 'Standard_F8alds_v7', 'Standard_F8ads_v7')) {
                    Test-AzureNvmeTemporaryDriveRequired -vmSize $size | Should-BeTrue -Because $size
                }
                foreach ($size in @('Standard_F8s_v2', 'Standard_D8ads_v5', 'Standard_D8alds_v6',
                        'Standard_E8ads_v6', 'Standard_NV12ads_A10_v5', 'Standard_E8pds_v5')) {
                    Test-AzureNvmeTemporaryDriveRequired -vmSize $size | Should-BeFalse -Because $size
                }
            }
        }
    }
}
