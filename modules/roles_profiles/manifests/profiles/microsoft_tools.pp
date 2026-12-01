# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Installs additional software based on whether it's a tester or builder
class roles_profiles::profiles::microsoft_tools {
  case $facts['os']['name'] {
    'Windows': {
      include win_shared::win_ronin_dirs
      class { 'win_packages::performance_tool_kit':
        moz_profile_source => lookup('windows.mozilla_profile.source'),
        moz_profile_file   => lookup('windows.mozilla_profile.local'),
      }

      $func = lookup('win-worker.function')

      case $func {
        'builder':{
          # The DirectX SDK (June 2010) and the NetFx3 it needs are not used.
          # Gecko builds on Server 2025 and ARM64 builders without them.
          include win_packages::binscope
          # Required by rustc (tooltool artefact)
          if $facts['custom_win_os_arch'] == 'aarch64' {
            include win_packages::vc_redist_x86
            include win_packages::vc_redist_x64
          }
          else {
            include win_packages::vc_redist_2022_x64
            include win_packages::vc_redist_2022_x86
          }
        }
        'tester':{
          # Testers use only xperf from the Windows SDK (talos-xperf, Raptor ETW).
          # WPTx64 (performance_tool_kit) installs it. Hardware testers have never
          # had the full SDK.
          # VC++ Redist needed on enterprise images (not pre-installed like AVD)
          if $facts['custom_win_location'] == 'azure' {
            include win_packages::vc_redist_2022_x64
          }
          include win_hw_profiling::xperf_kernel_trace
          include win_hw_profiling::xperf_dynamic_trace
        }
        default: {
          fail("${$facts['custom_win_purpose']} not supported")
        }
      }
      # https://bugzilla.mozilla.org/show_bug.cgi?id=1510837
    }
    default: {
      fail("${$facts['os']['name']} not supported")
    }
  }
}
