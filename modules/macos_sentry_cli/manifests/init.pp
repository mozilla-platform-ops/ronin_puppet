# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Installs sentry-cli and the Data Source Name (DSN) that scripts on this
# host use to send events to Sentry. The DSN is written to /etc/sentry_dsn,
# readable by root only.
#
# @param version
#   sentry-cli release to download from GitHub.
# @param checksum
#   SHA-256 of that release's sentry-cli-Darwin-universal asset.
# @param dsn
#   Sentry DSN that events from this host are sent to. When undef or empty
#   the DSN file is removed, which turns reporting off.
class macos_sentry_cli (
  String[1]        $version  = '3.8.4',
  String[1]        $checksum = 'b13d1efc827ba06b202e539c44e3ba3633b9b3f028e415de3392f320225ed91b',
  Optional[String] $dsn      = undef,
) {
  require dirs::usr::local::bin

  $bin      = '/usr/local/bin/sentry-cli'
  $dsn_file = '/etc/sentry_dsn'

  # Re-downloads whenever the installed file's SHA-256 differs from $checksum,
  # so bumping $version and $checksum together upgrades in place.
  archive { $bin:
    source        => "https://github.com/getsentry/sentry-cli/releases/download/${version}/sentry-cli-Darwin-universal",
    checksum      => $checksum,
    checksum_type => 'sha256',
    extract       => false,
  }

  # archive moves the download into place without the executable bit.
  file { $bin:
    ensure  => file,
    owner   => 'root',
    group   => 'wheel',
    mode    => '0755',
    require => Archive[$bin],
  }

  if $dsn =~ String[1] {
    file { $dsn_file:
      ensure    => file,
      owner     => 'root',
      group     => 'wheel',
      mode      => '0600',
      content   => Sensitive("${dsn}\n"),
      show_diff => false,
    }
  } else {
    file { $dsn_file:
      ensure => absent,
    }
  }
}
