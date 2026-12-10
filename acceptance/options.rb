{
  ssh: {
    keys: [File.join(ENV.fetch('BEAKER_SSH_DIR'), 'key')],
    keys_only: true,
    forward_agent: false,
    host_key: ['ssh-ed25519'],
    verify_host_key: :always,
    user_known_hosts_file: File.join(ENV.fetch('BEAKER_SSH_DIR'), 'known_hosts')
  }
}
