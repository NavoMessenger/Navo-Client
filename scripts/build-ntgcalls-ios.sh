#!/usr/bin/env bash
#
# build-ntgcalls-ios.sh
#
# Builds ntgcalls (v2.2.5) for iOS and installs headers + the bundled static
# library (WebRTC + FFmpeg + OpenH264 archived into libntgcalls.a) under
# ios/Runner/ntgcalls/. This is a real-link build: on failure it exits non-zero
# instead of silently falling back to CallMedia stubs.
#
# Prerequisites (each script is idempotent / cached):
#   ./scripts/build-webrtc-ios.sh     # → .tdlib-build/webrtc-ios
#   ./scripts/build-boost-ios.sh      # → .tdlib-build/boost-ios (header-only)
#   ./scripts/build-openh264-ios.sh   # → .tdlib-build/openh264-ios
#   ./scripts/build-ffmpeg-ios.sh     # → .tdlib-build/ffmpeg-ios
# (or run `dart run setup.dart ios`, which prepares all of them in order.)
#
# Usage:
#   ./scripts/build-ntgcalls-ios.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${NTGCALLS_VERSION:-v2.2.5}"
SRC_DIR="${NTGCALLS_SRC:-$REPO_ROOT/.tdlib-build/ntgcalls-src}"
DEST="$REPO_ROOT/ios/Runner/ntgcalls"
BUILD_DIR="$REPO_ROOT/.tdlib-build/ntgcalls-ios"
PATCH_DIR="$REPO_ROOT/third_party/ntgcalls-patches"

echo "→ ntgcalls iOS build ($VERSION)"
echo "  src:  $SRC_DIR"
echo "  dest: $DEST"
echo "  webrtc: ${NAVO_WEBRTC_ROOT:-<unset>}"
echo "  boost: ${NAVO_BOOST_ROOT:-<unset>}"
echo "  openh264: ${NAVO_OPENH264_ROOT:-<unset>}"
echo "  ffmpeg: ${NAVO_FFMPEG_ROOT:-<unset>}"

if [[ ! -d "$SRC_DIR/.git" ]]; then
  mkdir -p "$(dirname "$SRC_DIR")"
  echo "  → cloning pytgcalls/ntgcalls@$VERSION"
  git clone --depth 1 --branch "$VERSION" \
    https://github.com/pytgcalls/ntgcalls.git "$SRC_DIR" || {
    echo "ERROR: failed to clone ntgcalls $VERSION" >&2
    exit 1
  }
fi

[[ "$(git -C "$SRC_DIR" rev-parse HEAD)" == 1f4e4baadc77ce74753c037741c21ca95b1ca737 ]] || {
  echo "ERROR: expected pinned ntgcalls 2.2.5 commit" >&2; exit 1
}

# Apply the shared outgoing-sink lifetime fix before platform build patches.
LIFETIME_PATCH="$PATCH_DIR/0003-unregister-outgoing-sinks.patch"
if ! git -C "$SRC_DIR" apply --reverse --check "$LIFETIME_PATCH" 2>/dev/null; then
  git -C "$SRC_DIR" apply --check "$LIFETIME_PATCH"
  git -C "$SRC_DIR" apply "$LIFETIME_PATCH"
fi

# Apply Navo iOS toolchain patches (idempotent Python rewriter).
PATCH_PY="$PATCH_DIR/apply_ios_cmake_patches.py"
if [[ -f "$PATCH_PY" ]]; then
  echo "  → applying CMake iOS patches"
  python3 "$PATCH_PY" "$SRC_DIR"
fi

# Fresh configure every run: stale CMake caches hide toolchain/env changes
# (e.g. an earlier run without -DCMAKE_TOOLCHAIN_FILE still errors on
# GetProperty even after the script is fixed).
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

# Do NOT install headers until a library exists — otherwise
# `#if __has_include("ntgcalls/…")` enables the real API and the link fails.

IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
if [[ -z "$IOS_SDK" ]]; then
  echo "ERROR: iPhoneOS SDK not found (install Xcode)" >&2
  exit 1
fi

for root_var in NAVO_WEBRTC_ROOT NAVO_BOOST_ROOT NAVO_OPENH264_ROOT NAVO_FFMPEG_ROOT; do
  root="${!root_var:-}"
  if [[ -z "$root" || ! -d "$root" ]]; then
    echo "ERROR: $root_var is not set to an existing directory." >&2
    echo "       Run scripts/build-{webrtc,boost,openh264,ffmpeg}-ios.sh first," >&2
    echo "       or use 'dart run setup.dart ios' which prepares them in order." >&2
    exit 1
  fi
done

echo "  → configuring CMake (iphoneos arm64)…"
set +e
cmake -S "$SRC_DIR" -B "$BUILD_DIR/device" \
  -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$SRC_DIR/cmake/Toolchain.cmake" \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTATIC_BUILD=ON \
  -DIS_PYTHON=OFF \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DCMAKE_OSX_SYSROOT="$IOS_SDK" \
  -DANDROID_ABI=OFF
CONFIG_RC=$?
set -e

if [[ $CONFIG_RC -ne 0 ]]; then
  echo "ERROR: ntgcalls CMake configure for iOS failed" >&2
  exit 1
fi

echo "  → building…"
set +e
cmake --build "$BUILD_DIR/device" -j"${NAVO_IOS_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
BUILD_RC=$?
set -e

if [[ $BUILD_RC -ne 0 ]]; then
  echo "ERROR: ntgcalls iOS build failed" >&2
  exit 1
fi

LIB="$(find "$BUILD_DIR/device" "$SRC_DIR/static-output" \
  \( -name 'libntgcalls.a' -o -name 'libntgcalls.dylib' \) 2>/dev/null | head -1 || true)"
if [[ -z "$LIB" ]]; then
  echo "ERROR: build finished but libntgcalls not found" >&2
  exit 1
fi

mkdir -p "$DEST/include" "$DEST/lib"
if [[ -f "$SRC_DIR/include/ntgcalls.h" ]]; then
  cp "$SRC_DIR/include/ntgcalls.h" "$DEST/include/ntgcalls.h"
  cp "$SRC_DIR/include/ntgcalls.h" "$DEST/ntgcalls.h"
elif [[ -f "$REPO_ROOT/macos/Runner/ntgcalls/include/ntgcalls.h" ]]; then
  cp "$REPO_ROOT/macos/Runner/ntgcalls/include/ntgcalls.h" "$DEST/include/ntgcalls.h"
  cp "$REPO_ROOT/macos/Runner/ntgcalls/include/ntgcalls.h" "$DEST/ntgcalls.h"
fi
cp "$LIB" "$DEST/lib/"
python3 - "$DEST" "$SRC_DIR" "$LIFETIME_PATCH" <<'PY'
from pathlib import Path
import hashlib, json, subprocess, sys
dest, src, patch = map(Path, sys.argv[1:])
data = {'version': '2.2.5',
        'sourceCommit': subprocess.check_output(['git', '-C', str(src), 'rev-parse', 'HEAD'], text=True).strip(),
        'architecture': 'arm64',
        'patches': {patch.name: hashlib.sha256(patch.read_bytes()).hexdigest()},
        'librarySha256': hashlib.sha256((dest / 'lib/libntgcalls.a').read_bytes()).hexdigest()}
(dest / 'navo-build.json').write_text(json.dumps(data, indent=2) + '\n')
PY
echo "✓ installed $(basename "$LIB") + headers → $DEST"
if command -v ruby >/dev/null && [[ -f "$REPO_ROOT/ios/add_call_media_sources.rb" ]]; then
  (cd "$REPO_ROOT/ios" && ruby add_call_media_sources.rb) || true
fi
