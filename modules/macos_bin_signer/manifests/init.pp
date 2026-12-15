class macos_bin_signer (
  Boolean $enabled = true,
  # Binaries in /usr/local/bin to ad-hoc sign, so the cdhash-anchored TCC grants
  # in macos_tcc_perms apply to them. Go only signs arm64 macOS binaries itself.
  Array[String] $binaries = ['start-worker'],
) {
  # Addresses: https://bugzilla.mozilla.org/show_bug.cgi?id=1932140
  $binaries.each |String $bin| {
    exec { "codesign_${bin}":
      command => "codesign --force --sign - /usr/local/bin/${bin}",
      path    => ['/usr/bin', '/usr/sbin', '/bin', '/sbin'],
      require => File["/usr/local/bin/${bin}"], # Ensure file exists first
      unless  => "codesign --verify /usr/local/bin/${bin}",
    }
  }
}
