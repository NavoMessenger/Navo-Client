"""Exercise the local TDLib receipt with a disposable Android build tree."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class ReceiptTest(unittest.TestCase):
    def test_reuse_and_invalidation(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            scripts = root / 'scripts'
            scripts.mkdir()
            for name in ('tdlib-cache.py', 'build-tdjson-android.sh', 'prepare-tdlib.sh',
                         'build-openssl-android.sh', 'write-tdlib-provenance.sh',
                         'check-tdjson-session-symbols.sh'):
                shutil.copy(Path(__file__).with_name(name), scripts)
            for name in ('third_party/tdlib-patches/example.patch', 'ndk/source.properties',
                         'lib/libssl.a', 'lib/libcrypto.a', 'include/openssl/ssl.h', 'libtdjson.so'):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'original')
            env = dict(os.environ, CI='false', ANDROID_NDK_HOME=str(root / 'ndk'),
                       NAVO_REBUILD_TDLIB='0', TD_ENABLE_LTO='ON')

            def run(mode='check', revision='1' * 40, **overrides):
                return subprocess.run(
                    [sys.executable, scripts / 'tdlib-cache.py', mode, 'android-arm64-v8a',
                     root, root, revision, root / 'libtdjson.so'],
                    env={**env, **overrides}, check=False).returncode

            self.assertEqual(run(), 1)
            self.assertEqual(run('save'), 0)
            self.assertEqual(run(), 0)
            self.assertEqual(run(revision='main'), 1)
            self.assertEqual(run(revision='2' * 40), 1)
            self.assertEqual(run(NAVO_REBUILD_TDLIB='1'), 1)
            self.assertEqual(run(TD_ENABLE_LTO='OFF'), 1)
            self.assertEqual(run(CI='true'), 1)
            for name in ('third_party/tdlib-patches/example.patch', 'ndk/source.properties',
                         'lib/libcrypto.a', 'libtdjson.so'):
                path = root / name
                path.write_bytes(b'modified')
                self.assertEqual(run(), 1, name)
                path.write_bytes(b'original')
                self.assertEqual(run(), 0, name)


if __name__ == '__main__':
    unittest.main()
