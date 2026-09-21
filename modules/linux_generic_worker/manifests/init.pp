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
  # The default retains the existing Linux insecure-worker deployment. A later
  # canary may opt into multiuser-static, which selects the upstream
  # generic-worker-multiuser asset but does not itself change startup identity
  # or task-user assignment.
  Enum['insecure', 'multiuser-static'] $generic_worker_engine = 'insecure',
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

  # v115.0.1 verifies that its credential-bearing config is private to the
  # runner UID. Keep older shared-module consumers on their existing settings.
  # https://github.com/taskcluster/taskcluster/blob/v115.0.1/tools/worker-runner/perms/perms_posix.go
  if versioncmp(regsubst($start_worker_version, '^v', ''), '115.0.1') >= 0 {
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
  $ed25519_signing_key = "${user_homedir}/generic-worker.ed25519.signing.key"

  if $generic_worker_115_or_newer {
    # Standalone hardware workers do not use Worker Manager. Puppet supplies
    # the complete config and the launcher invokes generic-worker directly.
    file { "${user_homedir}/generic-worker.config":
      ensure    => file,
      content   => template('linux_generic_worker/generic-worker.config.erb'),
      owner     => $user,
      group     => $user,
      mode      => '0600',
      show_diff => false,
    }
    $runner_config_ensure = absent
    $runner_config_content = undef
  } else {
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
      user    => $user,
      cwd     => $user_homedir,
      command => "generic-worker new-ed25519-keypair --file ${ed25519_signing_key}",
      unless  => "test -f ${ed25519_signing_key}",
      require => Class['packages::linux_generic_worker'];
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
    "${user_homedir}/.config/autostart/gnome-terminal.desktop":
      content => template('linux_generic_worker/gnome-terminal.desktop.erb');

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
      ensure  => $runner_config_ensure,
      content => $runner_config_content,
      owner   => $runner_config_owner,
      group   => $runner_config_group,
      mode    => $runner_config_mode;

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

  # TODO: cleanup
  # from build-puppet, seems not needed for modern talos/raptor

  #         host { $taskcluster_host:
  #             ip => '127.0.0.1'
  #         }

  #         httpd::config { 'proxy.conf':
  #             content => template('generic_worker/proxy-httpd.conf.erb'),
  #         }
}
