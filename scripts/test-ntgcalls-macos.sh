#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_DIR="${1:-$REPO_ROOT/macos/Runner/ntgcalls/lib}"
LIB_DIR="$(cd "$LIB_DIR" && pwd)"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/navo-ntgcalls-test.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun clang++ -std=c++20 -fobjc-arc \
  "$REPO_ROOT/test/native/ntgcalls_presentation_lifecycle.mm" \
  -I"$REPO_ROOT/macos/Runner/ntgcalls/include" \
  -L"$LIB_DIR" -lntgcalls -framework Foundation \
  -Wl,-rpath,"$LIB_DIR" -o "$TEST_DIR/presentation-lifecycle"
"$TEST_DIR/presentation-lifecycle"
