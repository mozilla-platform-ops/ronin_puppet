class win_disable_services::disable_scheduled_tasks {
  # Azure workers run this script again on first boot.
  $script_path = "${facts['custom_win_roninprogramdata']}\\disable_scheduled_tasks.ps1"

  file { $script_path:
    ensure  => file,
    content => file('win_disable_services/scheduled_tasks/disable.ps1'),
  }

  exec { 'disable_scheduled_tasks':
    command  => "& '${script_path}'",
    provider => powershell,
    timeout  => 300,
    require  => File[$script_path],
  }
}
