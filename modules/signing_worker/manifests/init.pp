# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.
define signing_worker (
  String $role,
  String $user,
  String $password,
  String $salt,
  String $iterations,
  String $scriptworker_base,
  String $dmg_prefix,
  String $cot_product,
  Array $supported_behaviors,
  String $keychain_filename,
  Hash $worker_config,
  Hash $role_config,
  String $python_version,
  Variant[String, Undef] $widevine_user = undef,
  Variant[String, Undef] $widevine_key = undef,
  Variant[String, Undef] $widevine_filename = undef,
  String $worker_type_prefix = '',
  String $worker_id_suffix = '',
  String $group = 'staff',
  Variant[String, Undef] $ed_key_filename = undef,
  Array[String] $provision_profiles = [],
) {
  $virtualenv_dir           = "${scriptworker_base}/.venv"
  $certs_dir                = "${scriptworker_base}/certs"
  $provision_profiles_dir   = "${scriptworker_base}/provisionprofiles"
  $requirements             = "${scriptworker_base}/requirements.txt"
  $scriptworker_config_file = "${scriptworker_base}/scriptworker.yaml"
  $script_config_file       = "${scriptworker_base}/script_config.yaml"
  $scriptworker_wrapper     = "${scriptworker_base}/scriptworker_wrapper.sh"
  $launchctl_wrapper        = "${scriptworker_base}/launchctl_wrapper.sh"
  $enable_scriptworker      = "${scriptworker_base}/enable_scriptworker.sh"
  $launchd_script_name      = "org.mozilla.scriptworker.${user}"
  $launchd_script           = "/Library/LaunchDaemons/${launchd_script_name}.plist"

  # Dep workers have a non-deterministic suffix
  if $facts['networking']['hostname'] =~ /.*-mac-v4-(dep)?signing(\d+).*/ {
    $worker_number = $2
  } else {
    $worker_number = 'unknown'
  }
  $worker_id = "${worker_type_prefix}${worker_config['worker_type']}-${worker_number}${worker_id_suffix}"
  $worker_type = "${worker_type_prefix}${worker_config['worker_type']}"
  $worker_group = $worker_type

  $ed_key_path = $ed_key_filename? {
    undef => '/dev/null',
    default => "${certs_dir}/${ed_key_filename}",
  }
  $widevine_cert_path = "${certs_dir}/${widevine_filename}"
  $keychain_path = "${certs_dir}/${keychain_filename}"

  signing_worker::system_user { "create_user_${user}":
    user       => $user,
    password   => $password,
    salt       => $salt,
    iterations => $iterations,
  }

  $required_directories = [
    $scriptworker_base,
    "${scriptworker_base}/logs",
  ]
  file { $required_directories:
    ensure => 'directory',
    owner  => $user,
    group  => $group,
    mode   => '0750',
  }
  file { "${scriptworker_base}/certs":
    ensure => 'directory',
    owner  => $user,
    group  => $group,
    mode   => '0700',
  }

  # iscript resolves a task's provisioning-profile-config entries by filename
  # in the parent of its work_dir, which is this directory. It copies each
  # profile into the signed app with copy2, so the mode set here ships inside
  # the app bundle: keep it world-readable.
  file { $provision_profiles_dir:
    ensure => 'directory',
    owner  => $user,
    group  => $group,
    mode   => '0755',
  }
  $provision_profiles.each |String $profile| {
    file { "${provision_profiles_dir}/${profile}":
      source => "puppet:///modules/signing_worker/${profile}",
      owner  => $user,
      group  => $group,
      mode   => '0644',
    }
  }

  $tc_scope_prefix = $cot_product ? {
    'firefox' => $worker_config['ff_taskcluster_scope_prefix'],
    'enterprise' => $worker_config['enterprise_taskcluster_scope_prefix'],
    'thunderbird' => $worker_config['tb_taskcluster_scope_prefix'],
    'mozillavpn' => $worker_config['vpn_taskcluster_scope_prefix'],
    'adhoc' => $worker_config['adhoc_taskcluster_scope_prefix'],
    'taskcluster' => $worker_config['tc_taskcluster_scope_prefix'],
  }
  $tc_client_id = $cot_product ? {
    'firefox' => $worker_config['ff_taskcluster_client_id'],
    'enterprise' => $worker_config['enterprise_taskcluster_client_id'],
    'thunderbird' => $worker_config['tb_taskcluster_client_id'],
    'mozillavpn' => $worker_config['vpn_taskcluster_client_id'],
    'adhoc' => $worker_config['adhoc_taskcluster_client_id'],
    'taskcluster' => $worker_config['tc_taskcluster_client_id'],
  }
  $tc_access_token = $cot_product ? {
    'firefox' => $worker_config['ff_taskcluster_access_token'],
    'enterprise' => $worker_config['enterprise_taskcluster_access_token'],
    'thunderbird' => $worker_config['tb_taskcluster_access_token'],
    'mozillavpn' => $worker_config['vpn_taskcluster_access_token'],
    'adhoc' => $worker_config['adhoc_taskcluster_access_token'],
    'taskcluster' => $worker_config['tc_taskcluster_access_token'],
  }

  $github_oauth_token = dig($worker_config, 'github_oauth_token')

  # TODO: Remove this once the new virtualenvs (.venv) have been deployed
  file { "${scriptworker_base}/virtualenv":
    ensure    => 'absent',
    recurse   => true,
    purge     => true,
    force     => true,
    max_files => 100000,
  }

  # Setting up the virtualenv happens in 3 stages:
  # 1) Create it
  # 2) Clone the scriptworker-scripts repo
  # 3) Install iscript and its dependencies
  $scriptworker_scripts_clone_dir = "${scriptworker_base}/scriptworker-scripts"

  # uv resolves the interpreter when it builds a venv, recording the
  # patch-specific prefix rather than the /usr/local/bin/python3 symlink that
  # points at it. So this one check covers a python upgrade, a downgrade, and a
  # base interpreter that has been deleted out from under the venv: in each case
  # the venv is rebuilt rather than left stale, which is what lets a python bump
  # be a one-line hiera change.
  # The /bin/test -x prefix is load-bearing, not defensive. Puppet's posix exec
  # provider resolves the first token of a guard and fails the whole resource
  # with "Could not find command" when that token is an absolute path that does
  # not exist - so leading with ${virtualenv_dir}/bin/python errors out in
  # exactly the two states this is meant to detect: no venv yet on a fresh
  # signer, and a venv whose interpreter symlink is dangling. Leading with a
  # binary that always exists lets the guard return false and the rebuild run.
  # Absolute /usr/bin/grep because this string guards two execs whose $path
  # arrays differ, and the venv one does not carry /usr/bin.
  $venv_python_matches = "/bin/test -x ${virtualenv_dir}/bin/python && ${virtualenv_dir}/bin/python -V | /usr/bin/grep -qFx 'Python ${python_version}'"

  # launchd has to let go of the venv before it is replaced. The daemon is
  # KeepAlive, so stopping scriptworker any other way just has launchd restart it
  # on a venv that is being rebuilt underneath it. Runs as root, because the
  # daemon is in the system domain and $user cannot unload it.
  exec { "stop scriptworker ${scriptworker_base}":
    command => "/bin/launchctl unload ${launchd_script}",
    onlyif  => "/bin/launchctl list | grep -qwF ${launchd_script_name}",
    unless  => $venv_python_matches,
    path    => ['/bin', '/usr/bin'],
  }

  # --clear rebuilds in place, so this covers both the first install and a
  # replacement. --no-python-downloads stops uv from quietly fetching its own
  # copy of $python_version into the worker's home when the pinned interpreter is
  # not installed: it fails the run instead, and leaves the existing venv alone.
  exec { "install ${scriptworker_base} virtualenv":
    command => "uv venv --python ${python_version} --no-python-downloads --clear",
    cwd     => $scriptworker_base,
    user    => $user,
    group   => $group,
    unless  => $venv_python_matches,
    path    => ['/usr/local/bin', '/bin', '/usr/sbin'],
    require => [File[$scriptworker_base], Exec["stop scriptworker ${scriptworker_base}"]],
  }

  vcsrepo { $scriptworker_scripts_clone_dir:
    ensure   => latest,
    provider => git,
    source   => 'https://github.com/mozilla-releng/scriptworker-scripts',
    revision => $worker_config['scriptworker_scripts_revision'],
    user     => $user,
    group    => $group,
    require  => File[$scriptworker_base],
  }
  $ss_deps = [
    Vcsrepo[$scriptworker_scripts_clone_dir],
    Exec["install ${scriptworker_base} virtualenv"],
  ]
  exec { "install ${scriptworker_base} iscript":
    command     => 'uv sync --active --locked --inexact --package iscript --extra scriptworker',
    cwd         => $scriptworker_scripts_clone_dir,
    environment => [
      "VIRTUAL_ENV=${scriptworker_base}/.venv",
    ],
    user        => $user,
    group       => $group,
    refreshonly => true,
    subscribe   => $ss_deps,
    require     => $ss_deps,
    path        => ['/usr/local/bin', '/bin', '/usr/sbin'],
    timeout     => 900,
  }

  # Repairs a venv that has no scriptworker in it. A run interrupted between
  # `uv venv --clear` and a completed sync leaves exactly that, and the venv
  # rebuild's version guard treats it as finished, so nothing else ever notices.
  #
  # It has to be a second exec. The sync above is refreshonly because a revision
  # bump must re-sync even when scriptworker is already installed, and puppet's
  # refresh honours unless - so one guarded exec would skip that bump.
  exec { "repair ${scriptworker_base} iscript":
    command     => 'uv sync --active --locked --inexact --package iscript --extra scriptworker',
    cwd         => $scriptworker_scripts_clone_dir,
    environment => [
      "VIRTUAL_ENV=${scriptworker_base}/.venv",
    ],
    user        => $user,
    group       => $group,
    unless      => "/bin/test -x ${virtualenv_dir}/bin/scriptworker",
    path        => ['/usr/local/bin', '/bin', '/usr/sbin'],
    timeout     => 900,
    require     => Exec["install ${scriptworker_base} iscript"],
  }

  if $widevine_filename {
    $widevine_clone_dir = "${scriptworker_base}/widevine"

    file { $widevine_clone_dir:
      ensure => 'directory',
      owner  => $user,
      group  => $group,
      mode   => '0755',
      before => Exec["clone widevine ${scriptworker_base}"],
    }

    # We only clone this once for three reasons:
    # 1) It is almost never updated
    # 2) We don't support general code deployments through puppet (yet)
    # 3) The clone url contains a github token, which we don't want sitting around on disk
    #
    # In an ideal world we'd still use `vcsrepo` for this, but it breaks after we
    # clean up the token, so we're stuck with this for now.
    exec { "clone widevine ${scriptworker_base}":
      command => "git clone https://${widevine_user}:${widevine_key}@github.com/mozilla-services/widevine ${widevine_clone_dir}",
      cwd     => $scriptworker_base,  # new
      user    => $user,
      group   => $group,
      unless  => "test -d ${widevine_clone_dir}/src",
      path    => ['/bin', '/usr/bin'],
      require => [File[$scriptworker_base], File[$widevine_clone_dir]],
    }
    # This has credentials in it. Clean up.
    ->file { "Remove widevine directory ${scriptworker_base}":
      ensure  => absent,
      path    => "${widevine_clone_dir}/.git",
      recurse => true,
      purge   => true,
      force   => true,
    }
    exec { "install ${scriptworker_base} widevine":
      command     => 'uv pip install .',
      cwd         => $widevine_clone_dir,
      environment => [
        "VIRTUAL_ENV=${scriptworker_base}/.venv",
      ],
      user        => $user,
      group       => $group,
      refreshonly => true,
      subscribe   => [Exec["clone widevine ${scriptworker_base}"], Exec["install ${scriptworker_base} virtualenv"]],
      require     => [Exec["clone widevine ${scriptworker_base}"], Exec["install ${scriptworker_base} virtualenv"]],
      path        => ['/usr/local/bin', '/bin', '/usr/sbin'],
    }
  }

  # XXX once we:
  #     - get the virtualenv to re-run pip on requirements.txt change,
  #     - get the scriptworker to restart on config or python change, and
  #     - get puppet running periodically,
  #     we can upgrade scriptworker and python deps without sshing in.

  # scriptworker config
  file { $script_config_file:
    content => template('signing_worker/script_config.yaml.erb'),
    owner   => $user,
    group   => $group,
    mode    => '0400',
  }
  file { $scriptworker_config_file:
    content => template('signing_worker/scriptworker.yaml.erb'),
    owner   => $user,
    group   => $group,
    mode    => '0400',
  }

  file { $scriptworker_wrapper:
    content => template('signing_worker/scriptworker_wrapper.sh.erb'),
    mode    => '0700',
    owner   => $user,
    group   => $group,
  }

  file { $launchd_script:
    content => template('signing_worker/org.mozilla.scriptworker.plist.erb'),
    mode    => '0644',
  }
  file { $launchctl_wrapper:
    content => template('signing_worker/launchctl_wrapper.sh.erb'),
    mode    => '0755',
    owner   => $user,
    group   => $group,
  }
  file { $enable_scriptworker:
    content => template('signing_worker/enable_scriptworker.sh.erb'),
    mode    => '0755',
    owner   => $user,
    group   => $group,
  }
  exec { "${user}_launchctl_load":
    command     => "/bin/bash ${$launchctl_wrapper}",
    refreshonly => true,
    subscribe   => [
      Exec["install ${scriptworker_base} iscript"],
      File[$launchd_script],
      File[$launchctl_wrapper],
      File[$scriptworker_config_file],
      File[$scriptworker_wrapper],
    ],
  }

  # Loads the daemon whenever an enabled worker has a scriptworker to run but is
  # not listed. Every other route back up from the unload goes through
  # refreshonly edges, so this is the one that converges rather than reacting.
  #
  # Without it, a run that dies between the unload and a completed sync stops
  # the signer for good: on the next run the stop exec's onlyif is false
  # (already unloaded) and the venv guard is true (already rebuilt), so nothing
  # fires and puppet reports green over an offline host.
  #
  # onlyif tests the binary, so a half-built venv is never loaded into a
  # KeepAlive crash loop.
  exec { "ensure scriptworker loaded ${scriptworker_base}":
    command => "/bin/bash ${launchctl_wrapper}",
    onlyif  => "/bin/test -f ${scriptworker_base}/.enabled && /bin/test -x ${virtualenv_dir}/bin/scriptworker",
    unless  => "/bin/launchctl list | /usr/bin/grep -qwF ${launchd_script_name}",
    path    => ['/bin', '/usr/bin'],
    require => [
      File[$launchctl_wrapper],
      File[$launchd_script],
      Exec["repair ${scriptworker_base} iscript"],
      Exec["${user}_launchctl_load"],
    ],
  }
}
