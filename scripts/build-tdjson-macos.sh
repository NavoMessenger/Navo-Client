#!/usr/bin/env bash
#
# build-tdjson-macos.sh
#
# Builds a patched TDLib tdjson.framework for macOS and installs it under
# macos/tdjson/. Requires: cmake, git, gperf, Homebrew openssl@3, Xcode CLT.
#
# Usage:
#   ./scripts/build-tdjson-macos.sh
#   TD_ENABLE_LTO=OFF ./scripts/build-tdjson-macos.sh   # faster / larger
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${TD_BUILD_DIR:-$REPO_ROOT/.tdlib-build}"
OUT_DIR="$REPO_ROOT/macos/tdjson"
PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-session-backup.patch"
TD_REPO="${TD_REPO:-https://github.com/tdlib/td.git}"
TD_COMMIT="${TD_COMMIT:-03220f6b3043c6fd7785fbf0901d63f19ad19974}"
OPENSSL_ROOT="${OPENSSL_ROOT_DIR:-/opt/homebrew/opt/openssl@3}"
if [[ ! -d "$OPENSSL_ROOT" ]]; then
  OPENSSL_ROOT="/usr/local/opt/openssl@3"
fi
if [[ ! -d "$OPENSSL_ROOT" ]]; then
  echo "ERROR: OpenSSL 3 not found. Install with: brew install openssl@3" >&2
  exit 1
fi

for cmd in cmake git gperf; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: $cmd is required" >&2
    exit 1
  fi
done
if [[ ! -f "$PATCH" ]]; then
  echo "ERROR: missing patch $PATCH" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR"
td_cache() {
  python3 "$REPO_ROOT/scripts/tdlib-cache.py" "$1" macos "$BUILD_DIR" "$OPENSSL_ROOT" "$TD_COMMIT" \
    "$OUT_DIR/tdjson.framework" "$OUT_DIR/provenance.txt"
}
if td_cache check; then
  "$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$OUT_DIR/tdjson.framework"
  echo "Reusing verified TDLib for macos"
  exit 0
fi

TD_SRC="$BUILD_DIR/td"
bash "$REPO_ROOT/scripts/prepare-tdlib.sh" "$TD_SRC" "$TD_REPO" "$TD_COMMIT"

echo "Applying Navo session-backup patch..."
if git -C "$TD_SRC" apply --unidiff-zero --check "$PATCH"; then
  git -C "$TD_SRC" apply --unidiff-zero "$PATCH"
elif git -C "$TD_SRC" apply --unidiff-zero --reverse --check "$PATCH"; then
  echo "Patch already applied"
else
  echo "ERROR: failed to apply $PATCH" >&2
  exit 1
fi

JOIN_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-join-by-request-guard-bot.patch"
if [[ -f "$JOIN_PATCH" ]]; then
  echo "Applying Navo join-by-request guard-bot patch..."
  if git -C "$TD_SRC" apply --check "$JOIN_PATCH"; then
    git -C "$TD_SRC" apply "$JOIN_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$JOIN_PATCH"; then
    echo "Join-by-request patch already applied"
  else
    echo "ERROR: failed to apply $JOIN_PATCH" >&2
    exit 1
  fi
fi

IV_NOISE_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-silence-album-iv-noise.patch"
if [[ -f "$IV_NOISE_PATCH" ]]; then
  echo "Applying Navo silence album Instant View noise patch..."
  if git -C "$TD_SRC" apply --check "$IV_NOISE_PATCH"; then
    git -C "$TD_SRC" apply "$IV_NOISE_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$IV_NOISE_PATCH"; then
    echo "Album IV noise patch already applied"
  else
    echo "ERROR: failed to apply $IV_NOISE_PATCH" >&2
    exit 1
  fi
fi

OLDER_HISTORY_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-force-server-older-history.patch"
if [[ -f "$OLDER_HISTORY_PATCH" ]]; then
  echo "Applying Navo force-server-older-history patch..."
  if git -C "$TD_SRC" apply --check "$OLDER_HISTORY_PATCH"; then
    git -C "$TD_SRC" apply "$OLDER_HISTORY_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$OLDER_HISTORY_PATCH"; then
    echo "Force-server-older-history patch already applied"
  else
    echo "ERROR: failed to apply $OLDER_HISTORY_PATCH" >&2
    exit 1
  fi
fi

TON_REVENUE_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-bot-ton-revenue.patch"
if [[ -f "$TON_REVENUE_PATCH" ]]; then
  echo "Applying Navo bot TON revenue patch..."
  if git -C "$TD_SRC" apply --check "$TON_REVENUE_PATCH"; then
    git -C "$TD_SRC" apply "$TON_REVENUE_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$TON_REVENUE_PATCH"; then
    echo "Bot TON revenue patch already applied"
  else
    echo "ERROR: failed to apply $TON_REVENUE_PATCH" >&2
    exit 1
  fi
