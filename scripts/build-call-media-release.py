#!/usr/bin/env python3
"""Build a Release artifact and record only non-secret media capability flags."""
import datetime
import json
import pathlib
import platform
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
FLAGS = ['NAVO_GROUP_CALLS_MACOS', 'NAVO_GROUP_CALLS_IOS',
         'NAVO_GROUP_CALLS_ANDROID', 'NAVO_GROUP_CALLS_WINDOWS']


def capability_flags(args):
    values = {name: True for name in FLAGS}
    defines = {}
    for i, arg in enumerate(args):
        if arg.startswith('--dart-define-from-file='):
            defines.update(json.loads(pathlib.Path(arg.split('=', 1)[1]).read_text()))
        elif arg == '--dart-define-from-file':
            defines.update(json.loads(pathlib.Path(args[i + 1]).read_text()))
    for i, arg in enumerate(args):
        value = arg.split('=', 1)[1] if arg.startswith('--dart-define=') else args[i + 1] if arg == '--dart-define' else None
        if value and '=' in value:
            name, setting = value.split('=', 1)
            defines[name] = setting
    for name in FLAGS:
        if name in defines:
            setting = str(defines[name]).lower()
            if setting not in ('true', 'false'):
                raise ValueError(f'{name} must be true or false')
            values[name] = setting == 'true'
    return values


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ('macos', 'ios', 'android', 'windows'):
        raise SystemExit('Usage: python3 scripts/build-call-media-release.py PLATFORM [Flutter build options] [--describe]')
    target, args = sys.argv[1], sys.argv[2:]
    describe = '--describe' in args
    args = [arg for arg in args if arg != '--describe']
    if any(arg in ('--debug', '--profile') for arg in args):
        raise SystemExit('This wrapper records Release builds only')
    native = ROOT / ('android/app/libs/ntgcalls-navo-build.json' if target == 'android'
                     else f'{target}/Runner/ntgcalls/navo-build.json' if target in ('macos', 'ios')
                     else 'windows/runner/ntgcalls/navo-build.json')
    info = {
        'date': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'platform': target, 'mode': 'release', 'host': platform.system(),
        'groupCallFlags': capability_flags(args),
        'tdlibVersion': '1.8.65', 'ntgcallsExpectedVersion': '2.2.5',
        'nativeManifest': json.loads(native.read_text()) if native.exists() else None,
        'targetArchitecture': next((arg.split('=', 1)[1] for arg in args if arg.startswith('--target-platform=')),
                                   {'macos': 'arm64', 'ios': 'arm64', 'android': 'android-arm,android-arm64,android-x64', 'windows': 'x64'}[target]),
    }
    if describe:
        print(json.dumps(info, indent=2))
        return
    flutter = shutil.which('flutter')
    if not flutter:
        raise SystemExit('Flutter SDK not found')
    command = [flutter, 'build', {'android': 'apk'}.get(target, target), '--release', *args]
    result = subprocess.run(command, cwd=ROOT)
    info['buildPassed'] = result.returncode == 0
    output = ROOT / 'build/call-media' / f'{target}-release-config.json'
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(info, indent=2) + '\n')
    print(f'Media build configuration: {output}')
    raise SystemExit(result.returncode)


if __name__ == '__main__':
    main()
