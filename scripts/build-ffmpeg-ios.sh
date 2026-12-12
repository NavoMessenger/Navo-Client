#!/usr/bin/env bash
#
# build-ffmpeg-ios.sh
#
# Builds FFmpeg 8.1.1 for iOS (device arm64) and installs the static libs +
# headers into .tdlib-build/ffmpeg-ios/.
#
# ntgcalls uses FFmpeg (avcodec/avformat/avutil/swresample) for Telegram group
# call streaming parts (demux + decode). The configure flags mirror the
# pytgcalls/ffmpeg release build (same whitelist) with iOS toolchain settings
# and VideoToolbox hardware decode, plus VP8/VP9/AV1 decoders for broader
# group-call video compatibility.
#
# Output:
#   .tdlib-build/ffmpeg-ios/lib/libavcodec.a / libavformat.a / libavutil.a / libswresample.a
#   .tdlib-build/ffmpeg-ios/include/...
# Consumed by the patched FindFFmpeg.cmake via NAVO_FFMPEG_ROOT.
#
# Usage:
#   ./scripts/build-ffmpeg-ios.sh          # build (cached)
#   ./scripts/build-ffmpeg-ios.sh --force  # clean + rebuild
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${NAVO_FFMPEG_VERSION:-8.1.1}"
CACHE_DIR="$REPO_ROOT/.tdlib-build/ffmpeg-download"
SRC_DIR="$REPO_ROOT/.tdlib-build/ffmpeg-src"
TOOLS_DIR="$REPO_ROOT/.tdlib-build/ffmpeg-tools"
STAGE_DIR="$REPO_ROOT/.tdlib-build/.ffmpeg-ios-stage"
DEST="$REPO_ROOT/.tdlib-build/ffmpeg-ios"
JOBS="${NAVO_IOS_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

FORCE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,28p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: FFmpeg iOS can only be built on macOS" >&2
  exit 1
fi
IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
if [[ -z "$IOS_SDK" ]]; then
  echo "ERROR: iPhoneOS SDK not found (install Xcode)" >&2
  exit 1
fi

verify_tree() {
  local lib
  for lib in libavcodec libavformat libavutil libswresample; do
    [[ -f "$DEST/lib/$lib.a" ]] || return 1
  done
  [[ -f "$DEST/include/libavcodec/avcodec.h" ]] || return 1
  lipo -info "$DEST/lib/libavcodec.a" 2>/dev/null | grep -qi arm64 || return 1
}

if [[ $FORCE -eq 0 ]] && verify_tree; then
  echo "✓ FFmpeg iOS already available at $DEST (reuse)"
  exit 0
fi

command -v curl >/dev/null || {
  echo "ERROR: curl not found" >&2
  exit 1
}

# FFmpeg's configure requires gas-preprocessor.pl for Apple arm64 asm.
mkdir -p "$TOOLS_DIR"
GAS_PP="$TOOLS_DIR/gas-preprocessor.pl"
if [[ ! -f "$GAS_PP" || $FORCE -eq 1 ]]; then
  echo "→ fetching gas-preprocessor.pl"
  curl -fL --retry 3 --retry-delay 2 \
    -o "$GAS_PP" \
    https://raw.githubusercontent.com/FFmpeg/gas-preprocessor/master/gas-preprocessor.pl
  chmod +x "$GAS_PP"
fi
export PATH="$TOOLS_DIR:$PATH"

mkdir -p "$CACHE_DIR"
archive="ffmpeg-$VERSION.tar.xz"
local_tarball="$CACHE_DIR/$archive"
if [[ ! -f "$local_tarball" || $FORCE -eq 1 ]]; then
  echo "→ downloading FFmpeg $VERSION"
  curl -fL --retry 3 --retry-delay 2 -C - \
    -o "$local_tarball" "https://ffmpeg.org/releases/$archive" || {
    rm -f "$local_tarball"
    echo "ERROR: failed to download $archive" >&2
    exit 1
  }
fi

if [[ ! -f "$SRC_DIR/configure" || $FORCE -eq 1 ]]; then
  echo "→ extracting $archive"
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  tar -xJf "$local_tarball" -C "$SRC_DIR" --strip-components=1
fi

CC="$(xcrun --sdk iphoneos --find clang)"
AR="$(xcrun --sdk iphoneos --find ar)"
RANLIB="$(xcrun --sdk iphoneos --find ranlib)"
STRIP="$(xcrun --sdk iphoneos --find strip)"
CFLAGS="-arch arm64 -isysroot $IOS_SDK -miphoneos-version-min=13.0"
CFLAGS+=" -fvisibility=hidden -ffunction-sections -fdata-sections -O2 -fomit-frame-pointer -fno-common"
LDFLAGS="-arch arm64 -isysroot $IOS_SDK -miphoneos-version-min=13.0 -lbz2 -lz -pthread"

