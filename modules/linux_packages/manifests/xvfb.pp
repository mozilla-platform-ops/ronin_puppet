# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class linux_packages::xvfb {
  case $facts['os']['name'] {
    'Ubuntu': {
      $stamp = '/var/lib/apt/xvfb-update-stamp'

      # Refresh the index at most once a day. Talos hosts run Puppet at every
      # boot; an update on each run can time out and fail the whole run.
      exec { 'apt-update-xvfb':
        command  => "/usr/bin/apt-get update && /usr/bin/touch ${stamp}",
        unless   => "/usr/bin/find ${stamp} -mmin -1440 2>/dev/null | /bin/grep -q .",
        provider => shell,
      }
      package {
        ['xauth', 'xvfb']:
          ensure => latest;
      }
    }
    default: {
      fail("Cannot install on ${facts['os']['name']}")
    }
  }
}
