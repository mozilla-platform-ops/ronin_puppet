# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::gpu_drivers {
  ## NVIDIA A10 GPU (Standard_NV12ads_A10_v5) GRID drivers
  ## Use https://docs.nvidia.com/grid/index.html & https://github.com/Azure/azhpc-extensions/blob/master/NvidiaGPU/resources.json as reference
  case $facts['os']['name'] {
    'windows': {
      include win_packages::vc_redist_2022_x64

      class { 'win_packages::drivers::nvidia_grid':
        display_name => lookup('windows.gpu.display_name'),
        driver_name  => lookup('windows.gpu.name'),
        srcloc       => lookup('windows.ext_pkg_src'),
        # Azure images are built without a GPU. Stage the driver for first boot.
        stage_driver => $facts['custom_win_location'] == 'azure' and $facts['custom_win_os_arch'] != 'aarch64',
        require      => Class['win_packages::vc_redist_2022_x64'],
      }
    }
    default: {
      fail("${$facts['os']['name']} not supported")
    }
  }
}
