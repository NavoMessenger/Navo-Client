#!/usr/bin/env bash
# Rebuild JNI for all shipping ABIs, preserving the official 2.2.5 Java API.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO_ROOT/.tdlib-build/ntgcalls-android-src"
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
NDK="${NAVO_ANDROID_NDK:-$SDK/ndk/28.2.13676358}"
export NAVO_ANDROID_NDK="$NDK"
DEST="$REPO_ROOT/android/app/libs"
test -d "$NDK" || { echo "ERROR: Android NDK 28.2 missing: $NDK" >&2; exit 1; }

BASE="$REPO_ROOT/.tdlib-build/ntgcalls-dl/ntgcalls-2.2.5.aar"
BASE_SHA256=4476d68888db27643abcdf424dd1e94cec8b511e45177cf97436523ef8742345
mkdir -p "$(dirname "$BASE")" "$DEST"
if ! printf '%s  %s\n' "$BASE_SHA256" "$BASE" | shasum -a 256 --check --status 2>/dev/null; then
  archive_path=io/github/pytgcalls/ntgcalls/2.2.5/ntgcalls-2.2.5.aar
  download="$(mktemp "${BASE}.XXXXXX")"
  trap 'rm -f "$download"' EXIT
  if ! curl -fLsS --connect-timeout 15 --max-time 120 "https://repo.maven.apache.org/maven2/$archive_path" -o "$download"; then
    curl -fLsS --retry 3 --connect-timeout 15 --max-time 120 \
      "https://maven-central.storage-download.googleapis.com/maven2/$archive_path" -o "$download"
  fi
  printf '%s  %s\n' "$BASE_SHA256" "$download" | shasum -a 256 --check --status
  mv -f "$download" "$BASE"
fi

COMPILER="$REPO_ROOT/.tdlib-build/ntgcalls-clang-22"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) CLANG_HOST=Mac_arm64 ;;
  Linux-x86_64) CLANG_HOST=Linux_x64 ;;
  *) echo "ERROR: Android media build supports macOS arm64/Linux x86_64 hosts" >&2; exit 1 ;;
esac
if [[ ! -x "$COMPILER/bin/clang" ]]; then
  mkdir -p "$COMPILER"
  ARCHIVE="$REPO_ROOT/.tdlib-build/clang-22-$CLANG_HOST.tar.xz"
  curl -fL "https://commondatastorage.googleapis.com/chromium-browser-clang/$CLANG_HOST/clang-llvmorg-22-init-20115-g2a8be8bd-1.tar.xz" -o "$ARCHIVE"
  tar -xf "$ARCHIVE" -C "$COMPILER"
fi
export NAVO_ANDROID_CLANG="$COMPILER"
if [[ ! -d "$SRC/.git" ]]; then
  git clone --depth 1 --branch v2.2.5 https://github.com/pytgcalls/ntgcalls.git "$SRC"
fi
[[ "$(git -C "$SRC" rev-parse HEAD)" == 1f4e4baadc77ce74753c037741c21ca95b1ca737 ]] || exit 1
git -C "$SRC" submodule update --init deps/oboe
for name in 0003-unregister-outgoing-sinks.patch 0009-android-release-native.patch 0011-android-presentation.patch; do
  PATCH="$REPO_ROOT/third_party/ntgcalls-patches/$name"
  if ! git -C "$SRC" apply --reverse --check "$PATCH" 2>/dev/null; then git -C "$SRC" apply "$PATCH"; fi
done
python3 "$REPO_ROOT/third_party/ntgcalls-patches/apply_android_build_patches.py" "$SRC"
JNI_BUILD="$REPO_ROOT/.tdlib-build/ntgcalls-android-jni"
mkdir -p "$JNI_BUILD"
python3 - "$SRC" "$JNI_BUILD" <<'PY'
from pathlib import Path
import sys
src, dest = map(Path, sys.argv[1:])
template = r'''cmake_minimum_required(VERSION 3.22)
project(navo_ntgcalls_jni LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 20)
set(DEPS_DIR "@SRC@/deps")
set(NTGCALLS_INCLUDE_DIR "@SRC@/ntgcalls/include")
set(WRTC_INCLUDE_DIR "@SRC@/wrtc/include")
set(JNI_ROOT "@SRC@/android/app/src/main/jni")
include("${JNI_ROOT}/cmake/FindNTgCalls.cmake")
set(target_name ntgcalls)
add_library(ntgcalls SHARED "${JNI_ROOT}/ntgcalls.cpp" "${JNI_ROOT}/jni_onload.cpp" "${JNI_ROOT}/utils.cpp")
target_include_directories(ntgcalls PRIVATE "${JNI_ROOT}")
target_compile_definitions(ntgcalls PRIVATE IS_ANDROID)
target_compile_options(ntgcalls PRIVATE -nostdinc++ "-isystem${DEPS_DIR}/libcxx/include" "-isystem${DEPS_DIR}/libcxxabi/include")
include("@SRC@/cmake/Android.cmake")
target_link_libraries(ntgcalls PRIVATE NTgCalls::ntgcalls android log OpenSLES EGL)
target_link_options(ntgcalls PRIVATE ${WEBRTC_ANDROID_LDFLAGS})
'''
# FindNTgCalls expects merged archives relative to CMAKE_SOURCE_DIR.
template = template.replace('include("${JNI_ROOT}/cmake/FindNTgCalls.cmake")',
    'include("${JNI_ROOT}/cmake/FindNTgCalls.cmake")\nset_target_properties(NTgCalls::ntgcalls PROPERTIES IMPORTED_LOCATION "${JNI_ROOT}/ntgcalls/${ANDROID_ABI}/libntgcalls.a")')
