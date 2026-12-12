#!/usr/bin/env bash
#
# Make a built Navo.app redistributable on machines without Homebrew/Xcode:
#   1. mdk: add versioned dylib names so @rpath/libass.9.dylib resolves in-bundle
#   2. Strip LC_RPATH entries that point at Homebrew /usr/local / CI / Xcode paths
#   3. Optionally re-sign nested code from the inside out (required after
#      install_name_tool), then sign the main app last
#
# Usage:
#   ./scripts/fix-macos-app-bundle.sh path/to/Navo.app
#   ./scripts/fix-macos-app-bundle.sh path/to/Navo.app --sign -          # ad-hoc
#   ./scripts/fix-macos-app-bundle.sh path/to/Navo.app --sign "Developer ID Application" \
#     --entitlements macos/Runner/DirectDistribution.entitlements --hardened-runtime
#
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 /path/to/Navo.app [--sign IDENTITY] [--entitlements FILE] [--hardened-runtime]" >&2
  exit 1
fi

APP="${1%/}"
shift || true
SIGN_IDENTITY=""
ENTITLEMENTS=""
HARDENED_RUNTIME=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --sign)
      SIGN_IDENTITY="${2:-}"
      shift 2 || true
      ;;
    --entitlements)
      ENTITLEMENTS="${2:-}"
      shift 2 || true
      ;;
    --hardened-runtime)
      HARDENED_RUNTIME=1
      shift
      ;;
    *)
      echo "Unknown arg: $1" >&2
      exit 1
      ;;
  esac
done

if [[ ! -d "$APP/Contents/MacOS" ]]; then
  echo "ERROR: not a macOS app bundle: $APP" >&2
  exit 1
fi

if [[ -n "$ENTITLEMENTS" && ! -f "$ENTITLEMENTS" ]]; then
  echo "ERROR: entitlements file not found: $ENTITLEMENTS" >&2
  exit 1
fi
if [[ "$HARDENED_RUNTIME" -eq 1 && "$SIGN_IDENTITY" == "-" ]]; then
  echo "ERROR: hardened runtime public signing requires Developer ID, not ad-hoc" >&2
  exit 1
fi

is_macho() {
  file -b "$1" 2>/dev/null | grep -q 'Mach-O'
}

