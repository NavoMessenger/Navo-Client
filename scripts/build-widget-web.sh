#!/usr/bin/env bash
# Generated production assets come exclusively from the pinned official SDK.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$ROOT/.dart_tool/telegram-widget-sdk"
bash "$ROOT/scripts/prepare-widget-sdk.sh"
PIN="$(sed -n 's/^revision=//p' "$ROOT/native/widget/sdk.properties")"
[[ "$(git -C "$SDK" rev-parse HEAD)" == "$PIN" ]] || { echo 'Widget SDK pin mismatch' >&2; exit 1; }
cd "$ROOT"
npx --yes pnpm@12.10.1 --dir "$SDK" install --frozen-lockfile --ignore-scripts --filter @telegram/widget-sandbox...
"$SDK/packages/core/node_modules/.bin/vite" build --config native/widget/web/vite.config.mts