fi

# Reuse TDLib's multi-client scheduler without merging account state.
SCHEDULER_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-shared-client-scheduler.patch"
git -C "$TD_SRC" apply --check "$SCHEDULER_PATCH"
git -C "$TD_SRC" apply "$SCHEDULER_PATCH"

# Let clients check the server flags before presenting giveaway purchases.
GIVEAWAY_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-giveaway-config.patch"
git -C "$TD_SRC" apply --check "$GIVEAWAY_PATCH"
git -C "$TD_SRC" apply "$GIVEAWAY_PATCH"

LIVE_LOCATION_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-live-location-no-replay.patch"
git -C "$TD_SRC" apply --check "$LIVE_LOCATION_PATCH"
git -C "$TD_SRC" apply "$LIVE_LOCATION_PATCH"

# Ensure Navo symbols are exported on Apple platforms.
EXPORT_LIST="$TD_SRC/tdclientjson_export_list"
if [[ -f "$EXPORT_LIST" ]]; then
  for sym in \
    _td_navo_export_session_string \
    _td_navo_import_session_string \
    _td_navo_last_error
  do
    if ! grep -qx "$sym" "$EXPORT_LIST"; then
      echo "$sym" >>"$EXPORT_LIST"
    fi
  done
fi

OUT="$BUILD_DIR/build-macos"
rm -rf "$OUT"
echo "Configuring macOS tdjson (OpenSSL: $OPENSSL_ROOT)..."
cmake -S "$TD_SRC" -B "$OUT" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.15}" \
  -DTD_ENABLE_LTO="${TD_ENABLE_LTO:-ON}" \
  -DOPENSSL_ROOT_DIR="$OPENSSL_ROOT" \
  -DOPENSSL_INCLUDE_DIR="$OPENSSL_ROOT/include" \
  -DOPENSSL_CRYPTO_LIBRARY="$OPENSSL_ROOT/lib/libcrypto.a" \
  -DOPENSSL_SSL_LIBRARY="$OPENSSL_ROOT/lib/libssl.a"

echo "Building tdjson..."
cmake --build "$OUT" --target tdjson -j"${TD_BUILD_JOBS:-2}"

# Prefer framework output; fall back to packaging the dylib.
FRAMEWORK_SRC=""
if [[ -d "$OUT/tdjson.framework" ]]; then
  FRAMEWORK_SRC="$OUT/tdjson.framework"
elif [[ -f "$OUT/libtdjson.dylib" ]]; then
  FRAMEWORK_SRC="$OUT/tdjson.framework"
  mkdir -p "$FRAMEWORK_SRC/Versions/A/Resources"
  cp "$OUT/libtdjson.dylib" "$FRAMEWORK_SRC/Versions/A/tdjson"
  ln -sf A "$FRAMEWORK_SRC/Versions/Current"
  ln -sf Versions/Current/tdjson "$FRAMEWORK_SRC/tdjson"
  ln -sf Versions/Current/Resources "$FRAMEWORK_SRC/Resources"
  cat >"$FRAMEWORK_SRC/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>tdjson</string>
  <key>CFBundleIdentifier</key><string>org.telegram.tdjson</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>tdjson</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.8.70</string>
  <key>CFBundleVersion</key><string>1.8.70</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>MinimumOSVersion</key><string>10.15</string>
</dict>
</plist>
PLIST
  install_name_tool -id "@rpath/tdjson.framework/tdjson" "$FRAMEWORK_SRC/Versions/A/tdjson" || true
else
  echo "ERROR: tdjson build output not found under $OUT" >&2
  ls -la "$OUT" || true
  exit 1
fi

rm -rf "$OUT_DIR/tdjson.framework"
mkdir -p "$OUT_DIR"
cp -R "$FRAMEWORK_SRC" "$OUT_DIR/tdjson.framework"

# Strip if possible (keep exported symbols).
if command -v strip >/dev/null 2>&1; then
  strip -x "$OUT_DIR/tdjson.framework/Versions/A/tdjson" 2>/dev/null \
    || strip -x "$OUT_DIR/tdjson.framework/tdjson" 2>/dev/null \
    || true
fi

"$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$OUT_DIR/tdjson.framework"
"$REPO_ROOT/scripts/write-tdlib-provenance.sh" \
  macos \
  "$OUT_DIR/tdjson.framework/Versions/A/tdjson" \
  "$OUT_DIR/provenance.txt"

td_cache save || true
echo "Done: $OUT_DIR/tdjson.framework"
echo "Next: ruby macos/add_tdjson.rb   # once, to link into Xcode project"
echo "Then: flutter run -d macos"
