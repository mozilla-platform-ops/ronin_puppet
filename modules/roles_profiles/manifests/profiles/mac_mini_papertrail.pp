# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::mac_mini_papertrail {
  # Use the product name: newer minis have generic identifiers such as Mac16,10.
  if $facts['os']['name'] == 'Darwin' and dig($facts, 'system_profiler', 'model_name') == 'Mac mini' {
    # run-puppet loads /var/root/vault.yaml into Hiera. Do not contact live Vault.
    $host = lookup('papertrail.host', { 'default_value' => undef })
    $port = lookup('papertrail.port', { 'default_value' => undef })

    if $host and $port {
      # The Intel td-agent package needs Rosetta before installing its gems on ARM.
      include packages::rosetta_2
      Class['packages::rosetta_2'] -> Class['packages::td_agent']
      class { 'fluentd':
        worker_type             => $facts['puppet_role'],
        syslog_host             => $host,
        syslog_port             => Integer($port),
        limit_papertrail_buffer => true,
      }
    } else {
      warning('Mac mini Papertrail logging needs a host and port from Hiera')
    }
  }
}
