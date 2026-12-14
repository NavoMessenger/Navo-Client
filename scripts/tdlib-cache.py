"""Local TDLib receipts. Only reuse a verified build with unchanged inputs and outputs."""
import hashlib
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def digest(paths):
    result = hashlib.sha256()
    for path in paths:
        entries = [path]
        if path.is_dir():
            entries.extend(sorted(path.rglob('*')))
        for entry in entries:
            result.update(os.fsencode(entry) + b'\0')
            if entry.is_symlink():
                result.update(os.fsencode(os.readlink(entry)))
            elif not entry.is_dir():
                with entry.open('rb') as stream:
                    block = hashlib.sha256()
                    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                        block.update(chunk)
                    result.update(block.digest())
    return result.hexdigest()


def fingerprint(target, build, openssl, revision):
    system = target.split('-', 1)[0]
    scripts = ROOT / 'scripts'
    inputs = [Path(__file__).resolve(), scripts / f'build-tdjson-{system}.sh',
              scripts / 'prepare-tdlib.sh', scripts / 'write-tdlib-provenance.sh',
              scripts / 'check-tdjson-session-symbols.sh', ROOT / 'third_party/tdlib-patches']
    tools = [['cmake', '--version'], ['gperf', '--version']]
    roots = [openssl]
    if system == 'android':
        inputs.append(Path(os.environ['ANDROID_NDK_HOME']) / 'source.properties')
        inputs.append(scripts / 'build-openssl-android.sh')
    else:
        tools.extend([['xcodebuild', '-version'], ['xcrun', 'clang', '--version']])
        if system == 'ios':
            inputs.append(scripts / 'build-openssl-ios.sh')
            roots.append(build / 'openssl/iOS')
            if os.getenv('NAVO_IOS_DEVICE_ONLY') != '1':
                roots.append(build / 'openssl/iOS-simulator')
    for root in roots:
        inputs.extend([root / 'lib/libssl.a', root / 'lib/libcrypto.a', root / 'include/openssl'])
    flags = ('TD_REPO TD_ENABLE_LTO MACOSX_DEPLOYMENT_TARGET IOS_DEPLOYMENT_TARGET '
             'NAVO_IOS_DEVICE_ONLY OPENSSL_VERSION ANDROID_API CC CXX CFLAGS CXXFLAGS '
             'LDFLAGS SDKROOT ARCHS DEVELOPER_DIR CMAKE_GENERATOR CMAKE_TOOLCHAIN_FILE '
             'HOST_C_COMPILER HOST_CXX_COMPILER HOST_OPENSSL_ROOT_DIR').split()
    settings = [target, revision, platform.machine(), platform.system(), digest(inputs)]
    settings.extend(os.getenv(key) for key in flags)
    settings.extend(subprocess.check_output(cmd) for cmd in tools)
    return hashlib.sha256(repr(settings).encode()).hexdigest()


def main(mode, target, build_dir, ssl_dir, revision, *outputs):
    if not re.fullmatch(r'[0-9a-f]{40}', revision) or os.getenv('CI') == 'true':
        return False
    build = Path(build_dir)
    receipt = build / 'receipts' / (target + '.sha256')
    if mode == 'check' and (os.getenv('NAVO_REBUILD_TDLIB') == '1' or not receipt.is_file()):
        return False
    value = fingerprint(target, build, Path(ssl_dir), revision) + ':' + digest(map(Path, outputs))
    if mode == 'check':
        return receipt.read_text() == value
    if mode != 'save':
        raise ValueError(mode)
    receipt.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile('w', dir=receipt.parent, delete=False) as tmp:
        tmp.write(value)
    os.replace(tmp.name, receipt)
    return True


if __name__ == '__main__':
    try:
        sys.exit(0 if main(*sys.argv[1:]) else 1)
    except (OSError, subprocess.CalledProcessError, UnicodeError) as error:
        print(f'TDLib cache unavailable: {error}', file=sys.stderr)
        sys.exit(1)
