class macos_lsdb (
  Boolean $enabled = true,
  Integer[0] $reset_threshold_mb = 0,
) {
  if $enabled {
    file { '/usr/local/bin/lsdb.py':
      ensure => file,
      source => 'puppet:///modules/macos_lsdb/lsdb.py',
      mode   => '0755',
      owner  => 'root',
      group  => 'wheel',
    }

    # 0 = off. Puppet runs at boot before the worker starts, so the reboot
    # never interrupts a task.
    if $reset_threshold_mb > 0 {
      file { '/usr/local/bin/lsdb-reset.sh':
        ensure => file,
        source => 'puppet:///modules/macos_lsdb/lsdb-reset.sh',
        mode   => '0755',
        owner  => 'root',
        group  => 'wheel',
      }

      exec { 'lsdb_reset':
        command => '/usr/local/bin/lsdb-reset.sh reset',
        unless  => "/usr/local/bin/lsdb-reset.sh check ${reset_threshold_mb}",
        require => File['/usr/local/bin/lsdb-reset.sh'],
      }
    }
  }
}
