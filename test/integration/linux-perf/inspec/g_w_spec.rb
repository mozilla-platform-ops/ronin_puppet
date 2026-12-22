require_relative 'spec_helper'

generic_worker_version = command('/usr/local/bin/generic-worker --short-version').stdout.strip.sub(/\Av/, '')
direct_worker = Gem::Version.new(generic_worker_version) >= Gem::Version.new('115.0.0')

# binaries

describe command('generic-worker --version') do
  its(:exit_status) { should eq 0 }
    # TODO: check version?
  its(:stdout) { should match /generic-worker/ }
end

describe file('/usr/local/bin/generic-worker') do
  it { should exist }
  it { should be_executable }
end

describe file('/usr/local/bin/livelog') do
  it { should exist }
  it { should be_executable }
end

describe file('/usr/local/bin/taskcluster-proxy') do
  it { should exist }
  it { should be_executable }
end

describe file('/usr/local/bin/start-worker') do
  if direct_worker
    it { should_not exist }
  else
    it { should exist }
    it { should be_executable }
  end
end

describe file('/usr/local/bin/quarantine-worker') do
  it { should_not exist }
end

describe file('/usr/local/share/generic-worker/bugzilla-utils.sh') do
  it { should_not exist }
end

describe file('/usr/local/bin/run-start-worker.sh') do
  it { should exist }
  it { should be_executable }
  its('content') { should_not match /TASKCLUSTER_ACCESS_TOKEN|quarantine-worker/ }
end

describe file('/usr/local/bin/run-generic-worker.sh') do
  it { should_not exist }
end

# config

worker_engine = file('/etc/taskcluster-worker-engine').content.strip

describe file('/etc/taskcluster-worker-engine') do
  it { should exist }
  it { should be_owned_by 'root' }
  it { should be_grouped_into 'root' }
  its('mode') { should cmp '0644' }
  its('content') { should match /\A(simple|multiuser-static)\n\z/ }
end

static_worker = worker_engine == 'multiuser-static'
worker_state_dir = static_worker ? '/var/lib/generic-worker' : '/home/cltbld'
worker_owner = static_worker ? 'root' : 'cltbld'
worker_launcher = static_worker ? '/usr/local/bin/run-generic-worker-root.sh' : '/usr/local/bin/run-start-worker.sh'
worker_config = "#{worker_state_dir}/generic-worker.config"

if static_worker
  describe file('/etc/systemd/system/generic-worker.service') do
    it { should exist }
    it { should be_owned_by 'root' }
    it { should be_grouped_into 'root' }
    its('mode') { should cmp '0644' }
    its('content') { should match %r{WorkingDirectory=/var/lib/generic-worker} }
    its('content') { should match %r{ExecStart=/usr/local/bin/run-generic-worker-root\.sh$} }
    its('content') { should match /^Environment=GW_SESSION_AGENT=1$/ }
  end

  describe service('generic-worker.service') do
    it { should be_enabled }
  end

  describe file('/usr/local/bin/run-generic-worker-root.sh') do
    it { should exist }
    it { should be_owned_by 'root' }
    it { should be_grouped_into 'root' }
    its('mode') { should cmp '0700' }
    its('content') { should match %r{/usr/local/bin/generic-worker-session-test} }
  end

  describe file('/home/cltbld/.config/autostart/generic-worker-session-agent.desktop') do
    it { should exist }
    it { should be_owned_by 'cltbld' }
    its('content') { should match %r{^Exec=/usr/local/bin/generic-worker-session-test launch-agent$} }
  end

  describe file('/home/cltbld/tasks/cltbld') do
    it { should be_directory }
    it { should be_owned_by 'cltbld' }
    its('mode') { should cmp '0700' }
  end

  describe file('/var/lib/generic-worker') do
    it { should be_directory }
    it { should be_owned_by 'root' }
    it { should be_grouped_into 'root' }
    its('mode') { should cmp '0700' }
  end

  describe file('/var/lib/generic-worker/next-task-user.json') do
    it { should exist }
    it { should be_owned_by 'root' }
    it { should be_grouped_into 'root' }
    its('mode') { should cmp '0600' }
    its('content') { should match /"name": "cltbld"/ }
  end

  describe file('/home/cltbld/.config/autostart/gnome-terminal.desktop') do
    it { should_not exist }
  end

  describe file('/home/cltbld/generic-worker.config') do
    it { should_not exist }
  end

  describe file('/var/lib/generic-worker/generic-worker.ed25519.signing.key') do
    it { should exist }
    its('owner') { should eq 'root' }
    its('group') { should eq 'root' }
    its('mode') { should cmp '0600' }
  end
