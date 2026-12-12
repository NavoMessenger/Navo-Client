#!/usr/bin/env bash
# Reject direct pushes of full development branches to the build repository.
set -euo pipefail

build_remote=navo-test
build_url="$(git remote get-url --push "$build_remote" 2>/dev/null || true)"
if [[ "$1" != "$build_remote" && ( -z "$build_url" || "$2" != "$build_url" ) ]]; then
  exit 0
fi
root="$(git rev-parse --show-toplevel)"
exec python3 "$root/scripts/export-public-build.py" --verify-push
