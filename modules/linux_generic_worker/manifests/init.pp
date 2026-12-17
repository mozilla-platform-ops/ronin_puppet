# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# TODO:
# - apache proxy setup?

class linux_generic_worker (
  String $taskcluster_client_id,
  String $taskcluster_access_token,
  String $livelog_secret,  # TODO: remove, not needed any longer
  String $worker_group,
  String $worker_type,
  String $user,
  String $user_homedir,
  Pattern[/^v\d+\.\d+\.\d+$/] $generic_worker_version,
  Variant[String, Hash[String, String]] $generic_worker_sha256,
  Pattern[/^v\d+\.\d+\.\d+$/] $taskcluster_proxy_version,
  Variant[String, Hash[String, String]] $taskcluster_proxy_sha256,
  Pattern[/^v\d+\.\d+\.\d+$/] $livelog_version,
  Variant[String, Hash[String, String]] $livelog_sha256,
  Pattern[/^v\d+\.\d+\.\d+$/] $start_worker_version,
  Variant[String, Hash[String, String]] $start_worker_sha256,
  Enum['s3', 'github'] $taskcluster_binary_source = 's3',
  # Static mode selects the upstream multiuser asset and runs its controller
  # as root while the existing desktop account runs tasks.
  Enum['simple', 'multiuser-static'] $generic_worker_engine = 'simple',
  Boolean $session_agent_enabled = false,
  String $taskcluster_host = 'taskcluster',
  String $desktop_start_command = '/usr/local/bin/run-start-worker-wrapper.sh',
  Boolean $desktop_start_in_terminal = true,
) {
  # include httpd
  include shared

  # set hostname (not sure how this was working before)
  $hostname = $facts['networking']['hostname']

  $start_worker_115_or_newer = versioncmp(regsubst($start_worker_version, '^v', ''), '115.0.0') >= 0
  $generic_worker_115_or_newer = versioncmp(regsubst($generic_worker_version, '^v', ''), '115.0.0') >= 0
  if $session_agent_enabled and ($generic_worker_engine != 'multiuser-static' or !$generic_worker_115_or_newer) {
    fail('session agent requires multiuser-static and generic-worker v115 or newer')
  }
  $generic_worker_run_binary = $session_agent_enabled ? {
    true    => '/usr/local/bin/generic-worker-session-test',
    default => '/usr/local/bin/generic-worker',
  }

  # v115.0.1 verifies that its credential-bearing config is private to the
  # runner UID. Keep older shared-module consumers on their existing settings.
  # https://github.com/taskcluster/taskcluster/blob/v115.0.1/tools/worker-runner/perms/perms_posix.go
  if $generic_worker_engine == 'multiuser-static' {
    $session_agent_ensure = $session_agent_enabled ? { true => file, default => absent }
    $session_agent_content = $session_agent_enabled ? { true => template('linux_generic_worker/session-agent.desktop.erb'), default => undef }
    file { "${user_homedir}/.config/autostart/generic-worker-session-agent.desktop":
      ensure  => $session_agent_ensure,
      content => $session_agent_content,
      owner   => $user,
      group   => $user,
      mode    => '0644',
      require => File["${user_homedir}/.config/autostart"],
    }
    $runner_config_owner = 'root'
    $runner_config_group = 'root'
    $runner_config_mode = '0600'
  } elsif versioncmp(regsubst($start_worker_version, '^v', ''), '115.0.1') >= 0 {
    $runner_config_owner = $user
    $runner_config_group = $user
    $runner_config_mode = '0600'
  } else {
    $runner_config_owner = 'root'
    $runner_config_group = 'root'
    $runner_config_mode = '0644'
  }

  class { 'packages::linux_generic_worker':
    generic_worker_version    => $generic_worker_version,
    generic_worker_sha256     => $generic_worker_sha256,
    taskcluster_proxy_version => $taskcluster_proxy_version,
    taskcluster_proxy_sha256  => $taskcluster_proxy_sha256,
    livelog_version           => $livelog_version,
    livelog_sha256            => $livelog_sha256,
    start_worker_version      => $start_worker_version,
    start_worker_sha256       => $start_worker_sha256,
    taskcluster_binary_source => $taskcluster_binary_source,
    generic_worker_engine     => $generic_worker_engine,
  }

  # Remove the retired Bugzilla helper, which contains an embedded API key on
  # workers where an earlier catalog installed it.
  file { '/usr/local/share/generic-worker/bugzilla-utils.sh':
    ensure  => absent,
    require => File['/usr/local/bin/run-start-worker.sh'],
  }

  file { '/usr/local/bin/quarantine-worker':
    ensure  => absent,
    require => Class['packages::linux_generic_worker'],
  }

  # Old Linux wrappers also contained the quarantine token. The current
  # worker uses run-start-worker.sh, so remove any leftover legacy copy.
  file { '/usr/local/bin/run-generic-worker.sh':
    ensure  => absent,
    require => File['/usr/local/bin/run-start-worker.sh'],
  }

  $livelog_certificate = "${user_homedir}/livelog.crt"
  $livelog_key         = "${user_homedir}/livelog.key"
  $task_dir            = "${user_homedir}/tasks"
  $caches_dir          = "${user_homedir}/caches"
  $downloads_dir       = "${user_homedir}/downloads"
  $worker_state_dir = $generic_worker_engine ? {
    'multiuser-static' => '/var/lib/generic-worker',
    default            => $user_homedir,
  }
  $generic_worker_config_path = "${worker_state_dir}/generic-worker.config"
  $ed25519_signing_key        = "${worker_state_dir}/generic-worker.ed25519.signing.key"
  $worker_process_user = $generic_worker_engine ? {
    'multiuser-static' => root,
    default            => $user,
  }
  $worker_state_require = $generic_worker_engine ? {
    'multiuser-static' => File[$worker_state_dir],
    default            => undef,
  }
  $signing_key_require = $generic_worker_engine ? {
    'multiuser-static' => [Class['packages::linux_generic_worker'], File[$worker_state_dir]],
    default            => Class['packages::linux_generic_worker'],
  }

  if $generic_worker_engine == 'multiuser-static' {
    # This directory holds root-owned worker state. Task files, caches, and
    # downloads stay under the static task user's home directory.
    # The prototype probes the session agent from this directory before
    # Generic Worker creates its per-user task directory.
    file { "${task_dir}/${user}":
      ensure  => directory,
      owner   => $user,
      group   => $user,
      mode    => '0700',
      require => File[$task_dir],
    }
    file { $worker_state_dir:
      ensure => directory,
      owner  => root,
      group  => root,
      mode   => '0700',
    }

    # Generic Worker reads this file relative to its working directory. Linux
    # uses the already-active GDM session for the selected account, so retaining
    # the account password here is unnecessary and would widen secret exposure.
    file { "${worker_state_dir}/next-task-user.json":
      ensure  => file,
      content => template('linux_generic_worker/next-task-user.json.erb'),
      owner   => root,
      group   => root,
      mode    => '0600',
      require => File[$worker_state_dir],
    }
  } else {
    # Keep the static worker identity for a possible later rollback, but remove
    # its task-user selection file so inactive static state cannot be mistaken
    # for an active control plane.
    file { '/var/lib/generic-worker/next-task-user.json':
      ensure => absent,
    }
  }

  if $generic_worker_115_or_newer {
    # Standalone hardware workers do not use Worker Manager. Puppet supplies
    # the complete config and the launcher invokes generic-worker directly.
    file { $generic_worker_config_path:
      ensure    => file,
      content   => template('linux_generic_worker/generic-worker.config.erb'),
      owner     => $worker_process_user,
      group     => $worker_process_user,
      mode      => '0600',
      show_diff => false,
      require   => $worker_state_require,
    }
    $worker_launch_config = $generic_worker_config_path
    $runner_config_ensure = absent
    $runner_config_content = undef
  } else {
    $worker_launch_config = '/etc/start-worker.yml'
    $runner_config_ensure = file
    $runner_config_content = template('linux_generic_worker/worker-runner-config.yml.erb')
  }

  # Old cache indexes contain ownerUsername/mounterUID, which v115 rejects.
  # Check the state rather than subscribing to the binary: this also repairs
  # workers that already upgraded. Remove the indexed data with the indexes so
  # downloads and directory caches do not become untracked disk usage. Healthy
  # v115 state is left alone on subsequent runs.
  if $generic_worker_115_or_newer {
    exec { 'purge-incompatible-linux-gw-cache-state':
      command => "/bin/rm -rf -- '${user_homedir}/file-caches.json' '${user_homedir}/directory-caches.json' '${downloads_dir}' '${caches_dir}'",
      onlyif  => "/bin/grep -Eq '\"(ownerUsername|mounterUID)\"[[:space:]]*:' '${user_homedir}/file-caches.json' '${user_homedir}/directory-caches.json'",
      user    => $user,
      require => Class['packages::linux_generic_worker'],
      before  => File["${user_homedir}/downloads"],
    }
  }

  exec {
    'create ed25519 signing key':
      path    => ['/bin', '/sbin', '/usr/local/bin', '/usr/bin'],
      user    => $worker_process_user,
      cwd     => $worker_state_dir,
      command => "generic-worker new-ed25519-keypair --file ${ed25519_signing_key}",
      unless  => "test -f ${ed25519_signing_key}",
      require => $signing_key_require;
  }

  if $generic_worker_engine == 'multiuser-static' {
    file { $ed25519_signing_key:
      ensure  => file,
      owner   => root,
      group   => root,
      mode    => '0600',
      require => Exec['create ed25519 signing key'],
    }
  }

  # According to bug 1501936, https://bugzilla.mozilla.org/show_bug.cgi?id=1501936,Linux machines stuck at reboot process.
  # Looking over the internet, I found this bug: https://lists.ubuntu.com/archives/foundations-bugs/2016-April/280724.html
  # They suspet systemd generate this behavior. I reproduced this by genereting a reboot cron job
  # and run it every 10 minutes.
  # After around 24 hours the worker stuck at reboot process. I tryed to update systemd to the last version,
  # but without success. To fix this, I plan to add --force option to reboot command,
  # to shutdown without contacting the system manager.
  # According reboot man page:
  # -f, --force - Force immediate halt, power-off, or reboot. When specified once,
  # this results in an immediate but clean shutdown by the system manager. When specified twice,
  # this results in an immediate shutdown without contacting the system manager.
  # See the description of --force in systemctl(1) for more details.
  #
  # used in run-generic-woker file below
  $reboot_command = '/usr/bin/sudo /sbin/reboot --force'

  file {
    default:
      owner => $user,
      # TODO: take this as an arg, don't assume
      group => $user;

    ["${user_homedir}/.config",
    "${user_homedir}/.config/autostart"]:
      ensure => directory;

    ["${user_homedir}/tasks", "${user_homedir}/downloads"]:
      ensure => directory;

    '/usr/local/bin/run-start-worker.sh':
      ensure  => file,
      content => template('linux_generic_worker/run-start-worker.sh.erb'),
      owner   => root,
      group   => root,
      mode    => '0755';

    '/usr/local/bin/run-start-worker-wrapper.sh':
      ensure => file,
      source => "puppet:///modules/${module_name}/run-start-worker-wrapper.sh",
      owner  => root,
      group  => root,
      mode   => '0755';

    '/etc/start-worker.yml':
      ensure    => $runner_config_ensure,
      content   => $runner_config_content,
      owner     => $runner_config_owner,
      group     => $runner_config_group,
      mode      => $runner_config_mode,
      show_diff => false;

    '/var/log/genericworker':
      ensure => directory,
      mode   => '0777';

    '/usr/local/bin/generic-worker-health-check':
      ensure => file,
      source => "puppet:///modules/${module_name}/generic-worker-health-check",
      owner  => root,
      group  => root,
      mode   => '0755';

    '/usr/local/bin/gwhc':
      ensure => link,
      target => '/usr/local/bin/generic-worker-health-check',
      owner  => root,
      group  => root;

    # workaround for https://bugs.launchpad.net/ubuntu/+source/gnome-settings-daemon/+bug/1764417
    # - happens occasionally. causes autostart scripts to not run.
    '/etc/systemd/system/graphical.target':
      ensure => file,
      source => "puppet:///modules/${module_name}/graphical.target",
      owner  => root,
      group  => root,
      mode   => '0644';
  }

  exec { 'reload linux generic worker systemd':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
  }

  # This non-secret marker records the engine selected for this host. It makes
  # the rendered mode independently observable to diagnostics and integration
  # tests without exposing worker credentials.
  file { '/etc/taskcluster-worker-engine':
    ensure  => file,
    content => "${generic_worker_engine}\n",
    owner   => root,
    group   => root,
    mode    => '0644',
  }

  if $generic_worker_engine == 'multiuser-static' {
    # The root service runs the Generic Worker controller. The
    # Generic Worker multiuser binary waits for GDM to provide an interactive
    # session for $user before it launches a task under that account.
    file { "${user_homedir}/.config/autostart/gnome-terminal.desktop":
      ensure => absent,
    }

    # Remove the old task-user-readable config when switching from insecure mode.
    file { "${user_homedir}/generic-worker.config":
      ensure => absent,
      before => Service['generic-worker.service'],
    }

    file { '/usr/local/bin/run-generic-worker-root.sh':
      ensure  => file,
      content => template('linux_generic_worker/run-generic-worker-root.sh.erb'),
      owner   => root,
      group   => root,
      mode    => '0700',
      require => File[$worker_state_dir],
    }

    file { '/etc/systemd/system/generic-worker.service':
      ensure  => file,
      content => template('linux_generic_worker/generic-worker.service.erb'),
      owner   => root,
      group   => root,
      mode    => '0644',
      notify  => Exec['reload linux generic worker systemd'],
    }

    # Kitchen has neither a GDM session nor usable worker credentials. Retain
    # its structural test coverage without starting the controller there.
    case $facts['running_in_test_kitchen'] {
      true, 'true': {
        $generic_worker_service_ensure = stopped
      }
      default: {
        $generic_worker_service_ensure = running
      }
    }

    service { 'generic-worker.service':
      ensure   => $generic_worker_service_ensure,
      enable   => true,
      provider => systemd,
      require  => [
        Exec['reload linux generic worker systemd'],
        File[$worker_launch_config],
        File[$ed25519_signing_key],
        File["${worker_state_dir}/next-task-user.json"],
        File["${task_dir}/${user}"],
        File['/usr/local/bin/run-generic-worker-root.sh'],
        File["${user_homedir}/.config/autostart/gnome-terminal.desktop"],
        File["${user_homedir}/.config/autostart/generic-worker-session-agent.desktop"],
      ],
    }
  } else {
    file { "${user_homedir}/.config/autostart/generic-worker-session-agent.desktop":
      ensure => absent,
    }
    # Explicitly undo static-mode startup state before restoring the legacy
    # per-user GNOME launcher. /var/lib/generic-worker is intentionally kept:
    # its signing key is the static worker identity and deleting it on a mode
    # change would be an unexpected destructive operation.
    service { 'generic-worker.service':
      ensure   => stopped,
      enable   => false,
      provider => systemd,
      before   => File['/etc/systemd/system/generic-worker.service'],
    }

    file { '/etc/systemd/system/generic-worker.service':
      ensure  => absent,
      notify  => Exec['reload linux generic worker systemd'],
      require => Service['generic-worker.service'],
    }

    file { '/usr/local/bin/run-generic-worker-root.sh':
      ensure => absent,
    }

    file { "${user_homedir}/.config/autostart/gnome-terminal.desktop":
      ensure  => file,
      content => template('linux_generic_worker/gnome-terminal.desktop.erb'),
      require => File["${user_homedir}/.config/autostart"],
    }
  }

  # TODO: cleanup
  # from build-puppet, seems not needed for modern talos/raptor

  #         host { $taskcluster_host:
  #             ip => '127.0.0.1'
  #         }

  #         httpd::config { 'proxy.conf':
  #             content => template('generic_worker/proxy-httpd.conf.erb'),
  #         }
}
