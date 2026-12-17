#!/usr/bin/env ruby
# Compile linux_packages::xvfb and run its APT refresh guard against a fixture stamp.
require 'tmpdir'
require 'open3'
require 'fileutils'
require 'puppet'

def check(condition, message)
  raise message unless condition
end

repo_root = File.expand_path('..', __dir__)
Dir.mktmpdir('linux-xvfb-test-') do |tmp|
  Puppet.initialize_settings(['--confdir', tmp, '--vardir', tmp, '--logdir', tmp])
  manifest = File.join(tmp, 'site.pp')
  File.write(manifest, "include linux_packages::xvfb\n")
  environment = Puppet::Node::Environment.create(:production, [File.join(repo_root, 'modules')], manifest)
  facts = Puppet::Node::Facts.new('test.example.com', { 'os' => { 'name' => 'Ubuntu' } })
  catalog = Puppet::Parser::Compiler.compile(Puppet::Node.new('test.example.com', environment: environment, facts: facts))

  refresh = catalog.resource('Exec', 'apt-update-xvfb')
  stamp = '/var/lib/apt/xvfb-update-stamp'
  check(refresh[:command] == "/usr/bin/apt-get update && /usr/bin/touch #{stamp}", 'refresh must write the stamp')
  check(refresh[:provider] == 'shell', 'refresh needs the shell provider')

  fixture = File.join(tmp, 'stamp')
  guard = refresh[:unless].gsub(stamp, fixture).gsub('/usr/bin/find', 'find').gsub('/bin/grep', 'grep')
  run = -> { Open3.capture2e('/bin/sh', '-c', guard)[1].success? }

  check(!run.call, 'missing stamp must refresh')
  FileUtils.touch(fixture)
  check(run.call, 'fresh stamp must skip refresh')
  File.utime(Time.now - 25 * 3600, Time.now - 25 * 3600, fixture)
  check(!run.call, 'stamp older than a day must refresh')
  puts 'Passed: xvfb APT refresh runs when the stamp is missing or older than a day'
end
