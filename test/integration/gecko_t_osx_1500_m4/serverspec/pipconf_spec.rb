require_relative 'spec_helper'

# The global pip.conf pinned pip to the internal mirror; it should be gone.
describe file('/Library/Application Support/pip/pip.conf') do
  it { should_not exist }
end
