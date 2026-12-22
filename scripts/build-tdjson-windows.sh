#!/usr/bin/env bash
#
# build-tdjson-windows.sh
#
# Builds a patched TDLib tdjson.dll for Windows and installs it next to the
# Flutter runner sources (windows/runner/tdjson.dll). Intended for Git Bash /
# MSYS2 / WSL with a Visual Studio + CMake toolchain, or a Windows-native
# environment that provides cmake + cl.exe on PATH.
#
# Requirements:
#   - cmake, git, gperf
#   - Visual Studio 2022/2026 (or Build Tools) with C++ workload
#   - OpenSSL (set OPENSSL_ROOT_DIR, or install via vcpkg)
#   - zlib (set ZLIB_ROOT, or place under .tdlib-build/zlib-windows)
#
# Usage:
#   OPENSSL_ROOT_DIR=C:/vcpkg/installed/x64-windows ./scripts/build-tdjson-windows.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${TD_BUILD_DIR:-$REPO_ROOT/.tdlib-build}"
OUT_DIR="$REPO_ROOT/windows/runner"
PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-session-backup.patch"
TD_REPO="${TD_REPO:-https://github.com/tdlib/td.git}"
TD_COMMIT="${TD_COMMIT:-03220f6b3043c6fd7785fbf0901d63f19ad19974}"

# MSBuild keeps idle worker processes (/nodeReuse) that lock .tdlib-build dirs on
# Windows; "rm: Device or resource busy" follows. Disable reuse for this script.
export MSBUILDDISABLENODEREUSE=1

# Best-effort: stop leftover MSBuild nodes so we can wipe the build tree.
stop_msbuild_nodes() {
  if command -v powershell.exe >/dev/null 2>&1; then
    powershell.exe -NoProfile -Command \
      "Get-Process MSBuild -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue" \
      >/dev/null 2>&1 || true
  elif command -v taskkill.exe >/dev/null 2>&1; then
    taskkill.exe /F /IM MSBuild.exe >/dev/null 2>&1 || true
  fi
}

# rm -rf with retries; on Windows busy dirs, rename aside then remove.
rm_rf_retry() {
  local path="$1"
  local i
  [[ -e "$path" ]] || return 0
  stop_msbuild_nodes
  for i in 1 2 3 4 5; do
    rm -rf "$path" 2>/dev/null && return 0
    sleep 1
    stop_msbuild_nodes
  done
  if [[ -e "$path" ]]; then
    local trash="${path}.old.$$"
    echo "WARN: could not delete $path (busy); renaming to $trash" >&2
    mv "$path" "$trash" || {
      echo "ERROR: cannot remove or rename $path — close IDE/antivirus locks or: taskkill /F /IM MSBuild.exe" >&2
      exit 1
    }
    rm -rf "$trash" 2>/dev/null || true
  fi
}

if [[ -z "${OPENSSL_ROOT_DIR:-}" ]]; then
  for candidate in \
    "$BUILD_DIR/openssl-windows" \
    "/c/vcpkg/installed/x64-windows" \
    "C:/vcpkg/installed/x64-windows" \
    "/usr/local/opt/openssl@3" \
    "/opt/homebrew/opt/openssl@3"
  do
    if [[ -d "$candidate/include" ]]; then
      OPENSSL_ROOT_DIR="$candidate"
      break
    fi
  done
fi
if [[ -z "${OPENSSL_ROOT_DIR:-}" || ! -d "$OPENSSL_ROOT_DIR" ]]; then
  echo "ERROR: set OPENSSL_ROOT_DIR to an OpenSSL install (include/ + lib/)." >&2
  echo "Hint: vcpkg install openssl:x64-windows" >&2
  exit 1
fi

if [[ -z "${ZLIB_ROOT:-}" ]]; then
  for candidate in \
    "$BUILD_DIR/zlib-windows" \
    "/c/vcpkg/installed/x64-windows" \
    "C:/vcpkg/installed/x64-windows"
  do
    if [[ -f "$candidate/include/zlib.h" ]]; then
      ZLIB_ROOT="$candidate"
      break
    fi
  done
