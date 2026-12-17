require_relative 'spec_helper'

# describe package('mercurial'), :if => os[:family] == 'ubuntu' do
#   it { should be_installed }
# end

describe file('/etc/mercurial/hgrc.d/mozilla.rc') do
  it { should exist }
end

# check for extensions

describe file('/usr/local/lib/hgext/robustcheckout.py') do
  it { should exist }
end

# pips

# not installing py2 any longer
# describe command('pip list | grep mercurial') do
#   its(:exit_status) { should eq 0 }
#   its(:stdout) { should match /mercurial/ }
# end

unless os.release.start_with?('24.04')
  describe command('pip3 list | grep mercurial') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should match /mercurial/ }
  end
end

# check version
if os.family == 'debian' && os.release.start_with?('18.04')
  describe command('hg --version') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should match /version 7.2.6/ }
  end
elsif os.family == 'debian' && os.release.start_with?('22.04')
  describe command('hg --version') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should match /version 7.2.6/ }
  end
elsif os.family == 'debian' && os.release.start_with?('24.04')
  describe command('hg --version') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should match /version 7.2.6/ }
  end
  describe command('/usr/bin/which hg') do
    its(:stdout) { should eq "/usr/local/bin/hg\n" }
  end
  describe package('mercurial') do
    it { should_not be_installed }
  end
  describe command('hg config extensions.robustcheckout') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should match %r{/usr/local/lib/hgext/robustcheckout.py} }
  end
  describe command('hg help robustcheckout') do
    its(:exit_status) { should eq 0 }
  end
else
  # shouldn't be here
  # for other OS families or versions, show error
  describe command('false') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should_not match /NONO/ }
  end
end
