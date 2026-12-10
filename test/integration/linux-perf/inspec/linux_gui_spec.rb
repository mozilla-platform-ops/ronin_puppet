require_relative 'spec_helper'

if os.family == 'debian' && (os.release.start_with?('18.04') or os.release.start_with?('22.04'))

  # packages

  describe package('xrestop') do
    it { should be_installed }
  end

  describe package('gnome-settings-daemon') do
    it { should be_installed }
  end

  # files

  describe file('/etc/X11/xorg.conf') do
    it { should exist }
  end

  describe file('/lib/systemd/system/x11.service') do
    it { should exist }
  end

  describe file('/lib/systemd/system/Xsession.service') do
    it { should exist }
  end

  describe file('/home/cltbld/.xsessionrc') do
    it { should exist }
  end

  describe file('/etc/X11/Xwrapper.config') do
    it { should exist }
  end

  describe file('/etc/X11/edid.bin') do
    it { should exist }
  end

  describe file('/usr/local/bin/changeresolution.sh') do
    it { should exist }
  end

  # TODO: check more xdg/autostart files

  describe file('/etc/xdg/autostart/gnome-software-service.desktop') do
    it { should exist }
  end

  # appearance: check ~cltbld files
  describe file('/home/cltbld/.config/gnome-initial-setup-done') do
    it { should exist }
  end

  # verify the colord fix is in place
  describe file('/etc/systemd/system/graphical.target') do
    it { should exist }
    its('content') do
      should match(/After=multi-user.target rescue.service rescue.target display-manager.service colord.service/)
    end
    its('content') { should match(/Wants=display-manager.service colord.service/) }
  end
elsif os.family == 'debian' && os.release.start_with?('24.04')
  # packages
  describe package('xrestop') do
    it { should be_installed }
  end

  describe package('gnome-settings-daemon') do
    it { should be_installed }
  end

  describe package('gnome-session') do
    it { should be_installed }
  end

  describe package('gnome-shell') do
    it { should be_installed }
  end

  describe package('gnome-panel') do
    it { should be_installed }
  end

  describe package('gnome-initial-setup') do
    it { should_not be_installed }
  end

  # files
  describe file('/etc/xdg/autostart/org.gnome.DejaDup.Monitor.desktop') do
    it { should exist }
  end

  describe file('/etc/xdg/autostart/update-notifier.desktop') do
    it { should exist }
  end

  describe file('/etc/xdg/autostart/gnome-software-service.desktop') do
    it { should exist }
  end

  unless input('wayland', value: false)
    describe file('/home/cltbld/.config/autostart/gnome-terminal.desktop') do
      if os.release.start_with?('24.04')
        it { should_not exist }
      else
        its('content') { should include 'Exec=gnome-terminal -- /usr/local/bin/run-start-worker-wrapper.sh' }
      end
    end

    ['/etc/X11/Xwrapper.config', '/etc/X11/edid.bin',
     '/usr/share/X11/xorg.conf.d/99-serverflags.conf',
     '/usr/share/X11/xorg.conf.d/50-display.conf'].each do |path|
      describe file(path) do
        it { should exist }
      end
    end

    describe file('/etc/X11/xorg.conf.d/20-intel-primary.conf') do
      it { should exist }
      its('content') { should match(/Identifier "Intel P580"/) }
      its('content') { should match(/Driver "modesetting"/) }
      its('content') { should match(/BusID "PCI:0:2:0"/) }
      its('content') { should match(/Option "PrimaryGPU" "true"/) }
    end
  end

  describe file('/home/cltbld/.fonts.conf') do
    it { should exist }
  end

  describe file('/home/cltbld/.pip/pip.conf') do
    it { should exist }
  end

  describe file('/home/cltbld/.config/pulse/client.conf') do
    it { should_not exist }
  end

  describe file('/etc/gdm3/custom.conf') do
    it { should exist }
  end

  # directories
  describe file('/home/cltbld/.pip') do
    it { should be_directory }
  end

  describe file('/home/cltbld/.config/pulse') do
    it { should be_directory }
  end

  describe file('/home/cltbld/.config/systemd') do
    it { should be_directory }
  end

  describe file('/home/cltbld/.config/systemd/user') do
    it { should be_directory }
  end

  # services
  describe service('gdm3') do
    it { should be_enabled }
    # won't be running on test systems yet
    # it { should be_running }
  end

  # nvidia packages should be absent -- they conflict with the intel GPU on the
  # moonshot workers, which is why linux_gui purges them.
  #
  # Firmware is excluded deliberately. Ubuntu ships linux-firmware-nvidia-graphics
  # in the base image; it is a firmware blob, not part of the driver stack, it is
  # inert on an intel GPU, and puppet neither installs nor removes it. The previous
  # form of this test was `dpkg -l | grep nvidia-`, which substring-matched the whole
  # dpkg line and so failed on that package while the role was behaving correctly.
  #
  # Everything else that was caught before is still caught, including
  # xserver-xorg-video-nvidia-*, which does not start with "nvidia-".
  describe command("dpkg-query -W -f='${Package}\\n' | grep nvidia | grep -v '^linux-firmware-'") do
    its(:stdout) { should eq "" }
  end

  describe file('/etc/NetworkManager/conf.d/unmanaged-devices.conf') do
    its('content') { should eq "[keyfile]\nunmanaged-devices=interface-name:eno1d1\n" }
    it { should be_owned_by 'root' }
    its('mode') { should cmp '0644' }
  end

  # systemd-networkd should be disabled
  describe service('systemd-networkd') do
    it { should_not be_enabled }
  end

  # apparmor profile should be present
  describe file('/etc/apparmor.d/firefox-local') do
    it { should exist }
  end
else
  # shouldn't be here
  # for other OS families or versions, show error
  describe command('false') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should_not match(/NONO/) }
  end
end
