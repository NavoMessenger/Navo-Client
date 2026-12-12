#!/usr/bin/env bash
# Optional dependency checkout in build cache; no parent gitlink is required.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$ROOT/.dart_tool/telegram-widget-sdk"
MANIFEST="$ROOT/native/widget/sdk.properties"
URL="$(sed -n 's/^repository=//p' "$MANIFEST")"
PIN="$(sed -n 's/^revision=//p' "$MANIFEST")"
[[ -n "$URL" && "$PIN" =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid Widget SDK source manifest' >&2; exit 1; }
mkdir -p "$ROOT/.dart_tool"
if [[ ! -e "$SDK/.git" ]]; then
  git clone --no-checkout "$URL" "$SDK"
fi
if ! git -C "$SDK" cat-file -e "$PIN^{commit}" 2>/dev/null; then
  git -C "$SDK" fetch --depth 1 origin "$PIN"
fi
if [[ ! -f "$SDK/Package.swift" || "$(git -C "$SDK" rev-parse HEAD 2>/dev/null || true)" != "$PIN" ]]; then
  git -C "$SDK" checkout --detach "$PIN"
fi
git -C "$SDK" submodule update --init --recursive --depth 1
[[ -f "$SDK/packages/ios/Sources/CQuickJS/quickjs/quickjs.c" ]] || { echo 'Widget SDK QuickJS sources are missing' >&2; exit 1; }
