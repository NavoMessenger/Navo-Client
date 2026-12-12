#!/usr/bin/env bash
#
# build-boost-ios.sh
#
# Prepares a header-only Boost tree for the iOS ntgcalls build.
#
# ntgcalls only uses boost::json and boost::system, both of which are
# header-only in Boost 1.91 — no compiled library is required on iOS. Headers
# are platform-independent, so we take them from the official
# pytgcalls/boost release archive (same version ntgcalls pins).
#
# Output: .tdlib-build/boost-ios/include/boost/...
# Consumed by the patched FindBoost.cmake via NAVO_BOOST_ROOT.
#
# Usage:
#   ./scripts/build-boost-ios.sh          # fetch headers (cached)
#   ./scripts/build-boost-ios.sh --force  # re-download / re-extract
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOST_VERSION="${NAVO_BOOST_VERSION:-1.91.0}"
RELEASE_BASE="https://github.com/pytgcalls/boost/releases/download/v${BOOST_VERSION}"
ASSET="boost.macos-arm64.tar.gz"
CACHE_DIR="$REPO_ROOT/.tdlib-build/boost-download"
STAGE_DIR="$REPO_ROOT/.tdlib-build/.boost-ios-stage"
DEST="$REPO_ROOT/.tdlib-build/boost-ios"

FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,22p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

verify_tree() {
  [[ -f "$DEST/include/boost/json.hpp" ]] || return 1
  [[ -f "$DEST/include/boost/system/error_code.hpp" ]] || return 1
}

if [[ $FORCE -eq 0 ]] && verify_tree; then
  echo "✓ Boost ${BOOST_VERSION} headers already available at $DEST (reuse)"
  exit 0
fi

command -v curl >/dev/null || {
  echo "ERROR: curl not found" >&2
  exit 1
}

mkdir -p "$CACHE_DIR"
local_tarball="$CACHE_DIR/$ASSET"
if [[ ! -f "$local_tarball" || $FORCE -eq 1 ]]; then
  echo "→ downloading $ASSET ($RELEASE_BASE/$ASSET)"
  curl -fL --retry 3 --retry-delay 2 -C - \
    -o "$local_tarball" "$RELEASE_BASE/$ASSET" || {
    rm -f "$local_tarball"
    echo "ERROR: failed to download $ASSET" >&2
    exit 1
  }
fi

if ! gzip -t "$local_tarball"; then
  echo "→ cached archive is corrupt, re-downloading"
  rm -f "$local_tarball"
  curl -fL --retry 3 --retry-delay 2 \
    -o "$local_tarball" "$RELEASE_BASE/$ASSET"
  gzip -t "$local_tarball"
fi

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
echo "→ extracting include/ (header-only; libs not needed on iOS)"
tar -xzf "$local_tarball" -C "$STAGE_DIR"

inc_dir="$(dirname "$(find "$STAGE_DIR" -path '*/include/boost/json.hpp' | head -1)")"
if [[ -z "$inc_dir" || ! -f "$inc_dir/json.hpp" ]]; then
  echo "ERROR: boost/json.hpp not found in $ASSET" >&2
  exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST/include"
mv "$inc_dir" "$DEST/include/"
rm -rf "$STAGE_DIR"

if ! verify_tree; then
  echo "ERROR: Boost headers incomplete at $DEST" >&2
  exit 1
fi

echo "✓ Boost ${BOOST_VERSION} headers installed → $DEST/include"
echo "  export NAVO_BOOST_ROOT=\"$DEST\""
