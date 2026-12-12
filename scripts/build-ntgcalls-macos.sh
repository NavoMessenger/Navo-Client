#!/usr/bin/env bash
# Build pinned ntgcalls with the outgoing-sink lifetime fix for Apple Silicon.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="v2.2.5"
COMMIT="1f4e4baadc77ce74753c037741c21ca95b1ca737"
SRC_DIR="${NTGCALLS_MACOS_SRC:-$REPO_ROOT/.tdlib-build/ntgcalls-macos-src}"
BUILD_DIR="$REPO_ROOT/.tdlib-build/ntgcalls-macos-build"
PATCH_DIR="$REPO_ROOT/third_party/ntgcalls-patches"
DEST="$REPO_ROOT/macos/Runner/ntgcalls"

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "ERROR: this build is validated only on macOS arm64" >&2
  exit 1
fi
if [[ "${NTGCALLS_VERSION:-$VERSION}" != "$VERSION" ]]; then
  echo "ERROR: patches require ntgcalls $VERSION" >&2
  exit 1
fi
if [[ ! -d "$SRC_DIR/.git" ]]; then
  mkdir -p "$(dirname "$SRC_DIR")"
  git clone --depth 1 --branch "$VERSION" https://github.com/pytgcalls/ntgcalls.git "$SRC_DIR"
fi
if [[ "$(git -C "$SRC_DIR" rev-parse HEAD)" != "$COMMIT" ]]; then
  echo "ERROR: ntgcalls checkout does not match $VERSION ($COMMIT)" >&2
  exit 1
fi
for name in 0003-unregister-outgoing-sinks.patch 0004-macos-system-clang.patch; do
  if git -C "$SRC_DIR" apply --reverse --check "$PATCH_DIR/$name" 2>/dev/null; then
    echo "Already applied: $name"
  else
    git -C "$SRC_DIR" apply --check "$PATCH_DIR/$name"
    git -C "$SRC_DIR" apply "$PATCH_DIR/$name"
  fi
done

# Apple's compiler uses Chromium's pinned libc++ headers and ABI namespace
# supplied by the upstream toolchain; do not substitute system C++ headers.
cmake -S "$SRC_DIR" -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$SRC_DIR/cmake/Toolchain.cmake" \
  -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DNAVO_USE_SYSTEM_CLANG=ON -DSTATIC_BUILD=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build "$BUILD_DIR" --parallel "${NTGCALLS_BUILD_JOBS:-6}"

LIB="$SRC_DIR/shared-output/lib/libntgcalls.dylib"
test -s "$LIB"
mkdir -p "$DEST/lib" "$DEST/include"
cp "$LIB" "$DEST/lib/libntgcalls.dylib"
cp "$SRC_DIR/include/ntgcalls.h" "$DEST/include/ntgcalls.h"
cp "$SRC_DIR/include/ntgcalls.h" "$DEST/ntgcalls.h"
python3 - "$SRC_DIR" "$DEST" "$PATCH_DIR" <<'PY'
import hashlib, json, pathlib, subprocess, sys
src, dest, patches = map(pathlib.Path, sys.argv[1:])
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
data = {
    'version': '2.2.5',
    'sourceCommit': subprocess.check_output(['git', '-C', str(src), 'rev-parse', 'HEAD'], text=True).strip(),
    'architecture': 'arm64',
    'patches': {p.name: sha(p) for p in sorted(patches.glob('000[34]-*.patch'))},
    'librarySha256': sha(dest / 'lib/libntgcalls.dylib'),
    'compiler': subprocess.check_output(['xcrun', 'clang++', '--version'], text=True).splitlines()[0],
}
(dest / 'navo-build.json').write_text(json.dumps(data, indent=2) + '\n')
PY
echo "Installed patched ntgcalls $VERSION: $DEST"
