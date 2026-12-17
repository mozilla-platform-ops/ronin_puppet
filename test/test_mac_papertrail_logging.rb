#!/usr/bin/env ruby
# Compile only with isolated fake Hiera data; never apply resources or use secrets.
require 'tmpdir'
require 'yaml'
require 'puppet'

repo_root = File.expand_path('..', __dir__)

Dir.mktmpdir('mac-papertrail-test-') do |tmp|
  data_dir = File.join(tmp, 'data')
  Dir.mkdir(data_dir)
  File.write(File.join(tmp, 'hiera.yaml'), <<~HIERA)
    ---
    version: 5
    defaults:
      data_hash: yaml_data
      datadir: data
    hierarchy:
      - name: Test case
        path: "%{facts.test_case}.yaml"
      - name: Test defaults
        path: common.yaml
  HIERA
  File.write(File.join(data_dir, 'common.yaml'), YAML.dump({
    'packages::setup::default_bucket' => 'test-bucket',
    'packages::setup::default_s3_domain' => 'example.invalid'
  }))

  Puppet.initialize_settings([
    '--confdir', tmp, '--vardir', tmp, '--logdir', tmp,
    '--hiera_config', File.join(tmp, 'hiera.yaml')
  ])
  manifest = File.join(tmp, 'site.pp')
  File.write(manifest, <<~'PUPPET')
    if $facts['test_case'] == 'signing' {
      class { 'roles_profiles::profiles::logging':
        worker_type             => 'mac-v3-signing',
        syslog_host             => 'syslog1.private.mdc1.mozilla.com',
        syslog_port             => 514,
        limit_papertrail_buffer => false,
      }
    } else {
      include roles_profiles::profiles::logging
      if $facts['test_case'] == 'm4' {
        include packages::rosetta_2
      }
    }
  PUPPET

  compile = lambda do |test_case, architecture, destination = {}|
    File.write(File.join(data_dir, "#{test_case}.yaml"), YAML.dump('papertrail' => destination))
    environment = Puppet::Node::Environment.create(
      :production, [File.join(repo_root, 'modules'), File.join(repo_root, 'r10k_modules')], manifest
    )
    facts = Puppet::Node::Facts.new('test.example.com', {
      'os' => {
        'name' => 'Darwin',
        'architecture' => architecture,
        'macosx' => { 'version' => { 'major' => '15.0' } }
      },
      'puppet_role' => 'test-mac-mini',
      'test_case' => test_case
    })
    Puppet::Parser::Compiler.compile(
      Puppet::Node.new('test.example.com', environment: environment, facts: facts)
    )
  end

  { 'r8' => ['x86_64', 1], 'm4' => ['arm64', '65535'] }.each do |test_case, (architecture, port)|
    host = "#{test_case}.papertrail.test"
    catalog = compile.call(test_case, architecture, 'host' => host, 'port' => port)
    config = catalog.resource('File', '/etc/td-agent/td-agent.conf')
    raise "#{test_case}: Papertrail config is missing" unless config
    rendered = config[:content]
    store = "  <store>\n    @type papertrail\n    papertrail_host #{host}\n    papertrail_port #{port}\n"
    raise "#{test_case}: Papertrail store or endpoint is wrong" unless rendered.include?(store)

    buffer = rendered[%r{<buffer>[^<]*papertrail_buffer[^<]*</buffer>}]
    raise "#{test_case}: missing Papertrail buffer limit" unless buffer&.include?('total_limit_size 512m')
    raise "#{test_case}: wrong overflow policy" unless buffer.include?('overflow_action drop_oldest_chunk')

    rosetta = catalog.resource('Exec', 'install_rosetta_2')
    raise 'Intel catalog must not install Rosetta' if architecture == 'x86_64' && rosetta
    if architecture == 'arm64'
      raise 'M4 must install Rosetta before td-agent' unless rosetta && Array(rosetta[:before]).include?('Class[Packages::Td_agent]')
    end
    puts "Passed: #{test_case.upcase} Mac mini Papertrail catalog"
  end

  host = 'logs.papertrail.test'
  [{ 'host' => host }, { 'port' => 12345 }, { 'host' => '', 'port' => 12345 },
   { 'host' => ' ', 'port' => 12345 }, { 'host' => host, 'port' => '' },
   { 'host' => host, 'port' => 'bad' }, { 'host' => host, 'port' => 0 },
   { 'host' => host, 'port' => '65536' }].each_with_index do |destination, index|
    catalog = compile.call("invalid#{index}", 'x86_64', destination)
    raise "unexpected Fluentd configuration for #{destination}" if catalog.resource('Class', 'fluentd')
  end
  puts 'Passed: missing and invalid Papertrail destinations skipped'

  signing = compile.call('signing', 'arm64')
  fluentd = signing.resource('Class', 'fluentd')
  raise 'signing lost its syslog fallback' unless fluentd[:syslog_host] == 'syslog1.private.mdc1.mozilla.com' && fluentd[:syslog_port] == 514
  raise 'signing inherited staging settings' if fluentd[:limit_papertrail_buffer] || signing.resource('Exec', 'install_rosetta_2')
  puts 'Passed: signing defaults preserved'
end
