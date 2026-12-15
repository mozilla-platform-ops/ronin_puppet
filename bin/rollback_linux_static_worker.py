#!/usr/bin/env python3
"""Retire one Ubuntu 24.04 X11 multiuser-static canary and reboot to master."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile


UNIT = 'generic-worker.service'
ROLE = 'gecko_t_linux_2404_talos'
POWER_PROFILE_RULE = 'etc/polkit-1/rules.d/49-ronin-x11-worker-power-profile.rules'


def command(*args, allowed=(0,)):
    result = subprocess.run(args, capture_output=True, text=True, timeout=120, check=False)
    if result.returncode not in allowed:
        raise RuntimeError(f'{args[0]} {args[1]} failed (exit {result.returncode})')
    return result


def read_managed_file(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
        raise RuntimeError(f'Expected a root-owned regular file at {path}')
    return path.read_bytes()


def verify_override(path, expected_sha):
    if hashlib.sha256(read_managed_file(path)).hexdigest() != expected_sha:
        raise RuntimeError('Override checksum differs from the approved canary settings')


def unit_state():
    fields = ('ActiveState', 'MainPID', 'UnitFileState')
    output = command('systemctl', 'show', '--property=' + ','.join(fields), UNIT).stdout
    state = dict(line.split('=', 1) for line in output.splitlines() if '=' in line)
    if any(not state.get(field) for field in fields):
        raise RuntimeError('Could not determine static worker service state')
    return state


def verify_no_puppet():
    pattern = r'(^|/)(run-puppet\.sh|puppet)([[:space:]]|$)'
    if command('pgrep', '-f', pattern, allowed=(0, 1)).returncode == 0:
        raise RuntimeError('Puppet is already running')


def verify_worker_stopped(state):
    if state['ActiveState'] not in {'inactive', 'failed'} or state['MainPID'] != '0':
        raise RuntimeError('Static worker service is not stopped')
    # Linux process names are limited to 15 bytes, including a truncated variant.
    if command('pgrep', '-x', 'generic-worker(-.*)?|start-worker', allowed=(0, 1)).returncode == 0:
        raise RuntimeError('A Generic Worker or worker runner process is still running')


def verify_safe_to_stop(state):
    verify_no_puppet()
    if state['ActiveState'] == 'active':
        health = json.loads(command('/usr/local/bin/gwhc', '--json').stdout)
        if not isinstance(health, dict) or health.get('state') != 'IDLE' or health.get('ok') is not True:
            raise RuntimeError('The running static worker is not confirmed idle and healthy')
    else:
        verify_worker_stopped(state)


def rollback(host, expected_sha, apply, root=Path('/')):
    if command('hostname', '-f').stdout.strip() != host:
        raise RuntimeError(f'This host does not match {host}')
    if read_managed_file(root / 'etc/puppet_role').decode().strip() != ROLE:
        raise RuntimeError(f'Expected Puppet role {ROLE}')

    override = root / 'etc/puppet/ronin_settings'
    engine = root / 'etc/taskcluster-worker-engine'
    unit = root / 'etc/systemd/system' / UNIT
    power_profile_rule = root / POWER_PROFILE_RULE
    verify_override(override, expected_sha)
    if b'ExecStart=/usr/local/bin/run-generic-worker-root.sh' not in read_managed_file(unit).splitlines():
        raise RuntimeError('The service is not the Ronin multiuser-static unit')
    state = unit_state()
    try:
        if read_managed_file(engine).strip() != b'multiuser-static':
            raise RuntimeError('Worker engine marker does not identify multiuser-static')
        files = (override, engine, unit)
    except FileNotFoundError:
        # An interrupted cleanup may already have removed the engine marker.
        verify_worker_stopped(state)
        if state['UnitFileState'] != 'disabled':
            raise RuntimeError('Missing engine marker and static service is still enabled')
        files = (override, unit)
    try:
        read_managed_file(power_profile_rule)
    except FileNotFoundError:
        pass
    else:
        files += (power_profile_rule,)
    verify_safe_to_stop(state)

    print(f'{host}: stop and disable {UNIT}, back up and clear the canary settings, and reboot', flush=True)
    if not apply:
        print('Dry run. Use --apply to perform the approved rollback.')
        return

    backup = Path(tempfile.mkdtemp(prefix='ronin-static-worker-rollback-', dir=root / 'var/backups'))
    for path in files:
        shutil.copy2(path, backup / path.name)
    verify_override(backup / override.name, expected_sha)
    print(f'Backup directory: {backup}', flush=True)

    verify_safe_to_stop(unit_state())
    command('systemctl', 'disable', '--now', UNIT)
    state = unit_state()
    verify_worker_stopped(state)
    if state['UnitFileState'] != 'disabled':
        raise RuntimeError('Static worker service is not disabled')
    verify_no_puppet()
    verify_override(override, expected_sha)
    if power_profile_rule in files:
        power_profile_rule.unlink()
    if engine in files:
        engine.unlink()
    override.unlink()
    print('Canary settings removed. Requesting reboot now.', flush=True)
    command('systemctl', '--no-block', 'reboot')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', required=True, help='Approved canary FQDN')
    parser.add_argument('--override-sha256', required=True, help='SHA-256 of the approved canary settings')
    parser.add_argument('--apply', action='store_true', help='Perform the rollback and request a reboot')
    args = parser.parse_args()
    if sys.platform != 'linux' or os.geteuid() != 0:
        parser.error('run as root on the Linux canary')
    if not re.fullmatch(r'[0-9a-f]{64}', args.override_sha256):
        parser.error('--override-sha256 must be a full lowercase SHA-256')
    try:
        rollback(args.host, args.override_sha256, args.apply)
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
        print(f'Rollback stopped: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
