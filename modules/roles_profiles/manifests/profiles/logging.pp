# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::logging (
  String $worker_type         = '',  # not used by windows
  String $stackdriver_project = 'none',
  String $syslog_host         = 'syslog1.private.mdc1.mozilla.com',
  Integer $syslog_port        = 514,
  String $mac_log_level       = '17',
  Boolean $tail_worker_logs   = false,
  Optional[String] $worker_stdout = undef,
  Optional[String] $worker_stderr = undef,
  Boolean $mac_mini_only = false,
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
      $host = lookup('papertrail.host', { 'default_value' => $mac_mini_only ? { true => undef, false => $syslog_host } })
      $port = lookup('papertrail.port', { 'default_value' => $mac_mini_only ? { true => undef, false => $syslog_port } })
      $is_mini = dig($facts, 'system_profiler', 'model_name') == 'Mac mini'

      if $mac_mini_only and $is_mini and !($host and $port) {
        warning('Mac mini Papertrail logging needs a host and port from Hiera')
      } elsif !$mac_mini_only or $is_mini {
        if $mac_mini_only {
          # The Intel td-agent package needs Rosetta before installing gems on ARM.
          include packages::rosetta_2
          Class['packages::rosetta_2'] -> Class['packages::td_agent']
        }

        class { 'fluentd':
          worker_type             => $worker_type,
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
          limit_papertrail_buffer => $mac_mini_only,
        }
      }
    }
    default: {
      fail("${facts['os']['name']} not supported")
    }
  }
}
