#!/usr/bin/env bash
# Package UUID-matching dSYMs for prebuilt macOS binaries that do not ship
# their own symbol bundles. The generated bundles carry the exact binary UUIDs
# App Store Connect requests; detailed symbols still depend on the vendor.
set -euo pipefail

if [[ "${PLATFORM_NAME:-}" != "macosx" || "${CONFIGURATION:-}" != "Release" ]]; then
  exit 0
fi

DSYM_DIR="${DWARF_DSYM_FOLDER_PATH:-}"
APP_PATH="${TARGET_BUILD_DIR:-}/${WRAPPER_NAME:-}"
FRAMEWORKS_DIR="$APP_PATH/Contents/Frameworks"

if [[ -z "$DSYM_DIR" || ! -d "$FRAMEWORKS_DIR" ]]; then
  echo "warning: macOS app or dSYM output directory is unavailable; skipping vendored dSYMs" >&2
  exit 0
fi

mkdir -p "$DSYM_DIR"

package_dsym() {
  local binary="$1"
  local bundle_name="$2"
  local output="$DSYM_DIR/$bundle_name.dSYM"

  [[ -f "$binary" ]] || return 0
  /usr/bin/dsymutil "$binary" -o "$output"

  local binary_uuids dsym_uuids
  binary_uuids="$(/usr/bin/dwarfdump --uuid "$binary" | awk '{print $2}' | sort)"
  dsym_uuids="$(/usr/bin/dwarfdump --uuid "$output" | awk '{print $2}' | sort)"
  if [[ "$binary_uuids" != "$dsym_uuids" ]]; then
    echo "error: dSYM UUID mismatch for $binary" >&2
    exit 1
  fi
  echo "Packaged $bundle_name.dSYM ($binary_uuids)"
}

package_dsym "$FRAMEWORKS_DIR/libntgcalls.dylib" "libntgcalls.dylib"
package_dsym "$FRAMEWORKS_DIR/tdjson.framework/Versions/A/tdjson" "tdjson.framework"
package_dsym "$FRAMEWORKS_DIR/mdk.framework/Versions/A/libass.dylib" "libass.dylib"
package_dsym "$FRAMEWORKS_DIR/mdk.framework/Versions/A/libdav1d.dylib" "libdav1d.dylib"
package_dsym "$FRAMEWORKS_DIR/mdk.framework/Versions/A/libffmpeg.9.dylib" "libffmpeg.9.dylib"
package_dsym "$FRAMEWORKS_DIR/mdk.framework/Versions/A/libmdk-braw.dylib" "libmdk-braw.dylib"
package_dsym "$FRAMEWORKS_DIR/mdk.framework/Versions/A/libmdk-r3d.dylib" "libmdk-r3d.dylib"
