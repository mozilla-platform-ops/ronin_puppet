"""Worker-type overrides for legacy runners and direct generic-worker launches."""

import importlib.util
import json
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import yaml

SCRIPT = Path(__file__).resolve().parents[1] / 'modules/puppet/files/change_workertype.py'
spec = importlib.util.spec_from_file_location('change_workertype', SCRIPT)
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)


class ChangeWorkerTypeTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.runner = self.root / 'start-worker.yml'
        self.worker = self.root / 'generic-worker.config'
        self.engine = self.root / 'taskcluster-worker-engine'
        self.static_worker = self.root / 'static-generic-worker.config'
        paths = mock.patch.multiple(
            helper,
            RUNNER_CONFIG=self.runner,
            WORKER_CONFIG=self.worker,
            WORKER_ENGINE=self.engine,
            STATIC_WORKER_CONFIG=self.static_worker,
        )
        paths.start()
        self.addCleanup(paths.stop)

    def test_default_prefers_runner_over_generated_legacy_json(self):
        self.worker.write_text('{}')
        self.assertEqual(helper.default_config(), self.worker)
        self.runner.write_text('provider: {}')
        self.assertEqual(helper.default_config(), self.runner)

    def test_static_override_uses_root_config_when_legacy_files_exist(self):
        self.engine.write_text('multiuser-static\n')
        self.runner.write_text('provider: {}')
        self.worker.write_text('{}')
        self.static_worker.write_text('{"workerType": "old"}')

        with mock.patch.object(sys, 'argv', [str(SCRIPT), '-t', 'canary']):
            helper.main()

        self.assertEqual(json.loads(self.static_worker.read_text()), {'workerType': 'canary'})
        self.assertEqual(self.runner.read_text(), 'provider: {}')
        self.assertEqual(self.worker.read_text(), '{}')

    def test_missing_static_config_does_not_fall_back_to_legacy_worker(self):
        self.engine.write_text('multiuser-static\n')
        self.worker.write_text('{}')
        with self.assertRaises(FileNotFoundError):
            helper.change_workertype(helper.default_config(), 'canary')
        self.assertEqual(self.worker.read_text(), '{}')

    def test_simple_engine_ignores_retained_static_config(self):
        self.engine.write_text('simple\n')
        self.static_worker.write_text('{}')
        self.worker.write_text('{}')
        self.assertEqual(helper.default_config(), self.worker)

    def test_json_override_preserves_credentials_identity_permissions_and_format(self):
        original = {'workerType': 'old-type', 'provisionerId': 'releng-hardware', 'workerGroup': 'mdc1',
                    'workerId': 'ms-017', 'clientId': 'test-client', 'accessToken': 'test-token'}
        self.worker.write_text(json.dumps(original))
        self.worker.chmod(0o600)
        before = self.worker.stat()
        result = subprocess.run([sys.executable, str(SCRIPT), '-f', str(self.worker), '-t', 'canary'],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.worker.read_text()), {**original, 'workerType': 'canary'})
        after = self.worker.stat()
        self.assertEqual((after.st_uid, after.st_gid, stat.S_IMODE(after.st_mode)),
                         (before.st_uid, before.st_gid, 0o600))
        self.assertNotIn('test-token', result.stdout + result.stderr)

    def test_yaml_override_updates_both_worker_and_provider(self):
        self.runner.write_text(yaml.safe_dump({'provider': {'workerPoolID': 'releng-hardware/old'},
                                              'workerConfig': {'provisionerId': 'releng-hardware', 'workerType': 'old'}}))
        helper.change_workertype(self.runner, 'canary')
        data = yaml.safe_load(self.runner.read_text())
        self.assertEqual(data['provider']['workerPoolID'], 'releng-hardware/canary')
        self.assertEqual(data['workerConfig']['workerType'], 'canary')

    def test_parse_failure_does_not_truncate_config(self):
        original = '{invalid json'
        self.worker.write_text(original)
        with self.assertRaises(json.JSONDecodeError):
            helper.change_workertype(self.worker, 'canary')
        self.assertEqual(self.worker.read_text(), original)

    def test_already_configured_override_leaves_both_formats_untouched(self):
        for config, original in (
            (self.worker, '{ "workerType": "canary" }\n'),
            (self.runner, 'provider:\n  workerPoolID: releng-hardware/canary\n'
                          'workerConfig:\n  provisionerId: releng-hardware\n  workerType: canary\n'),
        ):
            with self.subTest(config=config):
                config.write_text(original)
                before = config.stat().st_mtime_ns
                helper.change_workertype(config, 'canary')
                self.assertEqual(config.read_text(), original)
                self.assertEqual(config.stat().st_mtime_ns, before)

    def test_launcher_passes_override_to_puppet_before_publishing_completion(self):
        template = (SCRIPT.parents[1] / 'templates/puppet-ubuntu-run-puppet.sh.erb').read_text()
        run_puppet = template[template.index('function run_puppet {'):template.index('# Main script starts here')]
        tail = template[template.index('# Normal boot/worker execution retries'):]
        puppet = self.root / 'puppet'
        puppet.write_text('#!/bin/sh\nprintf "%s" "$FACTER_ronin_worker_type_override" > "$OBSERVED_FACT"\n'
                          'exit "$PUPPET_STATUS"\n')
        puppet.chmod(0o755)
        marker = self.root / 'marker'
        marker.write_text('#!/bin/sh\n[ "$1" = publish ] && touch "$PUBLISHED"\n')
        marker.chmod(0o755)
        fallback = self.root / 'fallback'
        fallback.write_text('#!/bin/sh\n[ "$1" = -t ] || exit 2\n'
                            'printf "%s" "$2" > "$FALLBACK_FACT"\nexit "$FALLBACK_STATUS"\n')
        fallback.chmod(0o755)
        tail = tail.replace('/usr/local/bin/change_workertype.py', str(fallback))
        tail = tail.replace('/usr/local/bin/puppet-run-marker', str(marker))
        observed = self.root / 'fact'
        fallback_fact = self.root / 'fallback-fact'
        published = self.root / 'published'
        prelude = """
PUPPET_BIN=$1
export OBSERVED_FACT=$2 PUBLISHED=$3 PUPPET_STATUS=$4
export FALLBACK_FACT=$5 FALLBACK_STATUS=$6
export FACTER_ronin_worker_type_override=stale
FLEETROLL_SINGLE_RUN=1
WRITE_SENTINEL=1
update_puppet() { :; }
recover_interrupted_dpkg() { :; }
email_report() { :; }
fail() { exit 1; }
lifecycle_log() { :; }
"""
        for setting, expected_fact, puppet_status, fallback_status, expected_exit in (
            ('WORKER_TYPE_OVERRIDE=canary', 'canary', 2, 0, 0),
            ('WORKER_TYPE_OVERRIDE=canary', 'canary', 2, 1, 1),
            ('WORKER_TYPE_OVERRIDE=', '', 0, 0, 0),
            ('unset WORKER_TYPE_OVERRIDE', '', 0, 0, 0),
            ('WORKER_TYPE_OVERRIDE=bad/pool', 'bad/pool', 1, 0, 1),
        ):
            with self.subTest(setting=setting, fallback_status=fallback_status):
                published.unlink(missing_ok=True)
                fallback_fact.unlink(missing_ok=True)
                result = subprocess.run(
                    ['bash', '-c', prelude + setting + '\n' + run_puppet + tail,
                     'run-puppet', str(puppet), str(observed), str(published), str(puppet_status),
                     str(fallback_fact), str(fallback_status)],
                    capture_output=True, text=True, timeout=5,
                )
                self.assertEqual(result.returncode, expected_exit, result.stdout + result.stderr)
                self.assertEqual(observed.read_text(), expected_fact)
                if expected_fact and puppet_status in (0, 2):
                    self.assertEqual(fallback_fact.read_text(), expected_fact)
                else:
                    self.assertFalse(fallback_fact.exists())
                self.assertEqual(published.exists(), expected_exit == 0)


if __name__ == '__main__':
    unittest.main()
