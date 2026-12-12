#!/usr/bin/env bash
#
# build-webrtc-ios.sh
#
# Produces a vendored libwebrtc iOS static-library tree for ntgcalls:
#
#   .tdlib-build/webrtc-ios/{include,lib/libwebrtc.a,VERSIONS,DEPS,NOTICE}
#
# The tree is consumed as NAVO_WEBRTC_ROOT by scripts/build-ntgcalls-ios.sh
# (ntgcalls v2.2.5 pins libwebrtc m149.7827.3.0).
#
# Default mode downloads the official prebuilt webrtc.ios.tar.gz from the
# pytgcalls/webrtc-build GitHub release (same version, ~184 MB, no source
# compile). --from-source compiles from source with the upstream run.py
# workflow instead (several hours and tens of GB of disk; only needed if you
# want to reproduce the archive yourself).
#
# Usage:
#   ./scripts/build-webrtc-ios.sh              # official prebuilt (fast)
#   ./scripts/build-webrtc-ios.sh --from-source # compile from source (slow)
#   ./scripts/build-webrtc-ios.sh --force       # re-fetch / re-extract
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEBRTC_VERSION="${NAVO_WEBRTC_VERSION:-m149.7827.3.0}"
RELEASE_BASE="https://github.com/pytgcalls/webrtc-build/releases/download/${WEBRTC_VERSION}"
ASSET="webrtc.ios.tar.gz"
CACHE_DIR="$REPO_ROOT/.tdlib-build/webrtc-download"
SRC_DIR="$REPO_ROOT/.tdlib-build/webrtc-build"
STAGE_DIR="$REPO_ROOT/.tdlib-build/.webrtc-ios-stage"
DEST="$REPO_ROOT/.tdlib-build/webrtc-ios"

MODE="prebuilt"
FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-source) MODE="source" ;;
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,28p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

require_macos() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "ERROR: libwebrtc iOS can only be built/prepared on macOS" >&2
    exit 1
  fi
  if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    echo "ERROR: iPhoneOS SDK not found (install Xcode and accept the license)" >&2
    exit 1
  fi
}

verify_tree() {
  local root="$1"
  [[ -f "$root/lib/libwebrtc.a" ]] || return 1
  [[ -d "$root/include" ]] || return 1
  # Headers used by ntgcalls' iOS WebRTC integration.
  [[ -f "$root/include/api/peer_connection_interface.h" ]] || return 1
  [[ -f "$root/include/sdk/objc/base/RTCMacros.h" ]] || return 1
  lipo -info "$root/lib/libwebrtc.a" 2>/dev/null | grep -qi "arm64" || return 1
}

print_summary() {
  local size archs
  size="$(du -sh "$DEST/lib/libwebrtc.a" | awk '{print $1}')"
  archs="$(lipo -info "$DEST/lib/libwebrtc.a" | sed 's/^[^:]*: //')"
  cat <<EOF

✓ libwebrtc iOS static library ready:
  root:  $DEST
  lib:   $DEST/lib/libwebrtc.a ($size)
  archs: $archs

Next step (or just run: dart run setup.dart ios):
  export NAVO_WEBRTC_ROOT="$DEST"
  ./scripts/build-ntgcalls-ios.sh
EOF
}

