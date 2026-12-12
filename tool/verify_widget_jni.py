#!/usr/bin/env python3
"""Verify registered widget JNI methods in the actual minified APK's DEX."""
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
apk = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'build/app/outputs/flutter-apk/app-arm64-v8a-release.apk'
sdk = Path(os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT') or Path.home() / 'Library/Android/sdk')
modern_analyzer = sdk / 'cmdline-tools/latest/bin/apkanalyzer'
analyzer = modern_analyzer if modern_analyzer.is_file() else shutil.which('apkanalyzer')
if not analyzer:
    raise SystemExit('Android SDK apkanalyzer is required')
upstream = ROOT / '.dart_tool/telegram-widget-sdk/packages/android/widget-sandbox/src/main'
source = (upstream / 'cpp/quickjs_jni.c').read_text()
expected = dict(re.findall(r'\{"(native\w+)", "([^"]+)"', source))
expected.update({'dispatch': '(I[[B)Ljava/lang/Object;', 'raise': '([B)V'})
result = subprocess.run([str(analyzer), 'dex', 'code', '--class',
    'org.telegram.widgetsandbox.QuickJSContext', str(apk)], text=True, capture_output=True, check=True)
# Identity-mapped native methods may be omitted from mapping.txt: inspect DEX
# definitions, not mapping entries or mere method-name strings in the pool.
methods = {name: (signature, flags) for flags, name, signature in re.findall(
    r'^\.method (.*?) (\w+)(\([^\n]+)', result.stdout, re.M)}
missing = [name for name, signature in expected.items()
    if name not in methods or methods[name][0] != signature
    or (name.startswith('native') and 'native' not in methods[name][1].split())]
if missing:
    raise SystemExit('Widget JNI methods absent/renamed in DEX: ' + ', '.join(sorted(missing)))
with zipfile.ZipFile(apk) as bundle:
    abis = [name.split('/')[1] for name in bundle.namelist()
        if name.startswith('lib/') and name.endswith('/libtdjson.so')]
    if not abis:
        raise SystemExit('APK contains no TDLib native library')
    for abi in abis:
        if f'lib/{abi}/libtwquickjs.so' not in bundle.namelist():
            raise SystemExit(f'Widget QuickJS library missing for {abi}')
        if b'messageWidget' not in bundle.read(f'lib/{abi}/libtdjson.so'):
            raise SystemExit(f'TDLib widget protocol support missing for {abi}')
    for name in ['sandbox-bundle.js', 'renderer-bundle.js', 'validator-bundle.js',
                 'sandbox-bundle.qbc', 'validator-bundle.qbc']:
        if bundle.read('assets/WidgetJS/' + name) != (upstream / 'assets/WidgetJS' / name).read_bytes():
            raise SystemExit('Widget runtime assets differ from pinned source: ' + name)
print(f'Widget APK verified: {len(expected)} JNI methods, exact pinned assets, ABI={",".join(abis)}')
