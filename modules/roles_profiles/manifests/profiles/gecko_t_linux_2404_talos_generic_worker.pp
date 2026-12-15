# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::gecko_t_linux_2404_talos_generic_worker {
  # TODO: make these args to this module and use in call in gecko_t_linux_talos?
  $worker_type  = 'gecko-t-linux-talos-2404'
  $worker_type_under = regsubst($worker_type, '-', '_', 'G')
  $worker_group = regsubst($facts['networking']['fqdn'], '.*\.releng\.(.+)\.mozilla\..*', '\1')

  case $facts['os']['name'] {
    'Ubuntu': {
      require roles_profiles::profiles::cltbld_user
      require linux_host_lifecycle
      Class['roles_profiles::profiles::cltbld_user'] -> Class['linux_host_lifecycle']

      class { 'roles_profiles::profiles::logging_papertrail':
        papertrail_host    => lookup({ 'name' => 'papertrail.host', 'default_value' => '' }),
        papertrail_port    => lookup({ 'name' => 'papertrail.port', 'default_value' => -1 }),
        systemd_units      => ['run-puppet', 'ssh'],
        syslog_identifiers => ['generic-worker', 'run-start-worker', 'sudo'],
      }

      require linux_python
      # TODO: move these lines to linux-base?
      require linux_packages::py3
      require linux_packages::ffmpeg
      require linux_packages::imagemagick
      require linux_packages::psutil_py3
      require linux_packages::python3_zstandard
      require linux_packages::tooltool
      require linux_packages::zstd
      require linux_packages::pulseaudio
      require linux_packages::openbox

      # moved from base to avoid ordering issues with py2/3
      require linux_mercurial

      require linux_talos

      require linux_directory_cleaner
      require linux_cltbld_and_apt_cleaner

      $puppet_repo                  = 'https://github.com/mozilla-platform-ops/ronin_puppet.git'
      $github                       = lookup('github', Hash, 'first', {})

      class { 'puppet::atboot':
        telegraf_user      => lookup('telegraf.user'),
        telegraf_password  => lookup('telegraf.password'),
        puppet_repo        => $puppet_repo,
        puppet_branch      => 'master',
        github_deploy_keys => dig($github, 'deploy_keys'),
        # Note the camelCase key names
        meta_data          => {
          workerType    => $worker_type,
          workerGroup   => $worker_group,
          provisionerId => 'releng-hardware',
          workerId      => $facts['networking']['hostname'],
        },
      }

      $taskcluster_client_id    = lookup("generic_worker.${worker_type_under}.taskcluster_client_id")
      $taskcluster_access_token = lookup("generic_worker.${worker_type_under}.taskcluster_access_token")
      $livelog_secret           = lookup("generic_worker.${worker_type_under}.livelog_secret")
      $worker_engine            = 'multiuser-static'
      $power_profile_rule       = '/etc/polkit-1/rules.d/49-ronin-x11-worker-power-profile.rules'

      if $worker_engine == 'multiuser-static' {
        package { 'polkitd':
          ensure => installed,
        }

        # The system-service worker starts tasks as cltbld outside the active
        # logind session that usually authorizes Raptor's power profile hold.
        file { $power_profile_rule:
          ensure  => file,
          owner   => 'root',
          group   => 'root',
          mode    => '0644',
          source  => 'puppet:///modules/linux_generic_worker/49-ronin-x11-worker-power-profile.rules',
          require => Package['polkitd'],
        }
      } else {
        file { $power_profile_rule:
          ensure => absent,
        }
      }

      class { 'linux_generic_worker':
        taskcluster_client_id     => $taskcluster_client_id,
        taskcluster_access_token  => $taskcluster_access_token,
        livelog_secret            => $livelog_secret,
        worker_group              => $worker_group,
        worker_type               => $worker_type,
        taskcluster_binary_source => 'github',
        generic_worker_version    => 'v115.0.1',
        generic_worker_sha256     => {
          'amd64' => 'ffb93f7d6d306214f5a50b5d90fe59982dbca9a5e7327ae2c80655e006ecfb22',
          'arm64' => '96e3d8bfd02300253614844c4a810b8d158779a659089716d97cd25597b0268b',
        },
        generic_worker_engine     => $worker_engine,
        taskcluster_proxy_version => 'v115.0.1',
        taskcluster_proxy_sha256  => {
          'amd64' => 'c1b7ff32e04825072482ff6b6a0f1fb766f98ec21da000054b5ab63fbcb53c85',
          'arm64' => '2776b2a5a41a435940f3c3336e82f2d9699226fdb8fb3edd121f1a1070891d72',
        },
        livelog_version           => 'v115.0.1',
        livelog_sha256            => {
          'amd64' => '3091a808cf225f34b40532b7c90e6cb3cf638268ca6c38cb7fcbe4de1c0e55b2',
          'arm64' => 'd5cab910a777691b63701173bdd020a00888881df2109ef894fc91c9e0ba2617',
        },
        start_worker_version      => 'v115.0.1',
        start_worker_sha256       => {
          'amd64' => '5cd2950d3b24088339399b91e494a81e0f2007a489e21d2721311c6b4a4cb01f',
          'arm64' => '042daea8ad5553f2768e951bca0d9a6a63f9597f55b3c28e2d6dff2c536a04bf',
        },
        user                      => 'cltbld',
        user_homedir              => '/home/cltbld',
      }

      require linux_generic_worker::check_gw
    }
    default: {
      fail("${facts['os']['name']} not supported")
    }
  }
}
