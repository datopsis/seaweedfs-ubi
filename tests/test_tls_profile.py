"""Profile preflight must reject unsafe rendered configuration before launch."""
from pathlib import Path
import re
import shutil
import sys
import tempfile
from types import SimpleNamespace
import unittest
from contextlib import nullcontext
from unittest.mock import Mock

REPO = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(REPO / 'scripts/lib'), str(REPO / 'tests/tls')]
from tls_profile import arguments, render, security, validate
from pki import ca, leaf, ssl
from qualify import plaintext_refused, hostname_mutation_refused, registered_capacity, strict_discovery_outcome, Qualification


class ProfileTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.root = Path(cls.temp.name)
        ca(cls.root, 'ca')
        leaf(cls.root, 'server', 'filer', 'filer', 'serverAuth')
        leaf(cls.root, 'client', 'filer-client', 'filer-client', 'clientAuth')
        cls.base = cls.root / 'base'
        cls.base.mkdir()
        for stem in ('http', 'grpc'):
            for ext in ('crt', 'key'):
                shutil.copyfile(cls.root / f'server.{ext}', cls.base / f'{stem}.{ext}')
        for name in ('ca.crt', 'client.crt', 'client.key'):
            shutil.copyfile(cls.root / name, cls.base / name)
        (cls.base / 'security.toml').write_text(render(security('filer')))

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.cfg = self.root / 'case'
        if self.cfg.exists():
            shutil.rmtree(self.cfg)
        shutil.copytree(self.base, self.cfg)

    def check(self, argv=None, env=None):
        validate(self.cfg, 'filer', arguments('filer') if argv is None else argv,
                 {} if env is None else env)

    def test_plaintext_requires_exact_protocol_error_or_empty_close(self):
        error = b'HTTP/1.0 400 Bad Request\r\n\r\nClient sent an HTTP request to an HTTPS server.\n'
        self.assertTrue(plaintext_refused(SimpleNamespace(returncode=0, stdout=error)))
        self.assertTrue(plaintext_refused(SimpleNamespace(returncode=56, stdout=b'')))
        for status, body in ((0, error + b'secret'), (56, b'application bytes'),
                             (0, b'HTTP/1.1 301 Moved\r\n\r\n'), (28, b''),
                             (0, b'HTTP/1.1 403 Forbidden\r\n\r\n')):
            self.assertFalse(plaintext_refused(SimpleNamespace(returncode=status, stdout=body)))

    def test_native_hostname_refusal_requires_failed_control_and_exact_diagnostic(self):
        mismatch = 'x509: certificate is valid for wrong.invalid, not volume'
        self.assertTrue(hostname_mutation_refused(False, mismatch))
        self.assertFalse(hostname_mutation_refused(True, mismatch))
        for logs in ('', 'deadline exceeded', 'tls: bad certificate',
                     'x509: certificate signed by unknown authority'):
            self.assertFalse(hostname_mutation_refused(False, logs))

    def test_registered_storage_requires_native_node_and_growth_capacity(self):
        def topology(free, url='volume:8080'):
            return {'Topology': {'Free': free, 'DataCenters': [
                {'Racks': [{'DataNodes': [{'Url': url, 'Max': 10}]}]}]}}
        self.assertTrue(registered_capacity(topology(7)))
        internal_only = topology(2)
        internal_only['Topology']['Layouts'] = [
            {'collection': '', 'writables': list(range(143, 150))},
            {'collection': '_meta', 'writables': [141]},
        ]
        self.assertFalse(registered_capacity(internal_only))
        for document in ({}, {'Topology': {'Free': 10}}, topology(6),
                         topology('7'), topology(True), topology(10, 'foreign:8080')):
            self.assertFalse(registered_capacity(document))

    def test_strict_discovery_canary_requires_exact_rejection_and_no_success(self):
        rejection = 'AuthenticateServer: untrusted server identity [master master]'
        self.assertEqual(strict_discovery_outcome(rejection), 'REJECTED-CANARY')
        for log in ('', 'deadline exceeded', 'untrusted server identity [volume volume]'):
            self.assertEqual(strict_discovery_outcome(log), 'UNVERIFIED')
        success = 'LockRing: s3@s3:18333 received ring update v123: [filer:8888]'
        self.assertEqual(strict_discovery_outcome(rejection + success), 'UNEXPECTED-DISCOVERY')

    def test_failed_write_preserves_bucket_for_cleanup_after_tls_restoration(self):
        suite = object.__new__(Qualification)
        suite.serial = 0
        suite.pending_buckets = set()
        suite.storage_ready = Mock()
        client = Mock()
        client.create_bucket.return_value.status = 200
        client.put_object.return_value.status = 500
        suite.object_client = lambda: nullcontext(client)
        with self.assertRaisesRegex(AssertionError, 'write object: HTTP 500'):
            suite.roundtrip()
        self.assertEqual(suite.pending_buckets, {'tls-1'})
        client.delete_object.return_value.status = 204
        client.delete_bucket.return_value.status = 204
        suite.cleanup_pending_buckets()
        self.assertEqual(suite.pending_buckets, set())
        client.put_object.assert_called_once()
        client.delete_bucket.assert_called_once_with('tls-1')

    def test_failed_cleanup_cannot_release_capacity_as_if_successful(self):
        suite = object.__new__(Qualification)
        suite.pending_buckets = {'tls-1'}
        client = Mock()
        client.delete_object.return_value.status = 500
        suite.object_client = lambda: nullcontext(client)
        with self.assertRaises(AssertionError):
            suite.cleanup_pending_buckets()
        self.assertEqual(suite.pending_buckets, {'tls-1'})
        client.delete_bucket.assert_not_called()

    def test_valid(self):
        self.check()

    def test_missing_and_malformed_material(self):
        for name in ('ca.crt', 'http.crt', 'http.key', 'grpc.crt', 'grpc.key',
                     'client.crt', 'client.key', 'security.toml'):
            for operation in ('remove', 'corrupt'):
                with self.subTest(name=name, operation=operation):
                    self.setUp()
                    path = self.cfg / name
                    path.unlink() if operation == 'remove' else path.write_text('malformed')
                    with self.assertRaises((ValueError, OSError)):
                        self.check()

    def test_missing_sections_and_verification_downgrades(self):
        cases = []
        for section in ('grpc', 'https', 'tls'):
            config = security('filer')
            del config[section]
            cases.append(config)
        for section, key, value in (
            ('client', 'enabled', False), ('client', 'insecure_skip_verify', True),
            ('filer', 'disable_tls_verify_client_cert', True),
        ):
            config = security('filer')
            config['https'][section][key] = value
            cases.append(config)
        for field in ('allowed_commonNames', 'allowed_server_commonNames',
                      'master_allowed_server_commonNames', 'volume_allowed_server_commonNames',
                      's3_allowed_server_commonNames'):
            config = security('filer')
            config['grpc']['filer'][field] = '*'
            cases.append(config)
        for config in cases:
            with self.subTest(config=config):
                (self.cfg / 'security.toml').write_text(render(config))
                with self.assertRaises(ValueError):
                    self.check()

    def test_native_hostname_verification_cannot_be_removed_or_downgraded(self):
        for value in (None, False, 'true'):
            with self.subTest(value=value):
                config = security('filer')
                if value is None:
                    del config['grpc']['verify_server_host']
                else:
                    config['grpc']['verify_server_host'] = value
                (self.cfg / 'security.toml').write_text(render(config))
                with self.assertRaises(ValueError):
                    self.check()

    def test_flags_environment_and_config_search_overrides(self):
        for flag in ('--port.https=8443', '-metricsPort=9000', '-debug=true',
                     '-s3', '-ip=filer-alias', '-port=8081'):
            with self.subTest(flag=flag), self.assertRaises(ValueError):
                self.check(argv=arguments('filer') + [flag])
        for name in ('WEED_HTTPS_CLIENT_ENABLED', 'WEED_GRPC_CA',
                     'SEAWEEDFS_UBI_ALLOW_PLAINTEXT_BESIDE_TLS', 'HOME'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.check(env={name: 'unexpected'})

    def test_foreign_key_and_symlink_refused(self):
        (self.cfg / 'master.key').write_text('foreign')
        with self.assertRaises(ValueError):
            self.check()
        (self.cfg / 'master.key').unlink()
        (self.cfg / 'client.key').unlink()
        (self.cfg / 'client.key').symlink_to(self.root / 'client.key')
        with self.assertRaises(ValueError):
            self.check()

    def test_mismatched_key(self):
        shutil.copyfile(self.cfg / 'client.key', self.cfg / 'grpc.key')
        with self.assertRaises(ValueError):
            self.check()

    def test_cn_only_server_certificate_refused(self):
        # OpenSSL verify_hostname alone falls back to CN if SAN is absent.
        ssl('x509', '-req', '-days', '1', '-in', self.root / 'server.csr',
            '-CA', self.root / 'ca.crt', '-CAkey', self.root / 'ca.key',
            '-CAcreateserial', '-out', self.cfg / 'grpc.crt')
        with self.assertRaisesRegex(ValueError, 'explicit target DNS SAN'):
            self.check()

    def test_wrong_san_expired_and_wrong_role_refused(self):
        for name, cn, san, expired in (
            ('wrong-san', 'filer', 'wrong.invalid', False),
            ('expired', 'filer', 'filer', True),
            ('role-swap', 'master', 'master', False),
        ):
            with self.subTest(name=name):
                leaf(self.root, name, cn, san, 'serverAuth', expired=expired)
                for ext in ('crt', 'key'):
                    shutil.copyfile(self.root / f'{name}.{ext}', self.cfg / f'grpc.{ext}')
                with self.assertRaises(ValueError):
                    self.check()

    def test_no_verification_bypass_in_phase_a_execution(self):
        # Narrow scope: the Phase A executable harness. Historical tests are
        # independent evidence and never used to satisfy a Phase A assertion.
        code = (REPO / 'tests/tls/qualify.py').read_text()
        patterns = (
            r'--insecure|[\"\']-k[\"\']',
            r'check_hostname\s*=\s*false|cert_none|_create_unverified_context',
            r'verify\s*=\s*false|insecure_?skip_?verify\s*[:=]\s*true',
            r'danger_accept_invalid_(?:certs|hostnames)',
            r'aws_allow_(?:invalid_certificates|http)\s*=\s*true',
            r'(?:proxy|grpc)_ssl_verify\s+off',
            r'sslmode\s*=\s*(?:require|allow|prefer|disable|verify-ca)',
        )
        for pattern in patterns:
            self.assertIsNone(re.search(pattern, code, re.I), pattern)
        self.assertNotIn('\r', code)


if __name__ == '__main__':
    unittest.main()
