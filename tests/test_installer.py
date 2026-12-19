"""Local tests only. No Apple Events, network traffic, or power-setting calls."""
import importlib.util
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('installer', ROOT / 'scripts/install.py')
install = importlib.util.module_from_spec(spec)
spec.loader.exec_module(install)


class InstallTests(unittest.TestCase):
    def test_profile_validation(self):
        self.assertTrue(install.valid_pair([b'a', b'A']))
        self.assertTrue(install.valid_pair([bytes(32), b'\xff\0b']))
        for p in [[], {}, None, [b'a'], ['a', 'b'], [b'a', b'a'], [b'', b'b'],
                  [b'a', bytes(33)], [b'a', b'b', b'c']]:
            with self.subTest(pair=p):
                self.assertFalse(install.valid_pair(p))

    def test_private_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = Path(tmp) / 'input'
            pair = [b'case ', b'\x00\xffb']
            f.write_bytes(plistlib.dumps(pair, fmt=plistlib.FMT_BINARY))
            self.assertEqual(pair, install.get_pair(f))
            for data in (b'', b'invalid', bytes(5000), plistlib.dumps(['1', '2'])):
                f.write_bytes(data)
                with self.assertRaises(RuntimeError):
                    install.get_pair(f)

    def test_pinned_staging(self):
        with tempfile.TemporaryDirectory(prefix="test ' quote ") as tmp:
            stage = Path(tmp)
            for name in install.ARTIFACTS:
                (stage / name).write_bytes(b'fixture value')
            source = install.system_script(stage)
            self.assertNotIn('fixture value', source)
            self.assertNotIn('@PAYLOAD@', source)
            self.assertEqual(source.count('    copy_checked '), len(install.ARTIFACTS))
            self.assertIn('/usr/bin/openssl dgst -sha256', source)
            self.assertIn('verify_absent', source)
            self.assertLess(source.index('    copy_checked '), source.index('/bin/launchctl bootstrap'))
            self.assertLess(source.index('bootstrap system "$L.guard.plist"'),
                            source.index('bootstrap system "$L.control.plist"'))
            self.assertIn('trap cleanup', source)
            (stage / 'pair').write_bytes(b'another value')
            self.assertNotEqual(source, install.system_script(stage))

    def test_entitlements(self):
        ent = plistlib.loads((ROOT / 'src/location.entitlements').read_bytes())
        self.assertEqual(ent, {'com.apple.security.personal-information.location': True})
        info = plistlib.loads((ROOT / 'src/Info.plist').read_bytes())
        self.assertEqual(info['CFBundleIdentifier'], install.LABEL)

    def test_restore_before_removal(self):
        uninstall = (ROOT / 'scripts/uninstall').read_text()
        self.assertIn('/usr/bin/pmset disablesleep 0', uninstall)
        self.assertNotIn('disablesleep 1', uninstall)
        self.assertLess(uninstall.index('/bin/rm -f "$D/enabled"'), uninstall.index('bootout'))
        self.assertLess(uninstall.rindex('\nrestore_sleep\n'), uninstall.index('/bin/rm -f "$L.'))
        for name in ('install.command', 'status.command', 'scripts/Rollback.command'):
            subprocess.run(['/bin/zsh', '-n', ROOT / name], check=True)


if __name__ == '__main__':
    unittest.main()
