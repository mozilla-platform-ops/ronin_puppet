# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class win_packages::drivers::nvidia_grid (
  String $driver_name,
  String $display_name,
  String $srcloc,
  Boolean $stage_driver = false,
) {
  include win_packages::staging
  $pkg          = "${driver_name}.exe"
  $driver_exe   = "${win_packages::staging::path}\\${pkg}"

  archive { $driver_name:
    ensure  => 'present',
    source  => "${srcloc}/${driver_name}.exe",
    path    => $driver_exe,
    creates => $driver_exe,
    cleanup => false,
    extract => false,
    require => Class['win_packages::staging'],
  }

  acl { $driver_exe:
    owner                      => 'S-1-5-18',
    inherit_parent_permissions => false,
    purge                      => true,
    permissions                => [
      { identity => 'S-1-5-18', rights => ['full'] },
      { identity => 'S-1-5-32-544', rights => ['full'] },
      { identity => 'S-1-5-32-545', rights => ['read', 'execute'] },
    ],
    require                    => Archive[$driver_name],
  }

  # Azure images are built without a GPU. The startup script installs the
  # driver on the first boot of a GPU worker.
  registry_value { 'HKLM\SOFTWARE\Mozilla\ronin_puppet\gpu_driver_installer':
    type => string,
    data => $driver_exe,
  }

  if $stage_driver and $facts['custom_win_gpu'] != 'yes' {
    include win_packages::sevenzip
    # Keep scripts out of the package cache. Its files must have explicit ACLs.
    $stage_ps1 = "${facts['custom_win_roninprogramdata']}\\stage_nvidia_driver.ps1"

    file { $stage_ps1:
      content => file('win_packages/stage_nvidia_driver.ps1'),
    }
    exec { 'stage_nvidia_driver':
      command  => "& '${stage_ps1}' -Installer '${driver_exe}' -DriverName '${driver_name}'",
      unless   => "if ((Get-ItemProperty 'HKLM:\\SOFTWARE\\Mozilla\\ronin_puppet').gpu_driver_staged -eq '${driver_name}') { exit 0 } else { exit 1 }",
      provider => powershell,
      timeout  => 900,
      require  => [File[$stage_ps1], Acl[$driver_exe], Class['win_packages::sevenzip']],
    }
  }

  if $facts['custom_win_gpu'] == 'yes' {
    package { $display_name :
      ensure          => 'present',
      source          => $driver_exe,
      install_options => ['-s','-noreboot'],
      require         => Acl[$driver_exe],
    }
  }
}
