#!/usr/bin/env bash
#
# build-openh264-ios.sh
#
# Builds Cisco OpenH264 v2.6.0 for iOS (device arm64) and installs the static
# library + headers into .tdlib-build/openh264-ios/.
#
# ntgcalls uses OpenH264 for its software H.264 encoder/decoder (WelsCreateSVC
# API). Upstream publishes no iOS prebuilt, but the OpenH264 Makefile has an
# `OS=ios` target that works with Xcode.
#
# Output:
#   .tdlib-build/openh264-ios/lib/libopenh264.a
#   .tdlib-build/openh264-ios/include/wels/*.h
# Consumed by the patched FindOpenH264.cmake via NAVO_OPENH264_ROOT.
#
# Usage:
#   ./scripts/build-openh264-ios.sh          # build (cached)
#   ./scripts/build-openh264-ios.sh --force  # clean + rebuild
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${NAVO_OPENH264_VERSION:-v2.6.0}"
SRC_DIR="${NAVO_OPENH264_SRC:-$REPO_ROOT/.tdlib-build/openh264-src}"
BUILD_DIR="$REPO_ROOT/.tdlib-build/openh264-build"
DEST="$REPO_ROOT/.tdlib-build/openh264-ios"
JOBS="${NAVO_IOS_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,26p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: OpenH264 iOS can only be built on macOS" >&2
  exit 1
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo "ERROR: iPhoneOS SDK not found (install Xcode)" >&2
  exit 1
fi

verify_tree() {
  [[ -f "$DEST/lib/libopenh264.a" ]] || return 1
  [[ -f "$DEST/include/wels/codec_api.h" ]] || return 1
  lipo -info "$DEST/lib/libopenh264.a" 2>/dev/null | grep -qi arm64 || return 1
}

if [[ $FORCE -eq 0 ]] && verify_tree; then
  echo "✓ OpenH264 iOS already available at $DEST (reuse)"
  exit 0
fi

if [[ ! -d "$SRC_DIR/.git" ]]; then
  mkdir -p "$(dirname "$SRC_DIR")"
  echo "→ cloning cisco/openh264@$VERSION"
  git clone --depth 1 --branch "$VERSION" \
    https://github.com/cisco/openh264.git "$SRC_DIR"
fi

# Xcode 14+ removed bitcode; both -fembed-bitcode and -fno-embed-bitcode are
# rejected by modern clang. Bitcode is no longer required by Apple, so remove
# the flag entirely for the iOS build.
PLATFORM_MK="$SRC_DIR/build/platform-ios.mk"
if rg -q -- "embed-bitcode" "$PLATFORM_MK"; then
  echo "→ removing embed-bitcode flags from platform-ios.mk (obsolete on Xcode 14+)"
  python3 - "$PLATFORM_MK" <<'PY'
import pathlib
import sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
t = t.replace("-fembed-bitcode", "")
t = t.replace("-fno-embed-bitcode", "")
t = t.replace("  ", " ")
p.write_text(t)
PY
fi

mkdir -p "$BUILD_DIR"
echo "→ building OpenH264 iOS (OS=ios ARCH=arm64, jobs=$JOBS)"
make -C "$SRC_DIR" OS=ios ARCH=arm64 SDK_MIN=13.0 clean
make -C "$SRC_DIR" \
  OS=ios ARCH=arm64 SDK_MIN=13.0 \
  -j"$JOBS" libraries

rm -rf "$DEST"
mkdir -p "$DEST/lib" "$DEST/include/wels"
cp "$SRC_DIR/libopenh264.a" "$DEST/lib/libopenh264.a"
cp "$SRC_DIR"/codec/api/wels/*.h "$DEST/include/wels/"

if ! verify_tree; then
  echo "ERROR: OpenH264 iOS tree incomplete at $DEST" >&2
  exit 1
fi

echo "✓ OpenH264 iOS installed → $DEST"
echo "  lib:   $DEST/lib/libopenh264.a ($(du -h "$DEST/lib/libopenh264.a" | awk '{print $1}'))"
echo "  archs: $(lipo -info "$DEST/lib/libopenh264.a" | sed 's/^[^:]*: //')"
echo "  export NAVO_OPENH264_ROOT=\"$DEST\""
