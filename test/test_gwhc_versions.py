"""Installed Taskcluster version reporting, including legacy workers."""

from pathlib import Path
import runpy
import subprocess
import types
import unittest
import io
import json
from contextlib import redirect_stdout
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / 'modules/linux_generic_worker/files/generic-worker-health-check'
health = runpy.run_path(str(SCRIPT))
check = health['check_tc_versions']


class VersionsTests(unittest.TestCase):
    def test_human_compacts_matching_versions_but_json_keeps_details(self):
        versions = {'generic-worker': '115.0.1', 'taskcluster-proxy': '115.0.1',
                    'livelog': '115.0.1', 'start-worker': None}
        result = {'name': 'tc_versions', 'status': health['PASS'],
                  'detail': 'generic-worker=115.0.1, taskcluster-proxy=115.0.1, livelog=115.0.1',
                  'data': {'versions': versions}}
        self.assertEqual(health['_format_detail'](result), '115.0.1')
        self.assertEqual(health['_format_detail'](result, verbose=True),
                         '115.0.1 · generic-worker, taskcluster-proxy, livelog')
        output = io.StringIO()
        with redirect_stdout(output):
            health['print_json']([result], [])
        self.assertEqual(json.loads(output.getvalue())['checks'][0]['data']['versions'], versions)
        self.assertEqual(result['detail'], 'generic-worker=115.0.1, taskcluster-proxy=115.0.1, livelog=115.0.1')
        versions['livelog'] = '114.0.0'
        self.assertEqual(health['_format_detail'](result), result['detail'])
        versions['livelog'] = None
        result['status'] = health['WARN']
        self.assertEqual(health['_format_detail'](result), result['detail'])

    def test_direct_worker_versions_and_optional_runner(self):
        with mock.patch('os.path.exists', side_effect=lambda p: not p.endswith('/start-worker')), \
             mock.patch('subprocess.run', return_value=types.SimpleNamespace(returncode=0, stdout='115.0.1\n', stderr='')) as run:
            status, detail, data = check()
        self.assertEqual(status, health['PASS'])
        self.assertEqual(run.call_count, 3)
        self.assertIn('generic-worker=115.0.1', detail)
        self.assertNotIn('start-worker=', detail)
        self.assertIsNone(data['versions']['start-worker'])
        self.assertEqual(data['versions']['taskcluster-proxy'], '115.0.1')

    def test_session_worker_version_comes_from_running_executable(self):
        def version(cmd, **kwargs):
            value = '119.0.0' if cmd[0] == '/proc/1234/exe' else '115.0.1'
            return types.SimpleNamespace(returncode=0, stdout=f'{value}\n', stderr='')
        with mock.patch.dict(check.__globals__, {'_session_worker_pids': lambda: [1234]}), \
             mock.patch('os.path.exists', side_effect=lambda p: not p.endswith('/start-worker')), \
             mock.patch('subprocess.run', side_effect=version) as run:
            status, _, data = check()
        self.assertEqual(status, health['PASS'])
        self.assertEqual(data['versions']['generic-worker'], '119.0.0')
        self.assertEqual(data['versions']['taskcluster-proxy'], '115.0.1')
        self.assertIn(['/proc/1234/exe', '--short-version'], [call.args[0] for call in run.call_args_list])

    def test_legacy_version_fallback_and_mixed_versions(self):
        def version(cmd, **kwargs):
            if cmd[-1] == '--short-version':
                return types.SimpleNamespace(returncode=1, stdout='', stderr='unsupported option')
            name = Path(cmd[0]).name
            value = '44.23.2' if name == 'start-worker' else '88.0.2'
            return types.SimpleNamespace(returncode=0, stdout=f'{name} {value} (revision abc)', stderr='')
        with mock.patch('os.path.exists', return_value=True), mock.patch('subprocess.run', side_effect=version):
            status, detail, data = check()
        self.assertEqual(status, health['PASS'])
        self.assertIn('start-worker=44.23.2', detail)
        self.assertEqual(data['versions']['generic-worker'], '88.0.2')

    def test_missing_unreadable_and_unresponsive_binaries_warn(self):
        for error in (PermissionError(), subprocess.TimeoutExpired('version', 3)):
            with self.subTest(error=error), mock.patch('os.path.exists', return_value=True), \
                 mock.patch('subprocess.run', side_effect=error):
                status, detail, data = check()
            self.assertEqual(status, health['WARN'])
            self.assertIn('generic-worker=unknown', detail)
        with mock.patch('os.path.exists', return_value=False), mock.patch('subprocess.run') as run:
            status, detail, data = check()
        self.assertEqual(status, health['WARN'])
        self.assertIn('livelog=not installed', detail)
        run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
