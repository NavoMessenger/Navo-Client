#!/usr/bin/env bash
set -euo pipefail

platform="${1:?Missing App Store platform}"
shift
if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo 'Expected exactly one App Store package.' >&2
  exit 1
fi
: "${APP_STORE_CONNECT_KEY_B64:?Missing App Store Connect API private key}"
: "${APP_STORE_CONNECT_KEY_ID:?Missing App Store Connect API key ID}"
: "${APP_STORE_CONNECT_ISSUER_ID:?Missing App Store Connect API issuer ID}"

umask 077
key=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/navo-asc-key.XXXXXX")
trap 'rm -f "$key"' EXIT
printf '%s' "$APP_STORE_CONNECT_KEY_B64" | base64 -D > "$key"
xcrun altool --upload-app --type "$platform" --file "$1" \
  --apiKey "$APP_STORE_CONNECT_KEY_ID" --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID" \
  --p8-file-path "$key"
