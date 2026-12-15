"""Exercise the single-canary rollback with simulated worker and systemd state."""

import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock


SCRIPT = Path(__file__).resolve().parents[1] / 'bin/rollback_linux_static_worker.py'
SPEC = importlib.util.spec_from_file_location('rollback_linux_static_worker', SCRIPT)
rollback = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(rollback)


class StaticWorkerRollbackTests(unittest.TestCase):
    host = 't-linux64-ms-test.test.releng.mdc1.mozilla.com'

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.override = self.root / 'etc/puppet/ronin_settings'
        self.engine = self.root / 'etc/taskcluster-worker-engine'
        self.unit = self.root / 'etc/systemd/system/generic-worker.service'
        self.config = self.root / 'var/lib/generic-worker/generic-worker.config'
        self.backups = self.root / 'var/backups'
        self.backups.mkdir(parents=True)
        self.settings = b"PUPPET_BRANCH='candidate'\nWORKER_TYPE_OVERRIDE='canary'\n"
        self.digest = hashlib.sha256(self.settings).hexdigest()
        for path, data in (
            (self.override, self.settings),
            (self.engine, b'multiuser-static\n'),
            (self.unit, b'[Service]\nExecStart=/usr/local/bin/run-generic-worker-root.sh\n'),
            (self.config, b'private worker state'),
            (self.root / 'etc/puppet_role', f'{rollback.ROLE}\n'.encode()),
        ):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        self.state = {'ActiveState': 'active', 'MainPID': '42', 'UnitFileState': 'enabled'}
        self.worker_state = 'IDLE'
        self.puppet_running = False
        self.worker_running = True
        self.after_disable = self.stop_worker
        self.actions = []
        reader = mock.patch.object(rollback, 'read_managed_file', side_effect=lambda path: path.read_bytes())
        runner = mock.patch.object(rollback, 'command', side_effect=self.fake_command)
        reader.start()
        runner.start()
        self.addCleanup(reader.stop)
        self.addCleanup(runner.stop)

    def stop_worker(self):
        self.state.update(ActiveState='inactive', MainPID='0', UnitFileState='disabled')
        self.worker_running = False

    def fake_command(self, *args, **kwargs):
        if args == ('hostname', '-f'):
            return SimpleNamespace(stdout=self.host + '\n')
        if args[:2] == ('systemctl', 'show'):
            return SimpleNamespace(stdout='\n'.join(f'{key}={value}' for key, value in self.state.items()))
        if args == ('/usr/local/bin/gwhc', '--json'):
            return SimpleNamespace(stdout=json.dumps({'state': self.worker_state, 'ok': True}))
        if args[:2] == ('pgrep', '-f'):
            return SimpleNamespace(returncode=0 if self.puppet_running else 1)
        if args[:2] == ('pgrep', '-x'):
            return SimpleNamespace(returncode=0 if self.worker_running else 1)
        if args == ('systemctl', 'disable', '--now', rollback.UNIT):
            self.actions.append('disable')
            backup, = self.backups.iterdir()
            self.assertEqual((backup / self.override.name).read_bytes(), self.settings)
            self.assertTrue(self.override.exists())
            self.after_disable()
            return SimpleNamespace()
        if args == ('systemctl', '--no-block', 'reboot'):
            self.actions.append('reboot')
            self.assertFalse(self.engine.exists())
            self.assertFalse(self.override.exists())
            return SimpleNamespace()
        self.fail(f'Unexpected command {args}')

    def test_dry_run_leaves_host_unchanged(self):
        rollback.rollback(self.host, self.digest, False, self.root)
        self.assertEqual(self.actions, [])
        self.assertEqual(list(self.backups.iterdir()), [])
        self.assertEqual(self.override.read_bytes(), self.settings)

    def test_apply_backs_up_then_disables_and_reboots(self):
        rollback.rollback(self.host, self.digest, True, self.root)
        self.assertEqual(self.actions, ['disable', 'reboot'])
        backup, = self.backups.iterdir()
        self.assertEqual((backup / self.engine.name).read_text(), 'multiuser-static\n')
        self.assertEqual((backup / self.unit.name).read_bytes(), self.unit.read_bytes())
        self.assertEqual(self.config.read_bytes(), b'private worker state')

    def test_apply_removes_the_power_profile_rule(self):
        rule = self.root / rollback.POWER_PROFILE_RULE
        rule.parent.mkdir(parents=True)
        rule.write_text('test polkit rule\n')

        rollback.rollback(self.host, self.digest, True, self.root)

        self.assertEqual(self.actions, ['disable', 'reboot'])
        self.assertFalse(rule.exists())
        backup, = self.backups.iterdir()
        self.assertEqual((backup / rule.name).read_text(), 'test polkit rule\n')

    def test_refuses_wrong_host_or_checksum(self):
        for host, digest in ((self.host + '-other', self.digest), (self.host, '0' * 64)):
            with self.subTest(host=host, digest=digest), self.assertRaises(RuntimeError):
                rollback.rollback(host, digest, True, self.root)
        self.assertEqual(self.actions, [])

    def test_refuses_busy_worker_or_puppet(self):
        self.worker_state = 'WORKING'
        with self.assertRaisesRegex(RuntimeError, 'not confirmed idle'):
            rollback.rollback(self.host, self.digest, True, self.root)
        self.worker_state = 'IDLE'
        self.puppet_running = True
        with self.assertRaisesRegex(RuntimeError, 'Puppet is already running'):
            rollback.rollback(self.host, self.digest, True, self.root)
        self.assertEqual(self.actions, [])

    def test_keeps_settings_when_worker_remains_after_stop(self):
        def leave_worker_running():
            self.stop_worker()
            self.worker_running = True

        self.after_disable = leave_worker_running
        with self.assertRaisesRegex(RuntimeError, 'still running'):
            rollback.rollback(self.host, self.digest, True, self.root)
        self.assertEqual(self.actions, ['disable'])
        self.assertEqual(self.override.read_bytes(), self.settings)

    def test_keeps_replaced_settings_and_does_not_reboot(self):
        def replace_settings():
            self.stop_worker()
            self.override.write_bytes(b"PUPPET_BRANCH='other'\n")

        self.after_disable = replace_settings
        with self.assertRaisesRegex(RuntimeError, 'checksum differs'):
            rollback.rollback(self.host, self.digest, True, self.root)
        self.assertEqual(self.actions, ['disable'])
        self.assertEqual(self.override.read_bytes(), b"PUPPET_BRANCH='other'\n")

    def test_can_resume_after_engine_marker_was_already_removed(self):
        self.stop_worker()
        self.engine.unlink()
        rollback.rollback(self.host, self.digest, True, self.root)
        self.assertEqual(self.actions, ['disable', 'reboot'])