echo "→ configuring FFmpeg $VERSION for iOS (arm64 device)"
(cd "$SRC_DIR" && ./configure \
  --prefix="$STAGE_DIR" \
  --cc="$CC" \
  --ar="$AR" \
  --ranlib="$RANLIB" \
  --strip="$STRIP" \
  --target-os=darwin \
  --enable-cross-compile \
  --arch=arm64 \
  --enable-neon \
  --disable-x86asm \
  --enable-static \
  --disable-shared \
  --enable-pic \
  --disable-programs \
  --disable-doc \
  --disable-debug \
  --disable-network \
  --disable-everything \
  --enable-runtime-cpudetect \
  --enable-protocol=file \
  --enable-hwaccels \
  --disable-dxva2 \
  --enable-videotoolbox \
  --enable-hwaccel=h264_videotoolbox \
  --enable-hwaccel=hevc_videotoolbox \
  --extra-cflags="$CFLAGS" \
  --extra-ldflags="$LDFLAGS" \
  --enable-decoder=h264 \
  --enable-decoder=hevc \
  --enable-decoder=vp8 \
  --enable-decoder=vp9 \
  --enable-decoder=av1 \
  --enable-decoder=mp3 \
  --enable-decoder=mp3adu \
  --enable-decoder=mp3adufloat \
  --enable-decoder=mp3float \
  --enable-decoder=mp3on4 \
  --enable-decoder=mp3on4float \
  --enable-decoder=mp1 \
  --enable-decoder=mp1float \
  --enable-decoder=mp2 \
  --enable-decoder=mp2float \
  --enable-decoder=mpeg4 \
  --enable-decoder=msmpeg4v2 \
  --enable-decoder=msmpeg4v3 \
  --enable-decoder=opus \
  --enable-decoder=pcm_alaw \
  --enable-decoder=pcm_f32be \
  --enable-decoder=pcm_f32le \
  --enable-decoder=pcm_f64be \
  --enable-decoder=pcm_f64le \
  --enable-decoder=pcm_lxf \
  --enable-decoder=pcm_mulaw \
  --enable-decoder=pcm_s16be \
  --enable-decoder=pcm_s16be_planar \
  --enable-decoder=pcm_s16le \
  --enable-decoder=pcm_s16le_planar \
  --enable-decoder=pcm_s24be \
  --enable-decoder=pcm_s24daud \
  --enable-decoder=pcm_s24le \
  --enable-decoder=pcm_s24le_planar \
  --enable-decoder=pcm_s32be \
  --enable-decoder=pcm_s32le \
  --enable-decoder=pcm_s32le_planar \
  --enable-decoder=pcm_s64be \
  --enable-decoder=pcm_s64le \
  --enable-decoder=pcm_s8 \
  --enable-decoder=pcm_s8_planar \
  --enable-decoder=pcm_u16be \
  --enable-decoder=pcm_u16le \
  --enable-decoder=pcm_u24be \
  --enable-decoder=pcm_u24le \
  --enable-decoder=pcm_u32be \
  --enable-decoder=pcm_u32le \
  --enable-decoder=pcm_u8 \
  --enable-decoder=wavpack \
  --enable-decoder=wmalossless \
  --enable-decoder=wmapro \
  --enable-decoder=wmav1 \
  --enable-decoder=wmav2 \
  --enable-decoder=wmavoice \
  --enable-decoder=aac \
  --enable-decoder=aac_fixed \
  --enable-decoder=aac_latm \
  --enable-demuxer=h264 \
  --enable-demuxer=hevc \
  --enable-demuxer=matroska \
  --enable-demuxer=m4v \
  --enable-demuxer=mov \
  --enable-demuxer=mp3 \
  --enable-demuxer=ogg \
  --enable-demuxer=wav \
  --enable-demuxer=aac \
  --enable-muxer=ogg \
  --enable-muxer=opus \
  --enable-muxer=mp4 \
  --enable-parser=h264 \
  --enable-parser=hevc \
  --enable-parser=mpegaudio \
  --enable-parser=mpeg4video \
  --enable-parser=opus \
  --enable-parser=aac \
  --enable-parser=aac_latm)

echo "→ building FFmpeg iOS (jobs=$JOBS)"
make -C "$SRC_DIR" -j"$JOBS"
make -C "$SRC_DIR" install

rm -rf "$DEST"
mkdir -p "$DEST"
mv "$STAGE_DIR/lib" "$DEST/lib"
mv "$STAGE_DIR/include" "$DEST/include"
rm -rf "$STAGE_DIR"

if ! verify_tree; then
  echo "ERROR: FFmpeg iOS tree incomplete at $DEST" >&2
  exit 1
fi

echo "✓ FFmpeg iOS installed → $DEST"
echo "  libs: $(du -sh "$DEST/lib" | awk '{print $1}') total (avcodec/avformat/avutil/swresample)"
echo "  archs: $(lipo -info "$DEST/lib/libavcodec.a" | sed 's/^[^:]*: //')"
echo "  export NAVO_FFMPEG_ROOT=\"$DEST\""
