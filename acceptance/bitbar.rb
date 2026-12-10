test_name 'Bitbar device pool on Ubuntu 22.04'
host = hosts.fetch(0)

step 'Install the OpenVox 8 agent in the disposable guest' do
  on(host, '. /etc/os-release && test "$ID:$VERSION_ID" = ubuntu:22.04')
  on(host, 'curl -fsSLo /tmp/openvox-release.deb https://apt.voxpupuli.org/openvox8-release-ubuntu22.04.deb')
  on(host, 'sudo dpkg -i /tmp/openvox-release.deb && sudo apt-get -o Acquire::Retries=6 update && sudo apt-get -y install openvox-agent')
end

step 'Apply the masterless role with the same test guard as Kitchen' do
  on(host, <<~'SH', acceptable_exit_codes: [0, 2])
    cd ~/ronin || exit 1
    { cat manifests/site.pp && echo 'include roles_profiles::roles::bitbar_devicepool'; } > bitbar.pp || exit 1
    sudo env FACTER_running_in_test_kitchen=true FACTER_puppet_role=bitbar_devicepool \
      /opt/puppetlabs/bin/puppet apply --detailed-exitcodes \
      --modulepath "$PWD/modules:$PWD/r10k_modules" --hiera_config "$PWD/hiera.yaml" bitbar.pp
  SH
end

step 'Verify unit files, service state and the Puppet launcher' do
  %w[bitbar bitbar-v3 bitbar-slack_alert bitbar-influx_logger bitbar-last_started_alert].each do |unit|
    file = "/etc/systemd/system/#{unit}.service"
    on(host, "test -f #{file}")
    assert_equal 'root:root:644', on(host, "stat -c '%U:%G:%a' #{file}").stdout.strip
    on(host, "grep -qx 'User=bitbar' #{file}")
  end
  %w[bitbar bitbar-v3].each { |unit| on(host, "systemctl status #{unit}", acceptable_exit_codes: [3]) }
  on(host, 'systemctl status bogus_service_939122', acceptable_exit_codes: [4])
  on(host, 'systemctl status ssh')
  on(host, 'test -f /usr/local/bin/run-puppet.sh && test -x /usr/local/bin/run-puppet.sh')
end

step 'Verify users, checkout, Python environments and monitoring' do
  groups = on(host, 'id -Gn aerickson').stdout.split
  %w[aerickson wheel].each { |group| assert_includes groups, group }
  on(host, 'id bitbar')
  on(host, 'sudo -u bitbar git -C /home/bitbar/mozilla-bitbar-devicepool status')
  %w[/home/bitbar/mozilla-bitbar-devicepool/.venv/bin/python /home/bitbar/android-tools/devicepool_last_started_alert/venv/bin/python].each do |python|
    assert_match(/Python 3/, on(host, "sudo #{python} --version").stdout)
  end
  on(host, 'python3 --version')
  assert_equal 'install ok installed', on(host, %q{dpkg-query -W -f='${Status}' telegraf}).stdout.strip
end
