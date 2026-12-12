#!/bin/sh
set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "usage: $0 <ios|macos> <path-to-app> [development|production]" >&2
  exit 64
fi

platform="$1"
app_path="$2"
expected_environment="${3:-production}"

case "$platform" in
  ios) entitlement_key="aps-environment" ;;
  macos) entitlement_key="com.apple.developer.aps-environment" ;;
  *) echo "unsupported platform: $platform" >&2; exit 64 ;;
esac

if [ ! -d "$app_path" ]; then
  echo "app bundle not found: $app_path" >&2
  exit 66
fi

entitlements_file="$(mktemp -t navo-push-entitlements.XXXXXX)"
trap 'rm -f "$entitlements_file"' EXIT HUP INT TERM

if ! codesign -d --entitlements :- "$app_path" >"$entitlements_file" 2>/dev/null; then
  echo "unable to read signed entitlements: $app_path" >&2
  exit 65
fi

bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist" 2>/dev/null || true)"
if [ "$platform" = "ios" ]; then
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist" 2>/dev/null || true)"
fi
if [ "$bundle_id" != "im.navo.app" ]; then
  echo "unexpected bundle id: ${bundle_id:-missing}" >&2
  exit 65
fi

actual_environment="$(/usr/libexec/PlistBuddy -c "Print :$entitlement_key" "$entitlements_file" 2>/dev/null || true)"
if [ "$actual_environment" != "$expected_environment" ]; then
  echo "$platform push entitlement mismatch: expected=$expected_environment actual=${actual_environment:-missing}" >&2
  exit 65
fi

echo "$platform push entitlement verified: environment=$actual_environment bundle_id=$bundle_id"
