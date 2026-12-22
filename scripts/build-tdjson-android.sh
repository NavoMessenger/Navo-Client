#!/usr/bin/env bash
#
# build-tdjson-android.sh
#
# Cross-compiles a patched TDLib `tdjson` shared library for Android and
# installs per-ABI .so files into android/app/src/main/jniLibs/. The Dart FFI
# layer resolves symbols via DynamicLibrary.open('libtdjson.so').
#
# Requirements:
#   - Android NDK (set ANDROID_NDK_HOME, or auto-detected under
#     $ANDROID_HOME/ndk/<version>)
#   - cmake, git, gperf
#   - Cross-built OpenSSL per ABI under .tdlib-build/openssl/<abi>
#     (run scripts/build-openssl-android.sh first), or OPENSSL_ROOT_DIR
#
# Usage:
#   ./scripts/build-tdjson-android.sh [abi ...]
#   (default ABIs: arm64-v8a armeabi-v7a x86_64)
#   Set TD_ENABLE_LTO=OFF for a faster (larger) build.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$REPO_ROOT/.tdlib-build"
JNI_DIR="$REPO_ROOT/android/app/src/main/jniLibs"
PATCH="$REPO_ROOT/third_party/tdlib-patches/navo-session-backup.patch"
TD_REPO="${TD_REPO:-https://github.com/tdlib/td.git}"
TD_COMMIT="${TD_COMMIT:-03220f6b3043c6fd7785fbf0901d63f19ad19974}"

if [[ "$#" -gt 0 ]]; then
  ABIS=("$@")
else
  ABIS=(arm64-v8a armeabi-v7a x86_64)
fi

for cmd in cmake git gperf; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: $cmd is required" >&2
    exit 1
  fi
done
if [[ ! -f "$PATCH" ]]; then
  echo "ERROR: missing patch $PATCH" >&2
  exit 1
fi

: "${ANDROID_NDK_HOME:=}"
if [[ -z "$ANDROID_NDK_HOME" ]]; then
  SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  if [[ -d "$SDK/ndk" ]]; then
    ANDROID_NDK_HOME="$SDK/ndk/$(ls "$SDK/ndk" | sort -V | tail -1)"
  fi
fi
if [[ ! -d "$ANDROID_NDK_HOME" ]]; then
  echo "ERROR: Android NDK not found. Install it and set ANDROID_NDK_HOME." >&2
  exit 1
fi
echo "NDK: $ANDROID_NDK_HOME"

mkdir -p "$BUILD_DIR"
td_cache() {
  local abi="$2"
  ANDROID_NDK_HOME="$ANDROID_NDK_HOME" python3 "$REPO_ROOT/scripts/tdlib-cache.py" "$1" \
    "android-$abi" "$BUILD_DIR" "${OPENSSL_ROOT_DIR:-$BUILD_DIR/openssl/$abi}" "$TD_COMMIT" \
    "$JNI_DIR/$abi/libtdjson.so" "$REPO_ROOT/android/tdjson/provenance-$abi.txt"
}
pending=()
for abi in "${ABIS[@]}"; do
  if td_cache check "$abi"; then
    "$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$JNI_DIR/$abi/libtdjson.so"
    echo "Reusing verified TDLib for $abi"
  else
    pending+=("$abi")
  fi
done
if (( ${#pending[@]} == 0 )); then exit 0; fi
ABIS=("${pending[@]}")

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

# Resolve host OpenSSL for prepare_cross_compiling (Ubuntu CI + macOS Homebrew).
HOST_OPENSSL="${HOST_OPENSSL_ROOT_DIR:-}"
if [[ -z "$HOST_OPENSSL" ]]; then
  for candidate in \
    /usr \
    /opt/homebrew/opt/openssl@3 \
    /usr/local/opt/openssl@3
  do
    if [[ -f "$candidate/include/openssl/ssl.h" ]] || [[ -d "$candidate/include/openssl" ]]; then
      HOST_OPENSSL="$candidate"
      break
    fi
  done
fi
if [[ -z "$HOST_OPENSSL" ]]; then
  echo "ERROR: host OpenSSL not found. Set HOST_OPENSSL_ROOT_DIR." >&2
  exit 1
fi

# TDLib generates some sources (e.g. mime_type_to_extension.cpp) with host tools
# at build time; cross-compiling needs them pre-generated.
echo "Preparing cross-compiling (host source generation)..."
rm -rf "$BUILD_DIR/build-native"
cmake -S "$TD_SRC" -B "$BUILD_DIR/build-native" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="${HOST_C_COMPILER:-$(command -v clang || command -v gcc)}" \
  -DCMAKE_CXX_COMPILER="${HOST_CXX_COMPILER:-$(command -v clang++ || command -v g++)}" \
  -DOPENSSL_ROOT_DIR="$HOST_OPENSSL"
cmake --build "$BUILD_DIR/build-native" --target prepare_cross_compiling \
  -j"$(getconf _NPROCESSORS_ONLN)"

for ABI in "${ABIS[@]}"; do
  echo "Building tdjson for ${ABI}..."
  OUT="$BUILD_DIR/build-android-${ABI}"
  OSSL="${OPENSSL_ROOT_DIR:-$BUILD_DIR/openssl/${ABI}}"
  if [[ ! -f "$OSSL/lib/libssl.a" || ! -f "$OSSL/lib/libcrypto.a" ]]; then
    echo "ERROR: missing OpenSSL for $ABI at $OSSL" >&2
    echo "Hint: ./scripts/build-openssl-android.sh $ABI" >&2
    exit 1
  fi
  # The Android toolchain restricts find_* to the NDK sysroot, so OPENSSL_ROOT_DIR
  # alone isn't enough — point CMake straight at the static libs/headers and let
  # it search outside the find-root.
  rm -rf "$OUT"
  cmake -S "$TD_SRC" -B "$OUT" \
    -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI="${ABI}" \
    -DANDROID_PLATFORM=android-24 \
    -DCMAKE_BUILD_TYPE=Release \
    -DTD_ENABLE_LTO="${TD_ENABLE_LTO:-ON}" \
    -DOPENSSL_ROOT_DIR="$OSSL" \
    -DOPENSSL_INCLUDE_DIR="$OSSL/include" \
    -DOPENSSL_CRYPTO_LIBRARY="$OSSL/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$OSSL/lib/libssl.a" \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
  cmake --build "$OUT" --target tdjson -j"$(getconf _NPROCESSORS_ONLN)"

  mkdir -p "$JNI_DIR/${ABI}"
  cp "$OUT/libtdjson.so" "$JNI_DIR/${ABI}/libtdjson.so"
  # Strip symbols/debug info (an unstripped tdjson is ~500MB; stripped ~37MB).
  # --strip-unneeded keeps the exported td_json_client_* dynamic symbols.
  STRIP="$(ls "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin/llvm-strip | head -1)"
  "$STRIP" --strip-unneeded "$JNI_DIR/${ABI}/libtdjson.so"
  echo "  OK: $JNI_DIR/${ABI}/libtdjson.so ($(du -h "$JNI_DIR/${ABI}/libtdjson.so" | cut -f1))"
  "$REPO_ROOT/scripts/check-tdjson-session-symbols.sh" "$JNI_DIR/${ABI}/libtdjson.so"
  "$REPO_ROOT/scripts/write-tdlib-provenance.sh" "android-${ABI}" \
    "$JNI_DIR/${ABI}/libtdjson.so" "$REPO_ROOT/android/tdjson/provenance-${ABI}.txt"
  td_cache save "$ABI" || true
done

echo "Done. Run: flutter run"
