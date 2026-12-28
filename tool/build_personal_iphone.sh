#!/usr/bin/env bash
# Local, signed device build only. Store/CI builds keep their own feature set.
set -euo pipefail
cd "$(dirname "$0")/.."
origin=https://ton-testnet.navo.im
if [[ $# -eq 0 ]]; then
  flutter build ios --release --no-pub --target=lib/main.dart \
    --dart-define=NAVO_KELIVO_PERSONAL_LOGIN=true \
    --dart-define=NAVO_TON_TESTNET_ORIGIN="$origin"
elif [[ $# -ne 1 || "$1" != --check-only ]]; then
  echo "Usage: $0 [--check-only]" >&2
  exit 2
fi

app=build/ios/iphoneos/Runner.app
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == im.navo.app ]]
codesign --verify --deep --strict "$app"
python3 - "$app/Frameworks/App.framework/App" "$origin" <<'PY'
import hashlib
from pathlib import Path
import sys

image = Path(sys.argv[1]).read_bytes()
required = {
    "TON testnet origin": sys.argv[2],
    "NFT upgrade": "ton-enable",
    "NFT wallet": "ton-launch",
    "NFT earnings": "ton-earnings",
    "NFT transfers": "ton-transfer",
    "Kimi Code login": "https://auth.kimi.com/api/oauth/device_authorization",
    "Claude login": "https://api.anthropic.com/v1/oauth/token",
}
missing = [name for name, marker in required.items() if marker.encode() not in image]
if missing:
    sys.exit("Personal iPhone build missing " + ", ".join(missing))
print("Navo personal iPhone build verified", hashlib.sha256(image).hexdigest()[:16])
PY
