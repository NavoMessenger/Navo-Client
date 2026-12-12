#!/usr/bin/env bash
#
# Build PulseAudio's webrtc-audio-processing (AEC3) for macOS and install into
# macos/Runner/webrtc-apm/ for DesktopWebRtcAec, including vendored abseil
# static libraries (no Homebrew runtime dependency).
#
# Prerequisites: meson, ninja (brew install meson ninja)
# Homebrew abseil is NOT required — this script forces the meson wrap subproject.
#
# Usage:
#   ./scripts/build-webrtc-apm-macos.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${WEBRTC_APM_SRC:-$REPO_ROOT/.tdlib-build/webrtc-audio-processing}"
BUILD="$SRC/build-macos"
DEST="$REPO_ROOT/macos/Runner/webrtc-apm"
MIN_MACOS_VERSION="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

# Coarse abseil archives produced by the meson wrap (same set as Windows).
ABSL_LIBS=(
  libabsl_base.a
  libabsl_flags.a
  libabsl_container.a
  libabsl_debugging.a
  libabsl_strings.a
  libabsl_crc.a
  libabsl_numeric.a
  libabsl_profiling.a
  libabsl_hash.a
  libabsl_synchronization.a
  libabsl_time.a
  libabsl_types.a
)

# Force wrap even when Homebrew abseil is visible via pkg-config.
FORCE_FALLBACK=(
  --force-fallback-for=absl_base,absl_flags,absl_strings,absl_numeric,absl_synchronization,absl_bad_optional_access
)

if ! command -v meson >/dev/null || ! command -v ninja >/dev/null; then
  echo "ERROR: install meson and ninja (brew install meson ninja)" >&2
  exit 1
fi

if [[ ! -d "$SRC/.git" ]]; then
  mkdir -p "$(dirname "$SRC")"
  git clone --depth 1 https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing.git "$SRC"
fi

meson setup "$BUILD" "$SRC" \
  -Dprefix="$DEST" \
  -Ddefault_library=static \
  -Dcpp_std=c++17 \
  -Dc_args="-mmacosx-version-min=$MIN_MACOS_VERSION" \
  -Dcpp_args="-mmacosx-version-min=$MIN_MACOS_VERSION" \
  "${FORCE_FALLBACK[@]}" \
  --wipe 2>/dev/null || meson setup "$BUILD" "$SRC" \
  -Dprefix="$DEST" \
  -Ddefault_library=static \
  -Dcpp_std=c++17 \
  -Dc_args="-mmacosx-version-min=$MIN_MACOS_VERSION" \
  -Dcpp_args="-mmacosx-version-min=$MIN_MACOS_VERSION" \
  "${FORCE_FALLBACK[@]}"

ninja -C "$BUILD" webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a

ABSEIL_BUILD="$(find "$BUILD/subprojects" -maxdepth 1 -type d -name 'abseil-cpp-*' | head -1)"
if [[ -z "$ABSEIL_BUILD" || ! -d "$ABSEIL_BUILD" ]]; then
  echo "ERROR: abseil-cpp subproject build dir not found under $BUILD/subprojects" >&2
  echo "       Expected force-fallback to pull the wrap; check meson-logs/meson-log.txt" >&2
  exit 1
fi

ABSEIL_TARGETS=()
for name in "${ABSL_LIBS[@]}"; do
  ABSEIL_TARGETS+=("subprojects/$(basename "$ABSEIL_BUILD")/$name")
done
ninja -C "$BUILD" "${ABSEIL_TARGETS[@]}"

ABSEIL_SRC="$(find "$SRC/subprojects" -maxdepth 1 -type d -name 'abseil-cpp-*' | head -1)"
if [[ -z "$ABSEIL_SRC" || ! -d "$ABSEIL_SRC/absl" ]]; then
  echo "ERROR: abseil-cpp sources not found under $SRC/subprojects" >&2
  exit 1
fi

mkdir -p "$DEST/lib" "$DEST/include/webrtc-audio-processing-2"
cp "$BUILD/webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a" "$DEST/lib/"
for name in "${ABSL_LIBS[@]}"; do
  src_lib="$ABSEIL_BUILD/$name"
  if [[ ! -f "$src_lib" ]]; then
    echo "ERROR: missing abseil lib: $src_lib" >&2
    exit 1
  fi
  cp "$src_lib" "$DEST/lib/"
done

rsync -a --delete "$SRC/webrtc/" "$DEST/include/webrtc-audio-processing-2/webrtc/"
rsync -a --delete "$ABSEIL_SRC/absl/" "$DEST/include/absl/"

echo "Installed WebRTC APM → $DEST"
echo "  libwebrtc-audio-processing-2.a ($(du -h "$DEST/lib/libwebrtc-audio-processing-2.a" | awk '{print $1}'))"
echo "  + ${#ABSL_LIBS[@]} vendored absl_*.a (static; no Homebrew runtime)"
echo "Re-run: ruby macos/add_desktop_sources.rb && flutter build macos / flutter run -d macos"
