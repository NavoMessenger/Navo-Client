#!/usr/bin/env bash
# Build and export the App Store Connect IPA using CocoaPods.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Use Apple's rsync during export so extended attributes survive.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
options="${NAVO_IOS_EXPORT_OPTIONS:-ios/ExportOptions.app-store-connect.plist}"

xcodebuild -version
flutter config --no-enable-swift-package-manager
flutter pub get
(
  cd ios
  log="$(mktemp "${TMPDIR:-/tmp}/navo-pods.XXXXXXXX")"
  trap 'rm -f "$log"' EXIT
  for attempt in 1 2 3; do
    if pod install 2>&1 | tee "$log"; then
      break
    else
      status=$?
    fi
    # Retry transient downloads only, never configuration or signing errors.
    if [[ "$attempt" == 3 ]] || ! grep -Eiq 'Failed to connect to|Could not resolve host|Connection (timed out|reset)|Operation timed out|HTTP (502|503|504)|returned error: (502|503|504)' "$log"; then
      exit "$status"
    fi
    echo "CocoaPods download interrupted. Retrying after $((attempt * 10))s." >&2
    sleep "$((attempt * 10))"
  done
)

flutter build ipa --release --no-pub --export-options-plist="$options" "$@"

archive="$REPO_ROOT/build/ios/archive/Runner.xcarchive"
# Compare the archived binary and debug symbols from this build.
uuid() {
  /usr/bin/dwarfdump --uuid "$1" | awk '/^UUID: / { print $2, $3 }' | sort
}

shopt -s nullglob
for app in "$archive"/Products/Applications/*.app; do
  for binary in "$app"/Frameworks/tdjson.framework/tdjson "$app"/Frameworks/libtdjson.*.dylib; do
    [[ -f "$binary" ]] || continue
    for dsym in "$archive"/dSYMs/tdjson.framework.dSYM "$archive"/dSYMs/libtdjson.*.dylib.dSYM; do
      [[ -d "$dsym" ]] || continue
      binary_uuid="$(uuid "$binary")"
      if [[ -n "$binary_uuid" && "$binary_uuid" == "$(uuid "$dsym")" ]]; then
        ipas=("$REPO_ROOT"/build/ios/ipa/*.ipa)
        if [[ "${#ipas[@]}" -ne 1 || ! -s "${ipas[0]}" ]]; then
          echo 'error: Expected one exported IPA under build/ios/ipa' >&2
          exit 1
        fi
        # The Dart packager prefers this directory over Flutter's default IPA.
        rm -rf "$REPO_ROOT/build/ios/ipa-appstore"
        mv "$REPO_ROOT/build/ios/ipa" "$REPO_ROOT/build/ios/ipa-appstore"
        echo "Verified TDLib dSYM UUID: $binary_uuid"
        exit 0
      fi
    done
  done
done
echo 'error: Archived TDLib and its dSYM must have matching UUIDs' >&2
exit 1
