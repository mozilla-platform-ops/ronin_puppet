require_relative 'spec_helper'

describe file('/etc/td-agent/td-agent.conf') do
  it { should contain '@type papertrail' }
  it { should contain 'papertrail_host papertrail.invalid' }
  it { should contain 'papertrail_port 12345' }
  it { should contain 'total_limit_size 512m' }
  it { should contain 'overflow_action drop_oldest_chunk' }
end

describe command('launchctl print system/td-agent') do
  its(:stdout) { should match(/state = running/) }
end
