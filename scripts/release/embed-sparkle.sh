#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
contents="$1/Contents"
frameworks="$contents/Frameworks"
info="$contents/Info.plist"
test -f "$info"
# Xcode incremental builds reuse the .app from a previous distribution.
rm -rf "$frameworks/Sparkle.framework" "$frameworks/libNavoSparkle.dylib"
for key in SUFeedURL SUPublicEDKey SUEnableAutomaticChecks SUEnableInstallerLauncherService; do
  /usr/libexec/PlistBuddy -c "Delete :$key" "$info" 2>/dev/null || true
done
[[ "$2" == direct ]] || exit 0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
archive="${NAVO_SPARKLE_ARCHIVE:-$work/sparkle.tar.xz}"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --max-time 120 -o "$archive" \
    https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz
fi
echo "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  $archive" | shasum -a 256 -c -
tar -xf "$archive" -C "$work" Sparkle.framework LICENSE
ditto "$work/Sparkle.framework" "$frameworks/Sparkle.framework"
cp "$work/LICENSE" "$frameworks/Sparkle.framework/Resources/Sparkle-LICENSE.txt"
xcrun clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -dynamiclib \
    -F "$frameworks" -framework Foundation -framework Sparkle \
    -install_name @rpath/libNavoSparkle.dylib -Wl,-rpath,@loader_path \
    scripts/release/sparkle.m -o "$frameworks/libNavoSparkle.dylib"
public=$(sed -n "s/^const updatePublicKey = '\(.*\)';/\1/p" lib/update/update_key.dart)
[[ ${#public} == 44 ]]
plutil -insert SUPublicEDKey -string "$public" "$info"
plutil -insert SUFeedURL -string "https://github.com/NavoMessenger/Navo/releases/latest/download/appcast.xml" "$info"
plutil -insert SUEnableAutomaticChecks -bool NO "$info"
plutil -insert SUEnableInstallerLauncherService -bool YES "$info"