fi
if [[ -z "${ZLIB_ROOT:-}" || ! -f "$ZLIB_ROOT/include/zlib.h" ]]; then
  echo "ERROR: set ZLIB_ROOT to a zlib install (include/zlib.h + lib/)." >&2
  echo "Hint: build zlib into .tdlib-build/zlib-windows or vcpkg install zlib:x64-windows" >&2
  exit 1
fi
ZLIB_INCLUDE_DIR="${ZLIB_INCLUDE_DIR:-$ZLIB_ROOT/include}"
if [[ -z "${ZLIB_LIBRARY:-}" ]]; then
  for candidate in \
    "$ZLIB_ROOT/lib/zlib.lib" \
    "$ZLIB_ROOT/lib/libz.lib" \
    "$ZLIB_ROOT/lib/zlibstatic.lib" \
    "$ZLIB_ROOT/lib/zdll.lib" \
    "$ZLIB_ROOT/lib/libz.a"
  do
    if [[ -f "$candidate" ]]; then
      ZLIB_LIBRARY="$candidate"
      break
    fi
  done
fi
if [[ -z "${ZLIB_LIBRARY:-}" || ! -f "$ZLIB_LIBRARY" ]]; then
  echo "ERROR: could not find zlib library under $ZLIB_ROOT/lib" >&2
  exit 1
fi

# Git Bash often inherits a stale Windows PATH (e.g. terminal opened before
# CMake/gperf were installed). Prepend common install locations.
# Prefer Visual Studio's bundled CMake: Kitware 3.31 only lists VS 2022 and
# cannot drive a VS 2026-only machine ("could not find any instance of Visual Studio").
#
# Important: never put raw Windows paths (C:\...) into PATH — the drive colon
# splits PATH entries in bash. Convert with cygpath -u first.
win_to_unix_path() {
  local p="$1"
  [[ -z "$p" ]] && return 0
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$p"
  else
    # C:\foo\bar or C:/foo/bar -> /c/foo/bar
    echo "$p" | sed -E 's#\\#/#g; s#^([A-Za-z]):#/\L\1#'
  fi
}

case "$(uname -s 2>/dev/null || echo unknown)" in
  MINGW*|MSYS*|CYGWIN*)
    for bindir in \
      "/c/Program Files/CMake/bin" \
      "/c/Program Files (x86)/CMake/bin" \
      "/c/Program Files/Git/cmd" \
      "/c/Program Files/Git/bin"
    do
      if [[ -d "$bindir" ]]; then
        PATH="$bindir:$PATH"
      fi
    done

    # Prefer known VS-bundled CMake locations (Unix paths only).
    for vs_cmake_bin in \
      "/c/Program Files/Microsoft Visual Studio/18/Community/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/18/Professional/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/18/Enterprise/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/18/BuildTools/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/2022/Community/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/2022/Professional/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/2022/Enterprise/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin" \
      "/c/Program Files/Microsoft Visual Studio/2022/BuildTools/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin"
    do
      if [[ -f "$vs_cmake_bin/cmake.exe" ]]; then
        PATH="$vs_cmake_bin:$PATH"
        break
      fi
    done

    # If none of the hard-coded paths matched, ask vswhere and convert to Unix.
    if ! command -v cmake >/dev/null 2>&1 || ! cmake --help 2>/dev/null | grep -q 'Visual Studio 18 2026'; then
      vswhere="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
      if [[ -f "$vswhere" ]]; then
        vs_root_win="$("$vswhere" -latest -products '*' -property installationPath 2>/dev/null | tr -d '\r' | head -n1 || true)"
        if [[ -n "$vs_root_win" ]]; then
          vs_root="$(win_to_unix_path "$vs_root_win")"
          vs_cmake_bin="$vs_root/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin"
          if [[ -f "$vs_cmake_bin/cmake.exe" ]]; then
            PATH="$vs_cmake_bin:$PATH"
          fi
        fi
      fi
    fi

    # winget gperf lives under a versioned LocalAppData path.
    if ! command -v gperf >/dev/null 2>&1; then
      gperf_hit="$(ls -1d /c/Users/*/AppData/Local/Microsoft/WinGet/Packages/oss-winget.gperf_*/gperf.exe 2>/dev/null | head -n1 || true)"
      if [[ -n "$gperf_hit" ]]; then
        PATH="$(dirname "$gperf_hit"):$PATH"
      fi
    fi
    export PATH
    ;;
