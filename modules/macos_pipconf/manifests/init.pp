# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# The global pip.conf pinned pip to the internal mirror (no-index), which
# lags PyPI and is going away (bug 1994226, bug 2097871). disabled = remove it.
class macos_pipconf (
  Boolean $enabled = false,
){
  if $enabled {
    file { '/Library/Application Support/pip/':
      ensure => 'directory',
      owner  => 'root',
      group  => 'wheel',
      mode   => '0644',
    }

    file { '/Library/Application Support/pip/pip.conf':
      content => file('macos_pipconf/pip.conf'),
      owner   => 'root',
      group   => 'wheel',
      mode    => '0644',
    }
  } else {
    file { '/Library/Application Support/pip/pip.conf':
      ensure => absent,
    }
  }
}
