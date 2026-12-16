# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::macos_fsmonitor {
  # macos_fsmonitor requires python3
  require packages::python3
  # fsmonitor is off: in Mercurial 7.2.6 its status() wrapper rejects the
  # empty_dirs_keep_files argument that purge passes, so `robustcheckout --purge`
  # fails. With it off, the managed cltbld .hgrc drops the fsmonitor lines.
  class { 'macos_fsmonitor':
    enabled => false,
  }
}
