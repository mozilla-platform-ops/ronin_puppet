# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class win_scheduled_tasks::maintain_system (
    String $startup_script,
    Boolean $setup_complete = false,
) {

    $maintainsystem_ps1 = "${facts['custom_win_roninprogramdata']}\\maintainsystem.ps1"
    $defender_driver_ps1 = "${facts['custom_win_roninprogramdata']}\\defender_driver.ps1"

    if $facts['os']['name'] == 'Windows' {
        file { $defender_driver_ps1:
            content => file('win_shared/defender_driver.ps1'),
        }
        file { $maintainsystem_ps1:
            content => file("win_scheduled_tasks/${startup_script}"),
            require => File[$defender_driver_ps1],
        }
        # Resource from puppetlabs-scheduled_task
        scheduled_task { 'maintain_system':
            ensure    => 'present',
            command   => "${facts['custom_win_system32']}\\WindowsPowerShell\\v1.0\\powershell.exe",
            arguments => "-executionpolicy bypass -File ${maintainsystem_ps1}",
            enabled   => true,
            trigger   => [{
                'schedule'         => 'boot',
                'minutes_interval' => '0',
                'minutes_duration' => '0'
            }],
            user      => 'system',
        }
        if $setup_complete {
            # Azure's SetupComplete.cmd calls this file when Windows setup
            # completes on the first boot. Add a line; do not replace Azure's.
            $oem_dir = "${facts['custom_win_systemdrive']}\\Windows\\OEM"
            $setup_complete2 = "${oem_dir}\\SetupComplete2.cmd"
            file { $oem_dir:
                ensure => directory,
            }
            file { $setup_complete2:
                ensure  => file,
                replace => false,
                require => File[$oem_dir],
            }
            file_line { 'setupcomplete2_maintain_system':
                path    => $setup_complete2,
                line    => "${facts['custom_win_system32']}\\WindowsPowerShell\\v1.0\\powershell.exe -NoProfile -ExecutionPolicy Bypass -File ${maintainsystem_ps1} -SetupComplete",
                require => [File[$setup_complete2], File[$maintainsystem_ps1]],
            }
        }
    } else {
        fail("${module_name} does not support ${$facts['os']['name']}")
    }
}
