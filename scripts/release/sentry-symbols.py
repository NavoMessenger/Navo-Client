"""Upload native debug information with Sentry CLI when configured."""

import os
from pathlib import Path
import shutil
import subprocess
import sys

SYMBOLS = {
    "android": "build/app/outputs/native-debug-symbols/release/native-debug-symbols.zip",
    "ios": "build/ios/archive/Runner.xcarchive/dSYMs",
    "macos": "build/macos/Build/Products/Release",
    "windows": "build/windows/x64/runner/Release",
}


def upload(platform, env, root=Path(".")):
    if not env.get("SENTRY_AUTH_TOKEN"):
        return
    for name in ("SENTRY_ORG", "SENTRY_PROJECT"):
        if not env.get(name):
            raise SystemExit(f"Set {name} to enable Sentry symbol uploads.")
    source = root / SYMBOLS[platform]
    if not source.exists():
        # Local macOS/Windows CLI layouts can differ from the hosted build.
        print(f"No native symbols found for {platform} at {SYMBOLS[platform]}.")
        return
    cli = shutil.which("sentry-cli")
    if cli:
        args = [cli]
    else:
        npm = shutil.which("npm")
        if not npm:
            raise SystemExit("Install sentry-cli or npm to upload debug symbols.")
        args = [npm, "exec", "--yes", "--package=@sentry/cli@2.58.2", "--", "sentry-cli"]
    env = dict(env)
    if not env.get("SENTRY_URL"):
        env.pop("SENTRY_URL", None)
    try:
        subprocess.run([*args, "debug-files", "upload", str(source)], env=env, check=True)
    except subprocess.CalledProcessError:
        raise SystemExit("Sentry symbol upload failed.") from None


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in SYMBOLS:
        sys.exit("Usage: sentry-symbols.py android|ios|macos|windows")
    upload(sys.argv[1], os.environ)