esac

for cmd in cmake git; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: $cmd is required" >&2
    exit 1
  fi
done
if [[ ! -f "$PATCH" ]]; then
  echo "ERROR: missing patch $PATCH" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR"
TD_SRC="$BUILD_DIR/td"
bash "$REPO_ROOT/scripts/prepare-tdlib.sh" "$TD_SRC" "$TD_REPO" "$TD_COMMIT"

echo "Applying Navo session-backup patch..."
if git -C "$TD_SRC" apply --unidiff-zero --check "$PATCH"; then
  git -C "$TD_SRC" apply --unidiff-zero "$PATCH"
elif git -C "$TD_SRC" apply --unidiff-zero --reverse --check "$PATCH"; then
  echo "Patch already applied"
else
  echo "ERROR: failed to apply $PATCH" >&2
  exit 1
fi

JOIN_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-join-by-request-guard-bot.patch"
if [[ -f "$JOIN_PATCH" ]]; then
  echo "Applying Navo join-by-request guard-bot patch..."
  if git -C "$TD_SRC" apply --check "$JOIN_PATCH"; then
    git -C "$TD_SRC" apply "$JOIN_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$JOIN_PATCH"; then
    echo "Join-by-request patch already applied"
  else
    echo "ERROR: failed to apply $JOIN_PATCH" >&2
    exit 1
  fi
fi

IV_NOISE_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-silence-album-iv-noise.patch"
if [[ -f "$IV_NOISE_PATCH" ]]; then
  echo "Applying Navo silence album Instant View noise patch..."
  if git -C "$TD_SRC" apply --check "$IV_NOISE_PATCH"; then
    git -C "$TD_SRC" apply "$IV_NOISE_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$IV_NOISE_PATCH"; then
    echo "Album IV noise patch already applied"
  else
    echo "ERROR: failed to apply $IV_NOISE_PATCH" >&2
    exit 1
  fi
fi

OLDER_HISTORY_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-force-server-older-history.patch"
if [[ -f "$OLDER_HISTORY_PATCH" ]]; then
  echo "Applying Navo force-server-older-history patch..."
  if git -C "$TD_SRC" apply --check "$OLDER_HISTORY_PATCH"; then
    git -C "$TD_SRC" apply "$OLDER_HISTORY_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$OLDER_HISTORY_PATCH"; then
    echo "Force-server-older-history patch already applied"
  else
     echo "ERROR: failed to apply $OLDER_HISTORY_PATCH" >&2
     exit 1
   fi
 fi

TON_REVENUE_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-bot-ton-revenue.patch"
if [[ -f "$TON_REVENUE_PATCH" ]]; then
  echo "Applying Navo bot TON revenue patch..."
  if git -C "$TD_SRC" apply --check "$TON_REVENUE_PATCH"; then
    git -C "$TD_SRC" apply "$TON_REVENUE_PATCH"
  elif git -C "$TD_SRC" apply --reverse --check "$TON_REVENUE_PATCH"; then
    echo "Bot TON revenue patch already applied"
  else
    echo "ERROR: failed to apply $TON_REVENUE_PATCH" >&2
    exit 1
  fi
fi

# Reuse TDLib's multi-client scheduler without merging account state.
SCHEDULER_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-shared-client-scheduler.patch"
git -C "$TD_SRC" apply --check "$SCHEDULER_PATCH"
git -C "$TD_SRC" apply "$SCHEDULER_PATCH"

# Let clients check the server flags before presenting giveaway purchases.
GIVEAWAY_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-giveaway-config.patch"
git -C "$TD_SRC" apply --check "$GIVEAWAY_PATCH"
git -C "$TD_SRC" apply "$GIVEAWAY_PATCH"

LIVE_LOCATION_PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-live-location-no-replay.patch"
git -C "$TD_SRC" apply --check "$LIVE_LOCATION_PATCH"
git -C "$TD_SRC" apply "$LIVE_LOCATION_PATCH"

