#!/usr/bin/env bash
# Install the distribution identity for the remaining steps of this hosted job.
set -euo pipefail

: "${APPLE_CERTIFICATE_B64:?Missing Apple signing certificate}"
: "${APPLE_CERTIFICATE_PASSWORD:?Missing Apple signing certificate password}"
umask 077
certificate="$(mktemp "$RUNNER_TEMP/navo-certificate.XXXXXX")"
trap 'rm -f "$certificate"' EXIT
printf '%s' "$APPLE_CERTIFICATE_B64" | base64 -D > "$certificate"

keychain="$RUNNER_TEMP/navo-release.keychain-db"
password="$(openssl rand -hex 32)"
printf '::add-mask::%s\n' "$password"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$certificate" -f pkcs12 -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain"
security list-keychains -d user -s "$keychain"
security default-keychain -d user -s "$keychain"
security find-identity -v -p codesigning "$keychain" | grep -F "$1"