(dest / 'CMakeLists.txt').write_text(template.replace('@SRC@', src.as_posix()))
(dest / 'toolchain.cmake').write_text('''include("$ENV{NAVO_ANDROID_NDK}/build/cmake/android.toolchain.cmake")
set(CMAKE_C_COMPILER "$ENV{NAVO_ANDROID_CLANG}/bin/clang")
set(CMAKE_CXX_COMPILER "$ENV{NAVO_ANDROID_CLANG}/bin/clang++")
file(GLOB resource "${ANDROID_TOOLCHAIN_ROOT}/lib/clang/*")
list(GET resource 0 resource)
set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -resource-dir=${resource}")
set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -resource-dir=${resource}")
''')
PY
for ABI in arm64-v8a armeabi-v7a x86_64; do
  BUILD="$REPO_ROOT/.tdlib-build/ntgcalls-android-$ABI"
  CACHE_SEED="$JNI_BUILD/dependency-cache.cmake"
  python3 - "$REPO_ROOT/.tdlib-build/ntgcalls-android-arm64-v8a/CMakeCache.txt" "$CACHE_SEED" <<'PY'
from pathlib import Path
import sys
cache, dest = map(Path, sys.argv[1:])
lines = []
if cache.exists():
    for line in cache.read_text().splitlines():
        if ':STRING=' not in line:
            continue
        key, value = line.split(':STRING=', 1)
        key = key.strip('"')
        if key.startswith(('https://github.com/pytgcalls/', 'CHROMIUM_GOOGLESOURCE_COM_EXTERNAL_GITHUB_COM_LLVM_')):
            lines.append(f'set("{key}" "{value}" CACHE STRING "Verified shared dependency" FORCE)')
dest.write_text('\n'.join(lines) + '\n')
PY
  cmake -S "$SRC" -B "$BUILD" -G Ninja -C "$CACHE_SEED" -DCMAKE_SYSTEM_NAME=Android \
    -DCMAKE_TOOLCHAIN_FILE="$SRC/cmake/Toolchain.cmake" -DANDROID_ABI="$ABI" \
    -DNAVO_ANDROID_NDK="$NDK" -DSTATIC_BUILD=ON -DCMAKE_BUILD_TYPE=Release
  cmake --build "$BUILD" --parallel 6
  cmake -S "$JNI_BUILD" -B "$BUILD/jni" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$JNI_BUILD/toolchain.cmake" \
    -DANDROID_ABI="$ABI" -DANDROID_PLATFORM=android-21 -DANDROID_STL=none -DCMAKE_BUILD_TYPE=Release
  cmake --build "$BUILD/jni" --parallel 6
  LLVM_BIN="$NDK/toolchains/llvm/prebuilt/$(if [[ "$CLANG_HOST" == Mac_arm64 ]]; then echo darwin-x86_64; else echo linux-x86_64; fi)/bin"
  "$LLVM_BIN/llvm-strip" --strip-unneeded "$BUILD/jni/libntgcalls.so"
  "$LLVM_BIN/llvm-nm" -D --defined-only "$BUILD/jni/libntgcalls.so" > "$BUILD/jni/navo-exports.txt"
  for method in initPresentationNative stopPresentationNative releaseNative; do
    grep -q " Java_im_navo_app_CallMediaPlugin_${method}$" "$BUILD/jni/navo-exports.txt" || {
      echo "ERROR: missing call-media JNI method $method ($ABI)" >&2
      exit 1
    }
  done
done
python3 - "$REPO_ROOT" "$BASE" "$DEST" <<'PY'
import hashlib, json, sys, zipfile
from pathlib import Path
repo, base, dest = map(Path, sys.argv[1:])
libraries = {f'jni/{abi}/libntgcalls.so': repo / f'.tdlib-build/ntgcalls-android-{abi}/jni/libntgcalls.so'
             for abi in ('arm64-v8a', 'armeabi-v7a', 'x86_64')}
output = dest / 'ntgcalls-2.2.5-navo.aar'
with zipfile.ZipFile(base) as source, zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as target:
    for item in source.infolist():
        if item.filename.startswith('jni/') and item.filename.endswith('/libntgcalls.so') and item.filename not in libraries:
            continue
        target.writestr(item, libraries[item.filename].read_bytes() if item.filename in libraries else source.read(item))
data = {'version': '2.2.5', 'sourceCommit': '1f4e4baadc77ce74753c037741c21ca95b1ca737',
        'patches': {name: hashlib.sha256((repo / 'third_party/ntgcalls-patches' / name).read_bytes()).hexdigest()
                    for name in ('0003-unregister-outgoing-sinks.patch', '0009-android-release-native.patch', '0011-android-presentation.patch', 'apply_android_build_patches.py')},
        'compiler': 'Chromium clang llvmorg-22-init-20115-g2a8be8bd-1',
        'ndk': '28.2.13676358',
        'libraries': {name: hashlib.sha256(path.read_bytes()).hexdigest() for name, path in libraries.items()},
        'aarSha256': hashlib.sha256(output.read_bytes()).hexdigest()}
(dest / 'ntgcalls-navo-build.json').write_text(json.dumps(data, indent=2) + '\n')
PY
