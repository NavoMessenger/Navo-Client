#!/usr/bin/env python3
"""Fail if any Mach-O archive member requires a newer OS than advertised."""
import re
import subprocess
import sys

maximum, *paths = sys.argv[1:]
def version(value):
    parts = tuple(map(int, value.split('.')))
    return parts + (0,) * (3 - len(parts))

for path in paths:
    output = subprocess.check_output(['xcrun', 'otool', '-l', path], text=True)
    versions = re.findall(r'cmd LC_BUILD_VERSION\b(?:(?!Load command).)*?minos ([\d.]+)', output, re.S)
    versions += re.findall(r'cmd LC_VERSION_MIN_IPHONEOS\b(?:(?!Load command).)*?version ([\d.]+)', output, re.S)
    if not versions or any(version(item) > version(maximum) for item in versions):
        raise SystemExit(f'iOS deployment validation failed: {path}; found {sorted(set(versions))}, maximum {maximum}')
    print(f'iOS deployment validated: {len(versions)} objects, maximum {maximum}')
