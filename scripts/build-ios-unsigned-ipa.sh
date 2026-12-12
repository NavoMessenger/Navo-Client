#!/usr/bin/env bash
#
# Builds an UNSIGNED iOS Release IPA for sideloading tools (AltStore,
# Sideloadly, SideStore...). Users sign it with their own Apple ID.
#
# `flutter build ipa --no-codesign` only produces an xcarchive and skips the
# IPA export, so this script builds the unsigned .app and zips it into a
# standard Payload/Runner.app IPA.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "== Flutter unsigned release build =="
flutter build ios --release --no-codesign "$@"

APP_DIR="$REPO_ROOT/build/ios/iphoneos/Runner.app"
if [[ ! -d "$APP_DIR" ]]; then
  echo "error: expected app bundle at $APP_DIR" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP_DIR/Info.plist" 2>/dev/null || echo 0)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP_DIR/Info.plist" 2>/dev/null || echo 0)"

OUT_DIR="$REPO_ROOT/build/ios/ipa-unsigned"
mkdir -p "$OUT_DIR"
TMP="$(mktemp -d /tmp/navo-unsigned-ipa-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Payload"
cp -R "$APP_DIR" "$TMP/Payload/"

IPA="$OUT_DIR/Navo-$VERSION+$BUILD-unsigned.ipa"
(cd "$TMP" && zip -qr "$IPA" Payload)

echo "OK: $IPA"
