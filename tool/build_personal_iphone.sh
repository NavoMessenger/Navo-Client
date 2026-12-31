#!/usr/bin/env bash
# Local, signed device build only. Store/CI builds keep their own feature set.
set -euo pipefail
cd "$(dirname "$0")/.."
origin=https://ton-testnet.navo.im
market="${NAVO_TON_MARKET:-false}"
if [[ "$market" != true && "$market" != false ]]; then
  echo "NAVO_TON_MARKET must be true or false" >&2
  exit 2
fi
if [[ $# -eq 0 ]]; then
  flutter build ios --release --no-pub --target=lib/main.dart \
    --dart-define=NAVO_KELIVO_PERSONAL_LOGIN=true \
    --dart-define=NAVO_TON_MARKET="$market" \
    --dart-define=NAVO_TON_TESTNET_ORIGIN="$origin"
elif [[ $# -ne 1 || "$1" != --check-only ]]; then
  echo "Usage: $0 [--check-only]" >&2
  exit 2
fi

app=build/ios/iphoneos/Runner.app
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == im.navo.app ]]
codesign --verify --deep --strict "$app"
python3 - "$app/Frameworks/App.framework/App" "$origin" "$market" <<'PY'
import hashlib
from pathlib import Path
import sys

image = Path(sys.argv[1]).read_bytes()
required = {
    "NVIDIA preset": "https://integrate.api.nvidia.com/v1",
    "NVIDIA Nemotron": "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning",
    "TON testnet origin": sys.argv[2],
    "NFT upgrade": "ton-enable",
    "NFT option at publication": "badge-nft-at-issue",
    "Badge media upload": "artwork-media-v1",
    "Sticker picker": "badgeFromStickers",
    "NFT wallet": "ton-launch",
    "NFT earnings": "ton-earnings",
    "NFT transfers": "ton-transfer",
    "ChatGPT Images": "https://chatgpt.com/images",
    "ChatGPT plan image guard": "ChatGPT plan image generation is unavailable",
    "Kimi Code login": "https://auth.kimi.com/api/oauth/device_authorization",
    "Claude login": "https://api.anthropic.com/v1/oauth/token",
}
if sys.argv[3] == 'true':
    required.update({"Market checkout": "ton-market", "Market profile": "Manage sale",
                     "Market return": "navo://passport?market="})
missing = [name for name, marker in required.items() if marker.encode() not in image]
if missing:
    sys.exit("Personal iPhone build missing " + ", ".join(missing))
print("Navo personal iPhone build verified", hashlib.sha256(image).hexdigest()[:16])
PY
