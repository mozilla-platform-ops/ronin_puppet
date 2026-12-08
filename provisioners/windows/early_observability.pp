# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Bootstrap applies this before the full role so NXLog can ship its backlog.
class { 'roles_profiles::profiles::hardware_observability':
  configure_fleetbench => false,
}
include roles_profiles::profiles::logging
