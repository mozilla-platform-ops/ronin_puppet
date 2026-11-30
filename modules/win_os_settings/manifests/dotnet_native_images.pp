# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class win_os_settings::dotnet_native_images {
  $script_path = "${facts['custom_win_roninprogramdata']}\\dotnet_native_images.ps1"

  file { $script_path:
    content => file('win_os_settings/dotnet_native_images.ps1'),
  }
  exec { 'dotnet_native_images':
    command  => "& '${script_path}'",
    provider => powershell,
    timeout  => 3600,
    require  => File[$script_path],
  }
}
