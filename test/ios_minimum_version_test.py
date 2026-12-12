"""Real compiler regression: validate archive members, not only outer dylibs."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

class DeploymentTest(unittest.TestCase):
    def test_old_device_target_and_new_sdk_default(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            source = folder / 'atomic.c'
            source.write_text('unsigned long load(_Atomic unsigned long *p) { return __c11_atomic_load(p, 2); }\n')
            for minimum, passes in [('13.0', True), ('26.5', False)]:
                obj = folder / f'atomic-{minimum}.o'
                archive = folder / f'atomic-{minimum}.a'
                subprocess.run(['xcrun', '--sdk', 'iphoneos', 'clang', '-arch', 'arm64', '-O3', f'-miphoneos-version-min={minimum}', '-c', str(source), '-o', str(obj)], check=True)
                subprocess.run(['xcrun', 'ar', 'rcs', str(archive), str(obj)], check=True)
                result = subprocess.run(['python3', str(ROOT / 'scripts/check-ios-minimum-version.py'), '13.0', str(archive)], capture_output=True)
                self.assertEqual(result.returncode == 0, passes)
                if passes:
                    assembly = subprocess.check_output(['xcrun', 'llvm-objdump', '-d', str(obj)], text=True)
                    self.assertIn('ldar\t', assembly)
                    self.assertNotIn('ldapr\t', assembly)

if __name__ == '__main__':
    unittest.main()
