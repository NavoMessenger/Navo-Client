#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/build/native-tests"
xcrun clang++ -std=c++17 -fobjc-arc -mmacosx-version-min=12.3 \
  "$ROOT/test/native/desktop_capture_lifecycle_macos.mm" \
  "$ROOT/macos/Runner/DesktopCameraCapture.mm" \
  "$ROOT/macos/Runner/DesktopScreenCapture.mm" \
  -framework Foundation -framework AppKit -framework AVFoundation \
  -framework CoreMedia -framework CoreVideo -framework CoreGraphics \
  -framework ScreenCaptureKit \
  -o "$ROOT/build/native-tests/desktop_capture_lifecycle_macos"
"$ROOT/build/native-tests/desktop_capture_lifecycle_macos"
