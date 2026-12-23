class roles_profiles::profiles::perf_debug_dev_drive {
  file { "${facts['custom_win_roninprogramdata']}\\configure_perf_debug_dev_drive.ps1":
    ensure  => file,
    content => file('win_filesystem/configure_perf_debug_dev_drive.ps1'),
  }
}
