# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

define win_packages::win_msi_pkg (
  String $pkg,
  Array $install_options,
  String $package=$title
) {
  include win_packages::staging
  $pkgdir = $win_packages::staging::path

  $srcloc = lookup('windows.ext_pkg_src')



  $url         = "${srcloc}/${pkg}"
  $pkgpath     = "${pkgdir}\\${pkg}"

  file { $pkgpath:
    ensure   => file,
    source   => $url,
    checksum => 'none',
    replace  => false,
    require  => Class['win_packages::staging'],
  }

  acl { $pkgpath:
    owner                      => 'S-1-5-18',
    inherit_parent_permissions => false,
    purge                      => true,
    permissions                => [
      { identity => 'S-1-5-18', rights => ['full'] },
      { identity => 'S-1-5-32-544', rights => ['full'] },
      { identity => 'S-1-5-32-545', rights => ['read', 'execute'] },
    ],
    require                    => File[$pkgpath],
  }

  package { $title :
    ensure          => installed,
    source          => $pkgpath,
    install_options => $install_options,
    require         => Acl[$pkgpath],
  }
}

# Bug list
# https://bugzilla.mozilla.org/show_bug.cgi?id=1519928
