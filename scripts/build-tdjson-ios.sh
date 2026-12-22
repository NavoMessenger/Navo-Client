#!/usr/bin/env bash
#
# build-tdjson-ios.sh
#
# Builds a patched TDLib tdjson XCFramework for iOS (arm64 device and
# host-architecture simulator) from source and installs it under ios/tdjson/.
#
# Requirements:
#   - Xcode + CLT, cmake, git, gperf
#   - Homebrew openssl@3 (host tools / prepare step)
#   - Cross-built OpenSSL under .tdlib-build/openssl/iOS{,-simulator}
#     (run scripts/build-openssl-ios.sh first, or this script will call it)
#
# Usage:
#   ./scripts/build-tdjson-ios.sh
#   TD_ENABLE_LTO=OFF ./scripts/build-tdjson-ios.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${TD_BUILD_DIR:-$REPO_ROOT/.tdlib-build}"
OUT_DIR="$REPO_ROOT/ios/tdjson"
PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-session-backup.patch"
TD_REPO="${TD_REPO:-https://github.com/tdlib/td.git}"
TD_COMMIT="${TD_COMMIT:-03220f6b3043c6fd7785fbf0901d63f19ad19974}"
IOS_DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-13.0}"

HOST_OPENSSL="${OPENSSL_ROOT_DIR:-/opt/homebrew/opt/openssl@3}"
if [[ ! -d "$HOST_OPENSSL" ]]; then
  HOST_OPENSSL="/usr/local/opt/openssl@3"
fi
if [[ ! -d "$HOST_OPENSSL" ]]; then
  echo "ERROR: host OpenSSL 3 not found. Install with: brew install openssl@3" >&2
  exit 1
fi

for cmd in cmake git gperf xcodebuild xcrun; do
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
# Ensure iOS OpenSSL exists.
# Validate the compiler/deployment fingerprint even when libraries exist.
IOS_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET" \
  bash "$REPO_ROOT/scripts/build-openssl-ios.sh"

td_cache() {
  python3 "$REPO_ROOT/scripts/tdlib-cache.py" "$1" ios "$BUILD_DIR" "$HOST_OPENSSL" "$TD_COMMIT" \
    "$OUT_DIR/tdjson.xcframework" "$OUT_DIR"/provenance-*.txt
}
if td_cache check; then
  "$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$OUT_DIR/tdjson.xcframework"
  echo "Reusing verified TDLib for ios"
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

TOOLCHAIN="$TD_SRC/CMake/iOS.cmake"
if [[ ! -f "$TOOLCHAIN" ]]; then
  echo "ERROR: missing TDLib iOS toolchain at $TOOLCHAIN" >&2
  exit 1
fi

# Pregenerate TDLib sources for cross-compiling.
echo "Generating TDLib source files (host)..."
rm -rf "$BUILD_DIR/build-ios-native"
cmake -S "$TD_SRC" -B "$BUILD_DIR/build-ios-native" \
  -DCMAKE_BUILD_TYPE=Release \
  -DTD_GENERATE_SOURCE_FILES=ON \
  -DOPENSSL_ROOT_DIR="$HOST_OPENSSL"
cmake --build "$BUILD_DIR/build-ios-native" -j"${TD_BUILD_JOBS:-2}"

make_framework() {
  local dylib="$1"
  local framework_dir="$2"
  local platform_name="$3"
  rm -rf "$framework_dir"
  mkdir -p "$framework_dir"
  cp "$dylib" "$framework_dir/tdjson"
  chmod 0755 "$framework_dir/tdjson"
  /usr/bin/install_name_tool -id "@rpath/tdjson.framework/tdjson" "$framework_dir/tdjson"
  cat >"$framework_dir/Info.plist" <<PLIST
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
  <key>CFBundleSupportedPlatforms</key><array><string>${platform_name}</string></array>
  <key>MinimumOSVersion</key><string>${IOS_DEPLOYMENT_TARGET}</string>
</dict>
</plist>
PLIST
}