list_rpaths() {
  otool -l "$1" 2>/dev/null | awk '
    /LC_RPATH/ { want=1; next }
    want && /path / {
      sub(/^.*path /, "");
      sub(/ \(offset.*$/, "");
      print;
      want=0
    }
  '
}

list_strong_dependencies() {
  otool -l "$1" 2>/dev/null | awk '
    /cmd LC_LOAD_DYLIB$/ || /cmd LC_REEXPORT_DYLIB$/ || /cmd LC_LOAD_UPWARD_DYLIB$/ {
      want=1;
      next;
    }
    want && /name / {
      sub(/^.*name /, "");
      sub(/ \(offset.*$/, "");
      print;
      want=0;
    }
  '
}

rpath_should_strip() {
  local rp="$1"
  case "$rp" in
    @rpath*|@executable_path*|@loader_path*|/usr/lib/swift*)
      return 1
      ;;
    *homebrew*|*Cellar*|/opt/*|/usr/local*|/Users/*|*PackageFrameworks*|*Xcode.app*|*runner/work*)
      return 0
      ;;
  esac
  return 1
}

strip_bad_rpaths() {
  local bin="$1"
  local rp
  # Fat binaries may duplicate the same rpath; delete until gone.
  while IFS= read -r rp; do
    [[ -z "$rp" ]] && continue
    if rpath_should_strip "$rp"; then
      local n
      for n in 1 2 3 4 5 6; do
        install_name_tool -delete_rpath "$rp" "$bin" 2>/dev/null || break
      done
      echo "  -rpath $rp  ($(basename "$bin"))"
    fi
  done < <(list_rpaths "$bin" | sort -u)
}

# --- mdk companion libs: dyld looks for libass.9.dylib / libdav1d.7.dylib ---
MDK_A="$APP/Contents/Frameworks/mdk.framework/Versions/A"
if [[ -d "$MDK_A" ]]; then
  echo "Fixing mdk companion library names in $MDK_A"
  (
    cd "$MDK_A"
    if [[ -f libass.dylib && ! -e libass.9.dylib ]]; then
      ln -sf libass.dylib libass.9.dylib
      echo "  symlink libass.9.dylib -> libass.dylib"
    fi
    if [[ -f libdav1d.dylib && ! -e libdav1d.7.dylib ]]; then
      ln -sf libdav1d.dylib libdav1d.7.dylib
      echo "  symlink libdav1d.7.dylib -> libdav1d.dylib"
    fi
  )
fi

echo "Stripping non-portable LC_RPATH entries..."
while IFS= read -r -d '' bin; do
  is_macho "$bin" || continue
  strip_bad_rpaths "$bin"
done < <(find "$APP" -type f -print0)

echo "Checking for hard Homebrew library deps..."
HARD_HITS=0
while IFS= read -r -d '' bin; do
  is_macho "$bin" || continue
  while IFS= read -r dep; do
    [[ -z "$dep" ]] && continue
    case "$dep" in
      /opt/homebrew/*|/usr/local/opt/*|/usr/local/Cellar/*|*Cellar/abseil*|*homebrew*)
        echo "ERROR: hard Homebrew dependency still present:" >&2
        echo "  $(echo "$bin" | sed "s|$APP/||") → $dep" >&2
        HARD_HITS=$((HARD_HITS + 1))
        ;;
    esac
  done < <(list_strong_dependencies "$bin")
done < <(find "$APP" -type f -print0)
if [[ "$HARD_HITS" -gt 0 ]]; then
  echo "ERROR: $HARD_HITS Homebrew hard deps. Rebuild with static WebRTC APM:" >&2
  echo "  ./scripts/build-webrtc-apm-macos.sh && ruby macos/add_desktop_sources.rb" >&2
  exit 1
fi
echo "  no hard Homebrew deps"

# Every non-system @rpath dependency must be present in Contents/Frameworks.
# A Debug app can otherwise appear healthy beside DerivedData because dyld
# finds CocoaPods products through an absolute build-directory LC_RPATH, then
# crash immediately after the bundle is copied to /Applications.
echo "Checking bundled @rpath dependencies..."
MISSING_RPATH_DEPS=0
while IFS= read -r -d '' bin; do
  is_macho "$bin" || continue
  while IFS= read -r dep; do
    [[ -z "$dep" ]] && continue
    case "$dep" in
      @rpath/*.framework/*)
        framework="${dep#@rpath/}"
        framework="${framework%%.framework/*}.framework"
        if [[ ! -d "$APP/Contents/Frameworks/$framework" ]]; then
          echo "ERROR: missing bundled framework for $(basename "$bin"): $framework" >&2
          MISSING_RPATH_DEPS=$((MISSING_RPATH_DEPS + 1))
        fi
        ;;
      @rpath/*.dylib)
        dylib="${dep#@rpath/}"
        # Swift runtime dylibs are supplied by macOS (or copied selectively by
        # swift-stdlib-tool). A copied compatibility shim may still refer to
        # libswiftCore through @rpath without requiring another app-bundled copy.
        [[ "$dylib" == libswift*.dylib ]] && continue
        if [[ ! -e "$APP/Contents/Frameworks/$dylib" &&
              ! -e "$(dirname "$bin")/$dylib" ]]; then
          echo "ERROR: missing bundled dylib for $(basename "$bin"): $dylib" >&2
          MISSING_RPATH_DEPS=$((MISSING_RPATH_DEPS + 1))
        fi
        ;;
    esac
  done < <(list_strong_dependencies "$bin")
done < <(find "$APP" -type f -print0)
if [[ "$MISSING_RPATH_DEPS" -gt 0 ]]; then
  echo "ERROR: $MISSING_RPATH_DEPS unresolved in-bundle @rpath dependencies" >&2
  exit 1
fi
echo "  all @rpath dependencies are bundled"

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Re-signing with identity: $SIGN_IDENTITY"
  if [[ "$HARDENED_RUNTIME" -eq 1 ]]; then
    SIGN_ARGS=(--force --timestamp --options runtime --sign "$SIGN_IDENTITY")

    echo "Signing Mach-O files from the inside out..."
    while IFS= read -r -d '' bin; do
      is_macho "$bin" || continue
      codesign "${SIGN_ARGS[@]}" "$bin"
    done < <(find "$APP/Contents" -type f -print0)

    echo "Signing nested bundles from the inside out..."
    while IFS= read -r bundle; do
      [[ -z "$bundle" ]] && continue
      codesign "${SIGN_ARGS[@]}" "$bundle"
    done < <(
      find "$APP/Contents" -type d \( \
        -name '*.framework' -o -name '*.xpc' -o -name '*.appex' -o -name '*.app' \
      \) -print | awk '{ print length($0), $0 }' | sort -rn | cut -d' ' -f2-
    )

    MAIN_ARGS=("${SIGN_ARGS[@]}")
    if [[ -n "$ENTITLEMENTS" ]]; then
      MAIN_ARGS+=(--entitlements "$ENTITLEMENTS")
    fi
    codesign "${MAIN_ARGS[@]}" "$APP"
  else
    # Keep the existing local-only ad-hoc workflow intact.
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
  fi
  codesign --verify --deep --strict --verbose=2 "$APP"

  echo "Verifying every signed Mach-O file..."
  while IFS= read -r -d '' bin; do
    is_macho "$bin" || continue
    codesign --verify --strict --verbose=2 "$bin"
  done < <(find "$APP/Contents" -type f -print0)
else
  echo "NOTE: binaries were modified; re-sign before distribution:"
  echo "  codesign --force --deep --sign - \"$APP\"   # ad-hoc"
  echo "  # or Developer ID Application for public DMGs"
fi

echo "OK: fixed $APP"
