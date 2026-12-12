#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -ne 3 ]]; then
  printf 'usage: %s <platform> <binary> <output>\n' "$0" >&2
  exit 64
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PLATFORM="$1"
BINARY="$2"
OUTPUT="$3"
MANIFEST="$REPO_ROOT/third_party/tdlib-patches/production-manifest.txt"

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

[[ -f "$BINARY" ]] || { printf 'missing TDLib binary: %s\n' "$BINARY" >&2; exit 1; }
[[ -f "$MANIFEST" ]] || { printf 'missing production manifest\n' >&2; exit 1; }

TD_COMMIT="$(awk '$1 == "tdlib_commit" { print $2; exit }' "$MANIFEST")"
PATCH_LINES=""
FINGERPRINT_LINES=""
while IFS= read -r patch_name; do
  [[ -n "$patch_name" ]] || continue
  patch_path="$REPO_ROOT/third_party/tdlib-patches/$patch_name"
  [[ -f "$patch_path" ]] || { printf 'missing patch: %s\n' "$patch_name" >&2; exit 1; }
  patch_hash="$(sha256_file "$patch_path")"
  PATCH_LINES+="patch $patch_name $patch_hash"$'\n'
  FINGERPRINT_LINES+="$patch_name $patch_hash"$'\n'
done < <(awk '$1 == "patch" { print $2 }' "$MANIFEST")
PATCH_FINGERPRINT="$(printf '%s' "$FINGERPRINT_LINES" | sha256_file -)"
BINARY_HASH="$(sha256_file "$BINARY")"

mkdir -p "$(dirname "$OUTPUT")"
TMP_OUTPUT="$OUTPUT.tmp.$$"
{
  printf 'format 1\n'
  printf 'platform %s\n' "$PLATFORM"
  printf 'tdlib_commit %s\n' "$TD_COMMIT"
  printf 'patch_fingerprint %s\n' "$PATCH_FINGERPRINT"
  printf '%s' "$PATCH_LINES"
  printf 'binary_sha256 %s\n' "$BINARY_HASH"
} >"$TMP_OUTPUT"
mv "$TMP_OUTPUT" "$OUTPUT"
printf 'provenance=%s\n' "$OUTPUT"
