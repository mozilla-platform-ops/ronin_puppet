# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class packages::td_agent {
    # The bundled Ruby is Intel-only. Run the role's Rosetta installer first on ARM.
    Exec <| title == 'install_rosetta_2' |> -> Class['packages::td_agent']

    # https://packages.treasuredata.com.s3.amazonaws.com/3/macosx/td-agent-3.1.1-0.dmg

    packages::macos_package_from_s3 { 'td-agent-3.1.1-0.dmg':
        private             => false,
        os_version_specific => false,
        type                => 'dmg',
    }
}