build_ios_slice() {
  local ios_platform="$1"
  local openssl_dir="$2"
  local build_name="$3"
  local install_name="$4"
  local ios_arch="${5:-}"
  local out="$BUILD_DIR/$build_name"
  local install="$BUILD_DIR/$install_name"

  echo "Configuring iOS tdjson ($ios_platform${ios_arch:+ arch=$ios_arch})..."
  rm -rf "$out" "$install"
  mkdir -p "$install"

  local cmake_args=(
    -S "$TD_SRC"
    -B "$out"
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN"
    -DIOS_PLATFORM="$ios_platform"
    -DIOS_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_MAKE_PROGRAM="$(command -v make)"
    -DCMAKE_INSTALL_PREFIX="$install"
    -DTD_ENABLE_LTO="${TD_ENABLE_LTO:-ON}"
    -DOPENSSL_FOUND=1
    -DOPENSSL_ROOT_DIR="$openssl_dir"
    -DOPENSSL_INCLUDE_DIR="$openssl_dir/include"
    -DOPENSSL_CRYPTO_LIBRARY="$openssl_dir/lib/libcrypto.a"
    -DOPENSSL_SSL_LIBRARY="$openssl_dir/lib/libssl.a"
    -DOPENSSL_LIBRARIES="$openssl_dir/lib/libcrypto.a;$openssl_dir/lib/libssl.a"
  )
  # TDLib's iOS.cmake defaults SIMULATOR to "x86_64;arm64". Our OpenSSL slice is
  # single-arch (see build-openssl-ios.sh), so pin IOS_ARCH to match.
  if [[ -n "$ios_arch" ]]; then
    cmake_args+=(-DIOS_ARCH="$ios_arch")
  fi

  cmake "${cmake_args[@]}"

  echo "Building iOS tdjson ($ios_platform)..."
  cmake --build "$out" --target install -j"${TD_BUILD_JOBS:-2}"

  if [[ ! -f "$install/lib/libtdjson.dylib" ]]; then
    echo "ERROR: libtdjson.dylib missing under $install/lib" >&2
    ls -la "$install/lib" 2>/dev/null || true
    exit 1
  fi
}

build_ios_slice OS "$BUILD_DIR/openssl/iOS" build-ios-os install-ios-os arm64
DEVICE_FW="$BUILD_DIR/frameworks-ios/device/tdjson.framework"
make_framework "$BUILD_DIR/install-ios-os/lib/libtdjson.dylib" "$DEVICE_FW" iPhoneOS
framework_args=(-framework "$DEVICE_FW")

if [[ "${NAVO_IOS_DEVICE_ONLY:-0}" != "1" ]]; then
  SIM_ARCH="$(uname -m)"
  build_ios_slice SIMULATOR "$BUILD_DIR/openssl/iOS-simulator" build-ios-simulator install-ios-simulator "$SIM_ARCH"
  SIM_FW="$BUILD_DIR/frameworks-ios/simulator/tdjson.framework"
  make_framework "$BUILD_DIR/install-ios-simulator/lib/libtdjson.dylib" "$SIM_FW" iPhoneSimulator
  framework_args+=(-framework "$SIM_FW")
fi

echo "Creating tdjson.xcframework..."
rm -rf "$OUT_DIR/tdjson.xcframework"
mkdir -p "$OUT_DIR"
xcodebuild -create-xcframework \
  "${framework_args[@]}" \
  -output "$OUT_DIR/tdjson.xcframework"

"$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$OUT_DIR/tdjson.xcframework"
"$REPO_ROOT/scripts/write-tdlib-provenance.sh" \
  ios-device \
  "$OUT_DIR/tdjson.xcframework/ios-arm64/tdjson.framework/tdjson" \
  "$OUT_DIR/provenance-device.txt"
if [[ "${NAVO_IOS_DEVICE_ONLY:-0}" != "1" ]]; then
  "$REPO_ROOT/scripts/write-tdlib-provenance.sh" \
    ios-simulator \
    "$OUT_DIR/tdjson.xcframework/ios-${SIM_ARCH}-simulator/tdjson.framework/tdjson" \
    "$OUT_DIR/provenance-simulator.txt"
else
  # A previous local build may have left a simulator receipt in the output.
  rm -f "$OUT_DIR/provenance-simulator.txt"
fi

td_cache save || true
echo "Done: $OUT_DIR/tdjson.xcframework"
echo "Next: cd ios && pod install   (then: flutter run)"
