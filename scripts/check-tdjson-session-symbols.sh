#!/bin/sh
#
# Validates that a tdjson binary / framework / xcframework exports Navo
# session-string backup symbols. Accepts:
#   - ios/.../tdjson.xcframework
#   - macos/tdjson/tdjson.framework
#   - a bare dylib / so / dll path
#
set -eu

TARGET="${1:-ios/tdjson/tdjson.xcframework}"

# On Windows (Git Bash), dumpbin is rarely on PATH — resolve via vswhere or
# common Visual Studio install layouts.
DUMPBIN_BIN=""
if command -v dumpbin >/dev/null 2>&1; then
  DUMPBIN_BIN="$(command -v dumpbin)"
fi
if [ -z "$DUMPBIN_BIN" ]; then
  for vswhere in \
    "/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" \
    "/c/Program Files/Microsoft Visual Studio/Installer/vswhere.exe"
  do
    if [ -x "$vswhere" ]; then
      DUMPBIN_BIN="$("$vswhere" -latest -products \* \
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 \
        -find '**/Hostx64/x64/dumpbin.exe' 2>/dev/null | head -n1 || true)"
      [ -n "$DUMPBIN_BIN" ] && break
    fi
  done
fi
if [ -z "$DUMPBIN_BIN" ]; then
  for candidate in \
    "/c/Program Files/Microsoft Visual Studio/18/"*/VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe \
    "/c/Program Files/Microsoft Visual Studio/2022/"*/VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe
  do
    if [ -f "$candidate" ]; then
      DUMPBIN_BIN="$candidate"
      break
    fi
  done
fi

if ! command -v nm >/dev/null 2>&1 && ! command -v llvm-nm >/dev/null 2>&1 && [ -z "$DUMPBIN_BIN" ]; then
  echo "error: nm (or llvm-nm / dumpbin) is required to validate tdjson session backup symbols" >&2
  exit 1
fi

NM_BIN="nm"
if ! command -v nm >/dev/null 2>&1; then
  if command -v llvm-nm >/dev/null 2>&1; then
    NM_BIN="llvm-nm"
  fi
fi

list_symbols() {
  binary="$1"
  case "$binary" in
    *.dll)
      if [ -n "$DUMPBIN_BIN" ]; then
        "$DUMPBIN_BIN" -EXPORTS "$binary" 2>/dev/null || true
      elif command -v llvm-nm >/dev/null 2>&1; then
        llvm-nm -g "$binary" 2>/dev/null || true
      else
        "$NM_BIN" -g "$binary" 2>/dev/null || true
      fi
      ;;
    *.so|*.so.*)
      # ELF shared libs (Android). macOS /usr/bin/nm -gU only understands Mach-O
      # and quietly returns empty — use dynamic symbol table instead.
      if command -v llvm-nm >/dev/null 2>&1; then
        llvm-nm -D "$binary" 2>/dev/null || nm -D "$binary" 2>/dev/null || true
      else
        nm -D "$binary" 2>/dev/null || "$NM_BIN" -D "$binary" 2>/dev/null || true
      fi
      ;;
    *)
      # Mach-O (iOS/macOS frameworks / dylibs)
      /usr/bin/nm -gU "$binary" 2>/dev/null || "$NM_BIN" -g "$binary" 2>/dev/null || true
      ;;
  esac
}

binaries=""
if [ -d "$TARGET" ]; then
  case "$TARGET" in
    *.xcframework|*/tdjson.xcframework)
      for binary in \
        "$TARGET/ios-arm64/tdjson.framework/tdjson" \
        "$TARGET/ios-arm64-simulator/tdjson.framework/tdjson" \
        "$TARGET/ios-x86_64-simulator/tdjson.framework/tdjson" \
        "$TARGET/ios-arm64_x86_64-simulator/tdjson.framework/tdjson" \
        "$TARGET/macos-arm64/tdjson.framework/tdjson" \
        "$TARGET/macos-arm64_x86_64/tdjson.framework/tdjson"
      do
        if [ -f "$binary" ]; then
          binaries="$binaries $binary"
        fi
      done
      ;;
    *.framework|*/tdjson.framework)
      if [ -f "$TARGET/tdjson" ]; then
        binaries="$TARGET/tdjson"
      elif [ -f "$TARGET/Versions/A/tdjson" ]; then
        binaries="$TARGET/Versions/A/tdjson"
      elif [ -f "$TARGET/Versions/Current/tdjson" ]; then
        binaries="$TARGET/Versions/Current/tdjson"
      fi
      ;;
    *)
      echo "error: unsupported directory target: $TARGET" >&2
      exit 1
      ;;
  esac
elif [ -f "$TARGET" ]; then
  binaries="$TARGET"
else
  echo "error: tdjson artifact not found: $TARGET" >&2
  exit 1
fi

found_binary=0
missing=0
for binary in $binaries; do
  if [ ! -f "$binary" ]; then
    continue
  fi
  found_binary=1
  symbols="$(list_symbols "$binary")"
  for symbol in \
    td_navo_export_session_string \
    td_navo_import_session_string \
    td_navo_last_error
  do
    # Apple nm prefixes with _; PE/COFF and ELF usually do not.
    if ! printf '%s\n' "$symbols" | grep -Eq "_?${symbol}"; then
      echo "error: $binary is missing $symbol" >&2
      missing=1
    fi
  done
done

if [ "$found_binary" -eq 0 ]; then
  echo "error: no tdjson binary found in $TARGET" >&2
  exit 1
fi

if [ "$missing" -ne 0 ]; then
  echo "error: tdjson artifact does not support Navo TDLib session string backup" >&2
  echo "error: rebuild with third_party/tdlib-patches/navo-session-backup.patch applied" >&2
  exit 1
fi

echo "✓ tdjson session string symbols available"