prebuilt_build() {
  if [[ $FORCE -eq 0 ]] && verify_tree "$DEST"; then
    echo "✓ libwebrtc iOS already available at $DEST (reuse)"
    print_summary
    return
  fi

  command -v curl >/dev/null || {
    echo "ERROR: curl not found" >&2
    exit 1
  }

  mkdir -p "$CACHE_DIR"
  local tarball="$CACHE_DIR/$ASSET"
  if [[ ! -f "$tarball" || $FORCE -eq 1 ]]; then
    echo "→ downloading $ASSET ($RELEASE_BASE/$ASSET)"
    curl -fL --retry 3 --retry-delay 2 -C - \
      -o "$tarball" "$RELEASE_BASE/$ASSET" || {
      rm -f "$tarball"
      echo "ERROR: failed to download $ASSET" >&2
      exit 1
    }
  fi

  if ! gzip -t "$tarball"; then
    echo "→ cached archive is corrupt, re-downloading"
    rm -f "$tarball"
    curl -fL --retry 3 --retry-delay 2 \
      -o "$tarball" "$RELEASE_BASE/$ASSET"
    gzip -t "$tarball"
  fi

  rm -rf "$STAGE_DIR"
  mkdir -p "$STAGE_DIR"
  echo "→ extracting $ASSET"
  tar -xzf "$tarball" -C "$STAGE_DIR"

  local pkg=""
  if [[ -d "$STAGE_DIR/webrtc/include" ]]; then
    pkg="$STAGE_DIR/webrtc"
  elif [[ -d "$STAGE_DIR/include" ]]; then
    pkg="$STAGE_DIR"
  else
    pkg="$(find "$STAGE_DIR" -type f -name libwebrtc.a -exec dirname {} \; | head -1)"
    if [[ -z "$pkg" ]]; then
      echo "ERROR: $ASSET does not contain lib/libwebrtc.a (layout changed upstream)" >&2
      exit 1
    fi
    pkg="$(dirname "$pkg")"
  fi

  rm -rf "$DEST"
  mv "$pkg" "$DEST"
  rm -rf "$STAGE_DIR"

  if ! verify_tree "$DEST"; then
    echo "ERROR: extracted tree at $DEST is incomplete or not arm64" >&2
    exit 1
  fi
  print_summary
}

source_build() {
  if [[ $FORCE -eq 0 ]] && verify_tree "$DEST"; then
    echo "✓ libwebrtc iOS already available at $DEST (reuse)"
    print_summary
    return
  fi

  command -v python3 >/dev/null || {
    echo "ERROR: python3 not found" >&2
    exit 1
  }
  command -v git >/dev/null || {
    echo "ERROR: git not found" >&2
    exit 1
  }

  if [[ ! -d "$SRC_DIR/.git" ]]; then
    echo "→ cloning pytgcalls/webrtc-build@$WEBRTC_VERSION"
    git clone --depth 1 --branch "$WEBRTC_VERSION" \
      https://github.com/pytgcalls/webrtc-build.git "$SRC_DIR"
  fi

  (cd "$SRC_DIR" && {
    local tag
    tag="$(git describe --tags --exact-match 2>/dev/null || true)"
    if [[ "$tag" != "$WEBRTC_VERSION" ]]; then
      echo "→ updating webrtc-build checkout to $WEBRTC_VERSION"
      git fetch --depth 1 origin "refs/tags/$WEBRTC_VERSION"
      git checkout -f "$WEBRTC_VERSION"
    fi
  })

  echo "→ building libwebrtc iOS from source (this takes hours)"
  echo "  source: $SRC_DIR"
  (cd "$SRC_DIR" && python3 run.py build ios --no-history)
  (cd "$SRC_DIR" && python3 run.py package ios)

  local pkg="$SRC_DIR/_package/ios/webrtc"
  if [[ ! -f "$pkg/lib/libwebrtc.a" ]]; then
    echo "ERROR: upstream run.py finished without $pkg/lib/libwebrtc.a" >&2
    exit 1
  fi

  rm -rf "$DEST"
  cp -R "$pkg" "$DEST"
  if ! verify_tree "$DEST"; then
    echo "ERROR: packaged tree at $DEST is incomplete or not arm64" >&2
    exit 1
  fi
  print_summary
}

require_macos

echo "→ libwebrtc iOS ($WEBRTC_VERSION, mode: $MODE)"
echo "  dest: $DEST"

if [[ "$MODE" == "prebuilt" ]]; then
  prebuilt_build
else
  source_build
fi
