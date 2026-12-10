require_relative 'spec_helper'

describe file('/usr/local/bin/hg') do
  it { should exist }
  it { should be_symlink }
  it { should be_linked_to '/Library/Frameworks/Python.framework/Versions/3.11/bin/hg' }
end

describe file('/etc/paths.d/python3.11') do
  it { should exist }
  its(:content) { should match(%r{/Library/Frameworks/Python\.framework/Versions/3\.11/bin}) }
end

describe command('/Library/Frameworks/Python.framework/Versions/3.11/bin/hg --version') do
  its(:exit_status) { should eq 0 }
  its(:stdout) { should match(/7\.2\.6/) }
end

# fsmonitor breaks `hg purge` (and robustcheckout --purge) on Mercurial 7.2.6
describe file('/Users/cltbld/.hgrc') do
  its(:content) { should_not match(/^fsmonitor\s*=/) }
end

describe command(%q{sudo -u cltbld -H sh -c 'd=$(mktemp -d /tmp/hgpurge.XXXXXX) && cd "$d" && /usr/local/bin/hg init r && cd r && touch junk && /usr/local/bin/hg purge && test ! -e junk; rc=$?; rm -rf "$d"; exit $rc'}) do
  its(:exit_status) { should eq 0 }
end
