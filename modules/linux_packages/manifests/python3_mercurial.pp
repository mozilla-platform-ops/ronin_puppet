# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class linux_packages::python3_mercurial {
  require linux_packages::py3

  case $facts['os']['name'] {
    'Ubuntu': {
      if $facts['os']['release']['full'] == '24.04' {
        package { 'pipx':
          ensure => present,
        }

        exec { 'install-mercurial-pipx':
          command     => '/usr/bin/pipx install --force mercurial==7.2.6',
          environment => ['PIPX_HOME=/opt/ronin-pipx', 'PIPX_BIN_DIR=/usr/local/bin'],
          unless      => '/bin/sh -c \'test -x /opt/ronin-pipx/venvs/mercurial/bin/python && /opt/ronin-pipx/venvs/mercurial/bin/python -c "import importlib.metadata; assert importlib.metadata.version(\"mercurial\") == \"7.2.6\"" && test "$(readlink -f /usr/local/bin/hg)" = /opt/ronin-pipx/venvs/mercurial/bin/hg\'',
          require     => [Package['pipx'], Class['linux_packages::py3']],
          before      => Package['mercurial'],
        }
      } elsif $facts['os']['release']['full'] in ['18.04', '20.04', '22.04'] {
        package { 'python3-mercurial':
          ensure   => '7.2.6',
          name     => 'mercurial',
          provider => pip3,
          require  => Class['linux_packages::py3'],
        }
      }
      else {
        fail("Cannot install python3_mercurial on ${facts['os']['name']} ${facts['os']['release']['major']}")
      }
    }
    default: {
      fail("Cannot install python3_mercurial on ${facts['os']['name']}")
    }
  }
}
