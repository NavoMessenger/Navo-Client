#!/usr/bin/env bash
#
# Ensures App Store archives include a dSYM bundle for the vendored TDLib
# framework. Release tdjson builds are often stripped, so dsymutil may warn
# about missing detailed debug symbols, but it still writes a dSYM with the
# UUID App Store validation requires for the embedded framework binary.
set -euo pipefail

if [[ "${EFFECTIVE_PLATFORM_NAME:-}" != "-iphoneos" ]]; then
  exit 0
fi

SRCROOT="${SRCROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../ios" && pwd)}"
TDJSON_BINARY="$SRCROOT/tdjson/tdjson.xcframework/ios-arm64/tdjson.framework/tdjson"
if [[ ! -f "$TDJSON_BINARY" ]]; then
  TDJSON_BINARY="$SRCROOT/tdjson/tdjson.xcframework/ios-arm64/libtdjson.1.8.65.dylib"
fi
DSYM_DIR="${DWARF_DSYM_FOLDER_PATH:-}"
DSYM_PATH="$DSYM_DIR/tdjson.framework.dSYM"

if [[ ! -f "$TDJSON_BINARY" ]]; then
  echo "error: missing $TDJSON_BINARY" >&2
  exit 1
fi

# 4.1.3's device framework embedded OpenSSL compiled for the build SDK,
# including RCpc atomics that trap on older iPhones. Do not archive it again.
if /usr/bin/dwarfdump --uuid "$TDJSON_BINARY" | grep -qi '37D289C8-F551-3653-B1A9-FF75E19AFE73'; then
  echo "error: incompatible tdjson/OpenSSL artifact; rebuild with scripts/build-tdjson-ios.sh" >&2
  exit 1
fi

if [[ -z "$DSYM_DIR" ]]; then
  echo "warning: DWARF_DSYM_FOLDER_PATH is empty; skipping tdjson dSYM packaging" >&2
  exit 0
fi

mkdir -p "$DSYM_DIR"
rm -rf "$DSYM_PATH"
/usr/bin/dsymutil "$TDJSON_BINARY" -o "$DSYM_PATH"

echo "Packaged $(/usr/bin/dwarfdump --uuid "$DSYM_PATH" | sed 's/^/tdjson dSYM: /')"