OUT="$BUILD_DIR/build-windows"
rm_rf_retry "$OUT"
if [[ -z "${CMAKE_GENERATOR:-}" ]]; then
  cmake_help="$(cmake --help 2>/dev/null || true)"
  if grep -q 'Visual Studio 18 2026' <<<"$cmake_help"; then
    GENERATOR="Visual Studio 18 2026"
  elif grep -q 'Visual Studio 17 2022' <<<"$cmake_help"; then
    GENERATOR="Visual Studio 17 2022"
  else
    echo "ERROR: cmake has no Visual Studio 2022/2026 generator. Install VS C++ tools or a newer CMake." >&2
    echo "cmake: $(command -v cmake 2>/dev/null || echo missing)" >&2
    exit 1
  fi
else
  GENERATOR="$CMAKE_GENERATOR"
fi
ARCH="${CMAKE_ARCH:-x64}"

echo "Using $(cmake --version | head -n1) ($(command -v cmake))"
echo "CMake generator: $GENERATOR -A $ARCH"
echo "Configuring Windows tdjson (OpenSSL: $OPENSSL_ROOT_DIR, zlib: $ZLIB_ROOT)..."
cmake -S "$TD_SRC" -B "$OUT" \
  -G "$GENERATOR" -A "$ARCH" \
  -DCMAKE_BUILD_TYPE=Release \
  -DTD_ENABLE_LTO="${TD_ENABLE_LTO:-OFF}" \
  -DOPENSSL_ROOT_DIR="$OPENSSL_ROOT_DIR" \
  -DOPENSSL_INCLUDE_DIR="$OPENSSL_ROOT_DIR/include" \
  -DZLIB_ROOT="$ZLIB_ROOT" \
  -DZLIB_INCLUDE_DIR="$ZLIB_INCLUDE_DIR" \
  -DZLIB_LIBRARY="$ZLIB_LIBRARY"

echo "Building tdjson..."
cmake --build "$OUT" --config Release --target tdjson -j"${TD_BUILD_JOBS:-2}"

DLL=""
for candidate in \
  "$OUT/Release/tdjson.dll" \
  "$OUT/tdjson.dll" \
  "$OUT/Release/libtdjson.dll"
do
  if [[ -f "$candidate" ]]; then
    DLL="$candidate"
    break
  fi
done
if [[ -z "$DLL" ]]; then
  echo "ERROR: tdjson.dll not found under $OUT" >&2
  find "$OUT" -name '*tdjson*.dll' 2>/dev/null || true
  exit 1
fi

mkdir -p "$OUT_DIR"
cp "$DLL" "$OUT_DIR/tdjson.dll"
# Copy companion import lib / OpenSSL DLLs when present.
for companion in tdjson.lib tdjson.exp; do
  for dir in "$(dirname "$DLL")" "$OUT/Release" "$OUT"; do
    if [[ -f "$dir/$companion" ]]; then
      cp "$dir/$companion" "$OUT_DIR/$companion"
    fi
  done
done
for ssl_dll in libcrypto-4-x64.dll libssl-4-x64.dll libcrypto-3-x64.dll libssl-3-x64.dll libcrypto-1_1-x64.dll libssl-1_1-x64.dll zlib1.dll zlib.dll libz.dll; do
  for dir in "$OPENSSL_ROOT_DIR/bin" "$OPENSSL_ROOT_DIR/lib" "$ZLIB_ROOT/bin" "$ZLIB_ROOT/lib" "$(dirname "$DLL")"; do
    if [[ -f "$dir/$ssl_dll" ]]; then
      cp "$dir/$ssl_dll" "$OUT_DIR/$ssl_dll"
    fi
  done
done

"$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$OUT_DIR/tdjson.dll"

bash "$REPO_ROOT/scripts/write-tdlib-provenance.sh" \
  windows "$OUT_DIR/tdjson.dll" "$OUT_DIR/tdjson-provenance.txt"

echo "Done: $OUT_DIR/tdjson.dll"
echo "Then: flutter run -d windows"
