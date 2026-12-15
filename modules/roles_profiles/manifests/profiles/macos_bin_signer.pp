# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::macos_bin_signer {
  # TOP-LEVEL role key, so vault's `worker:` hash cannot shadow it.
  class { 'macos_bin_signer':
    enabled  => true,
    binaries => lookup('macos_bin_signer_binaries', Array[String], 'first', ['start-worker']),
  }
}
