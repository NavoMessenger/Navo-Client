#!/usr/bin/env python3
"""Verify the *packaged* Widget TDLib and SDK, allowing Xcode strip/sign changes.

Usage: python3 tool/verify_widget_apple.py {macos,ios} /path/to/Navo.app
This is artifact verification, not real-bot or device acceptance.
"""
import argparse
import ctypes
import hashlib
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ('sandbox-bundle.js', 'sandbox-bundle.qbc', 'validator-bundle.js',
          'validator-bundle.qbc', 'renderer-bundle.js')


def sections(binary):
    """Only file-backed Mach-O sections; signing/symbol stripping changes LinkEdit."""
    data = binary.read_bytes()
    magic = struct.unpack_from('>I', data)[0]
    slices = []
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack_from('>I', data, 4)[0]
        stride = 32 if magic == 0xCAFEBABF else 20
        for i in range(count):
            pos = 8 + i * stride
            fmt = '>QQ' if stride == 32 else '>II'
            offset, length = struct.unpack_from(fmt, data, pos + 8)
            slices.append(data[offset:offset + length])
    else:
        slices = [data]
    result = {}
    for blob in slices:
        assert struct.unpack_from('<I', blob)[0] == 0xFEEDFACF, 'Expected 64-bit Mach-O'
        cpu, subtype = struct.unpack_from('<II', blob, 4)
        pos = 32
        for _ in range(struct.unpack_from('<I', blob, 16)[0]):
            command, length = struct.unpack_from('<II', blob, pos)
            if command == 0x19:  # LC_SEGMENT_64
                for i in range(struct.unpack_from('<I', blob, pos + 64)[0]):
                    section = pos + 72 + 80 * i
                    name = blob[section:section + 16].split(b'\0')[0].decode()
                    segment = blob[section + 16:section + 32].split(b'\0')[0].decode()
                    size = struct.unpack_from('<Q', blob, section + 40)[0]
                    offset = struct.unpack_from('<I', blob, section + 48)[0]
                    if offset:
                        result[(cpu, subtype, segment, name)] = blob[offset:offset + size]
            pos += length
    return result


def verify(platform, app):
    if platform == 'macos':
        source = ROOT / 'macos/tdjson/tdjson.framework/Versions/A/tdjson'
        packaged = app / 'Contents/Frameworks/tdjson.framework/Versions/A/tdjson'
        provenance = ROOT / 'macos/tdjson/provenance.txt'
    else:
        source = ROOT / 'ios/tdjson/tdjson.xcframework/ios-arm64/tdjson.framework/tdjson'
        packaged = app / 'Frameworks/tdjson.framework/tdjson'
        provenance = ROOT / 'ios/tdjson/provenance-device.txt'
    manifest = (ROOT / 'third_party/tdlib-patches/production-manifest.txt').read_text()
    commit = next(line.split()[1] for line in manifest.splitlines() if line.startswith('tdlib_commit '))
    record = provenance.read_text()
    assert f'tdlib_commit {commit}\n' in record, 'Stale source provenance'
    assert f'binary_sha256 {hashlib.sha256(source.read_bytes()).hexdigest()}\n' in record, 'Source hash mismatch'
    expected, actual = sections(source), sections(packaged)
    assert expected and expected.keys() == actual.keys(), 'Architecture or section mismatch'
    for key in expected:
        assert expected[key] == actual[key], f'Stale/different packaged native section: {key}'
    content = packaged.read_bytes()
    for name in (b'messageWidget', b'getWidgetQueryAnswer', b'getWidgetPublicData', commit.encode()):
        assert name in content, f'Missing native Widget protocol/commit marker: {name!r}'
    candidates = [p.parent for p in app.rglob('renderer-bundle.js') if p.parent.name == 'WidgetJS']
    assert len(candidates) == 1, f'Expected one SDK resource bundle, got {len(candidates)}'
    sdk = ROOT / '.dart_tool/telegram-widget-sdk/packages/ios/Sources/WidgetSandbox/WidgetJS'
    if not sdk.is_dir():
        subprocess.run(['bash', str(ROOT / 'scripts/prepare-widget-sdk.sh')], check=True)
    for name in ASSETS:
        assert (candidates[0] / name).read_bytes() == (sdk / name).read_bytes(), f'Mixed SDK asset: {name}'
    if platform == 'macos':
        lib = ctypes.CDLL(str(packaged.resolve()))
        lib.td_execute.argtypes = [ctypes.c_char_p]
        lib.td_execute.restype = ctypes.c_char_p
        answer = json.loads(lib.td_execute(b'{"@type":"getOption","name":"commit_hash"}'))
        assert answer.get('value') == commit, answer
    print(f'PASS: {platform} packaged TDLib ({len(actual)} code/data sections), commit, provenance, and 5 pinned SDK assets')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('platform', choices=('macos', 'ios'))
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    verify(args.platform, args.app)
