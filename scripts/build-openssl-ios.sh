#!/usr/bin/env bash
#
# build-openssl-ios.sh
#
# Cross-compiles static OpenSSL (libcrypto.a + libssl.a + headers) for iOS
# device (arm64) and iOS Simulator (host arch: arm64 or x86_64) into:
#   .tdlib-build/openssl/iOS
#   .tdlib-build/openssl/iOS-simulator
# Used by scripts/build-tdjson-ios.sh (which pins IOS_ARCH to the same slice).
#
# Requirements: Xcode (xcrun), curl, make, perl.
#
# Usage:
#   ./scripts/build-openssl-ios.sh
#   OPENSSL_VERSION=3.3.2 ./scripts/build-openssl-ios.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$REPO_ROOT/.tdlib-build"
OPENSSL_VERSION="${OPENSSL_VERSION:-3.3.2}"
IOS_DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-13.0}"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "ERROR: xcrun not found. Install Xcode." >&2
  exit 1
fi

mkdir -p "$BUILD_DIR"
SRC="$BUILD_DIR/openssl-$OPENSSL_VERSION"
if [[ ! -d "$SRC" ]]; then
  echo "Downloading OpenSSL $OPENSSL_VERSION..."
  curl -fsSL \
    "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" \
    -o "$BUILD_DIR/openssl.tar.gz"
  mkdir -p "$SRC"
  tar xzf "$BUILD_DIR/openssl.tar.gz" -C "$SRC" --strip-components=1
fi

build_one() {
  local target="$1"
  local prefix="$2"
  local effective_minimum="$IOS_DEPLOYMENT_TARGET"
  if [[ "$target" == iossimulator-arm64-xcrun && "$IOS_DEPLOYMENT_TARGET" == "13.0" ]]; then
    effective_minimum="14.0" # First supported arm64 simulator deployment.
  fi
  local minimum_flag="-miphoneos-version-min=$effective_minimum"
  if [[ "$target" == iossimulator-* ]]; then
    minimum_flag="-mios-simulator-version-min=$effective_minimum"
  fi
  local fingerprint="$OPENSSL_VERSION|$target|$minimum_flag|$(xcrun clang --version | head -1)"
  if [[ -f "$prefix/lib/libssl.a" && -f "$prefix/lib/libcrypto.a" &&
        -f "$prefix/.navo-build-target" &&
        "$(cat "$prefix/.navo-build-target")" == "$fingerprint" ]]; then
    python3 "$REPO_ROOT/scripts/check-ios-minimum-version.py" "$effective_minimum" "$prefix/lib/libcrypto.a" "$prefix/lib/libssl.a"
    echo "OpenSSL $target already built — skipping."
    return
  fi
  echo "Building OpenSSL for $target → $prefix ..."
  (
    cd "$SRC"
    make clean >/dev/null 2>&1 || true
    ./Configure "$target" "$minimum_flag" \
      no-shared no-tests no-apps no-docs --libdir=lib --prefix="$prefix"
    make -j"${NAVO_IOS_BUILD_JOBS:-$(getconf _NPROCESSORS_ONLN)}" build_libs
    make install_dev
  )
  python3 "$REPO_ROOT/scripts/check-ios-minimum-version.py" "$effective_minimum" "$prefix/lib/libcrypto.a" "$prefix/lib/libssl.a"
  printf '%s\n' "$fingerprint" > "$prefix/.navo-build-target"
  echo "  OK: $prefix/lib/{libssl,libcrypto}.a"
}

build_one ios64-xcrun "$BUILD_DIR/openssl/iOS"

# Simulator OpenSSL must match the host we develop on. TDLib's default SIMULATOR
# arch is "x86_64;arm64"; build-tdjson-ios.sh pins IOS_ARCH to this same slice.
if [[ "${NAVO_IOS_DEVICE_ONLY:-0}" != "1" ]]; then
  if [[ "$(uname -m)" == "x86_64" ]]; then
    build_one iossimulator-x86_64-xcrun "$BUILD_DIR/openssl/iOS-simulator"
  else
    build_one iossimulator-arm64-xcrun "$BUILD_DIR/openssl/iOS-simulator"
  fi
fi

echo "Done."
