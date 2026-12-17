# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::logging (
  String $worker_type         = '',  # not used by windows
  String $stackdriver_project = 'none',
  Optional[String] $syslog_host = undef,
  Optional[Integer] $syslog_port = undef,
  String $mac_log_level       = '17',
  Boolean $tail_worker_logs   = false,
  Optional[String] $worker_stdout = undef,
  Optional[String] $worker_stderr = undef,
  Boolean $limit_papertrail_buffer = true,
) {
  # use a single write-only service account for each project
  $stackdriver_keyid    = lookup("stackdriver.${stackdriver_project}.keyid", { 'default_value' => '' })
  $stackdriver_key      = lookup("stackdriver.${stackdriver_project}.key", { 'default_value' => '' })
  $stackdriver_clientid = lookup("stackdriver.${stackdriver_project}.clientid", { 'default_value' => '' })

  case $facts['os']['name'] {
    'Windows': {
      $log_aggregator  = lookup('windows.external.papertrail')

      if ($facts['custom_win_location'] == 'datacenter') or ($facts['custom_win_location'] == 'azure') {
        if ($facts['custom_win_bootstrap_stage'] != 'complete') {
          $log_level = 'verbose'
        } else {
          $log_level = lookup('win-worker.log.level')
        }
        if ($log_level != 'debug') and ($log_level != 'restricted') and ($log_level != 'verbose') {
          fail("Log level ${log_level} is not supported")
        }
        $conf_file  = "${facts['custom_win_location']}_${log_level}_nxlog.conf"
      } else {
        $conf_file = 'non_datacenter_nxlog.conf'
      }
      class { 'win_nxlog':
        nxlog_dir      => "${facts['custom_win_programfilesx86']}\\nxlog",
        location       => $facts['custom_win_location'],
        node_name      => $facts['networking']['fqdn'],
        log_aggregator => $log_aggregator,
        conf_file      => $conf_file,
      }
      # Bug List
      # https://bugzilla.mozilla.org/show_bug.cgi?id=1520947
    }
    'Darwin': {
      $host = lookup('papertrail.host', { 'default_value' => $syslog_host })
      $port = lookup('papertrail.port', { 'default_value' => $syslog_port })

      if $host and $port {
        # The Intel td-agent package needs Rosetta before installing gems on ARM.
        Exec <| title == 'install_rosetta_2' |> -> Class['packages::td_agent']

        $type = $worker_type ? { '' => $facts['puppet_role'], default => $worker_type }
        class { 'fluentd':
          worker_type             => $type,
          stackdriver_project     => $stackdriver_project,
          stackdriver_keyid       => $stackdriver_keyid,
          stackdriver_key         => $stackdriver_key,
          stackdriver_clientid    => $stackdriver_clientid,
          syslog_host             => $host,
          syslog_port             => Integer($port),
          mac_log_level           => $mac_log_level,
          tail_worker_logs        => $tail_worker_logs,
          worker_stdout           => $worker_stdout,
          worker_stderr           => $worker_stderr,
          limit_papertrail_buffer => $limit_papertrail_buffer,
        }
      } else {
        warning('Papertrail logging needs a host and port from Hiera')
      }
    }
    default: {
      fail("${facts['os']['name']} not supported")
    }
  }
}
