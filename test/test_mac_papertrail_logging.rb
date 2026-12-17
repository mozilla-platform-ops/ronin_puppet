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
  {
    'r8' => { 'papertrail' => { 'host' => 'r8.papertrail.test', 'port' => 12345 } },
    'm4' => { 'papertrail' => { 'host' => 'm4.papertrail.test', 'port' => '23456' } },
    'vm' => { 'papertrail' => { 'host' => 'vm.papertrail.test', 'port' => 34567 } },
    'missing' => { 'papertrail' => { 'host' => 'incomplete.papertrail.test' } }
  }.each do |name, data|
    File.write(File.join(data_dir, "#{name}.yaml"), YAML.dump(data))
  end

  Puppet.initialize_settings([
    '--confdir', tmp, '--vardir', tmp, '--logdir', tmp,
    '--hiera_config', File.join(tmp, 'hiera.yaml')
  ])
  manifest = File.join(tmp, 'site.pp')
  File.write(manifest, <<~'PUPPET')
    class { 'roles_profiles::profiles::logging':
      worker_type   => $facts['puppet_role'],
      mac_mini_only => $facts['test_case'] != 'signing',
    }
  PUPPET

  compile = lambda do |test_case, model_name, model_identifier, architecture|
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
      'system_profiler' => { 'model_name' => model_name, 'model_identifier' => model_identifier },
      'test_case' => test_case
    })
    Puppet::Parser::Compiler.compile(
      Puppet::Node.new('test.example.com', environment: environment, facts: facts)
    )
  end

  { 'r8' => ['Mac mini', 'Macmini8,1', 'x86_64', 'r8.papertrail.test', 12345],
    'm4' => ['Mac mini', 'Mac16,10', 'arm64', 'm4.papertrail.test', 23456] }.each do |test_case, values|
    model_name, model_identifier, architecture, host, port = values
    catalog = compile.call(test_case, model_name, model_identifier, architecture)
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
    raise 'M4 catalog must include Rosetta setup' if architecture == 'arm64' && !rosetta
    puts "Passed: #{test_case.upcase} Mac mini Papertrail catalog"
  end

  vm_catalog = compile.call('vm', 'VirtualMac', 'VirtualMac2,1', 'arm64')
  raise 'VirtualMac must not configure Papertrail' if vm_catalog.resource('File', '/etc/td-agent/td-agent.conf')
  raise 'VirtualMac must not include fluentd' if vm_catalog.resource('Class', 'fluentd')
  puts 'Passed: VirtualMac excluded'

  missing_catalog = compile.call('missing', 'Mac mini', 'Macmini8,1', 'x86_64')
  raise 'incomplete Papertrail secrets must not configure fluentd' if missing_catalog.resource('Class', 'fluentd')
  raise 'incomplete Papertrail secrets must not render a config' if missing_catalog.resource('File', '/etc/td-agent/td-agent.conf')
  puts 'Passed: incomplete Papertrail secrets skipped'

  signing = compile.call('signing', 'Mac mini', 'Mac16,10', 'arm64')
  fluentd = signing.resource('Class', 'fluentd')
  raise 'signing lost its syslog fallback' unless fluentd[:syslog_host] == 'syslog1.private.mdc1.mozilla.com' && fluentd[:syslog_port] == 514
  raise 'signing inherited staging settings' if fluentd[:limit_papertrail_buffer] || signing.resource('Exec', 'install_rosetta_2')
  puts 'Passed: signing defaults preserved'
end