else
  describe file('/home/cltbld/.config/autostart/generic-worker-session-agent.desktop') do
    it { should_not exist }
  end
  describe file('/etc/systemd/system/generic-worker.service') do
    it { should_not exist }
  end

  describe file('/usr/local/bin/run-generic-worker-root.sh') do
    it { should_not exist }
  end

  describe file('/home/cltbld/.config/autostart/gnome-terminal.desktop') do
    it { should exist }
  end
end

if direct_worker
  describe file('/etc/start-worker.yml') do
    it { should_not exist }
  end

  describe file(worker_config) do
    it { should exist }
    its('owner') { should eq worker_owner }
    its('group') { should eq worker_owner }
    its('mode') { should cmp '0600' }
    if static_worker
      it { should_not be_readable.by_user('cltbld') }
    else
      it { should be_readable.by_user('cltbld') }
    end
    its('content') { should_not match /"checkForNewDeploymentEverySecs"\s*:/ }
  end

  describe json(worker_config) do
    its(['ed25519SigningKeyLocation']) { should eq "#{worker_state_dir}/generic-worker.ed25519.signing.key" }
    its(['numberOfTasksToRun']) { should eq 1 }
    its(['disableReboots']) { should eq true }
    its(['shutdownMachineOnInternalError']) { should eq false }
    its(['workerGroup']) { should_not be_empty }
    its(['workerId']) { should_not be_empty }
  end

  describe file(worker_launcher) do
    expected_command = static_worker ? "'/usr/local/bin/generic-worker-session-test' run --config" : '/usr/local/bin/generic-worker run --config'
    its('content') { should include expected_command }
    its('content') { should_not include '/usr/local/bin/start-worker' }
  end
else
  start_worker_version = command('/usr/local/bin/start-worker --short-version').stdout.strip.sub(/\Av/, '')

  describe file('/etc/start-worker.yml') do
    it { should exist }
    if static_worker
      its('owner') { should eq 'root' }
      its('group') { should eq 'root' }
      its('mode') { should cmp '0600' }
    elsif Gem::Version.new(start_worker_version) >= Gem::Version.new('115.0.1')
      its('owner') { should eq 'cltbld' }
      its('group') { should eq 'cltbld' }
      its('mode') { should cmp '0600' }
    else
      its('owner') { should eq 'root' }
      its('group') { should eq 'root' }
      its('mode') { should cmp '0644' }
    end
  end

  describe yaml('/etc/start-worker.yml') do
    if Gem::Version.new(start_worker_version) >= Gem::Version.new('115.0.0')
      its(['cacheOverRestarts']) { should eq '' }
    else
      its(['cacheOverRestarts']) { should eq true }
    end
    its(['worker', 'configPath']) { should eq worker_config }
    its(['workerConfig', 'checkForNewDeploymentEverySecs']) { should eq 0 }
  end

  describe file(worker_launcher) do
    its('content') { should include '/usr/local/bin/start-worker' }
  end
end

# The legacy watchdog is removed even on already-provisioned hosts.
describe file('/opt/relops-check_gw/check_gw.py') do
  it { should_not exist }
end

describe file('/lib/systemd/system/check_gw.timer') do
  it { should_not exist }
end

describe file('/lib/systemd/system/check_gw.service') do
  it { should_not exist }
end

describe service('check_gw.timer') do
  it { should_not be_enabled }
end
