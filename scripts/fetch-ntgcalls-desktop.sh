#!/usr/bin/env bash
#
# Installs ntgcalls v2.2.5: patched macOS and Windows source builds.
#
# Usage:
#   ./scripts/fetch-ntgcalls-desktop.sh macos
#   ./scripts/fetch-ntgcalls-desktop.sh windows
#   ./scripts/fetch-ntgcalls-desktop.sh all
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fetch_one() {
  local platform="$1"
  if [[ "$platform" == macos ]]; then
    "$REPO_ROOT/scripts/build-ntgcalls-macos.sh"
    return
  fi
  if [[ "$platform" == windows ]]; then
    if command -v powershell.exe >/dev/null 2>&1; then
      powershell.exe -NoProfile -File "$REPO_ROOT/scripts/build-ntgcalls-windows.ps1"
    elif command -v pwsh >/dev/null 2>&1; then
      pwsh -NoProfile -File "$REPO_ROOT/scripts/build-ntgcalls-windows.ps1"
    else
      echo "ERROR: build patched Windows media in VS x64 Developer PowerShell using scripts/build-ntgcalls-windows.ps1" >&2
      exit 1
    fi
    return
  fi
  echo "ERROR: unknown platform $platform (macos|windows)" >&2
  exit 1
}

TARGETS=("${1:-all}")
if [[ "${TARGETS[0]}" == "all" ]]; then
  TARGETS=(macos windows)
fi
for t in "${TARGETS[@]}"; do
  fetch_one "$t"
done
