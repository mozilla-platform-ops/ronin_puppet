# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::sentry_cli {
  case $facts['os']['name'] {
    'Darwin': {
      class { 'macos_sentry_cli':
        dsn => lookup('sentry.dsn', Optional[String], 'first', undef),
      }
    }
    default: {
      fail("${facts['os']['name']} not supported")
    }
  }
}
