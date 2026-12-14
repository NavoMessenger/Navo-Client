#!/usr/bin/env bash
# The checkout is a disposable build tree, shared by the four TDLib scripts.
set -euo pipefail
src=$1
repo=$2
revision=$3
[[ "$src" == */td && ! -L "$src" ]] || exit 64
if [[ ! -d "$src/.git" ]]; then
  if [[ -e "$src" && -n "$(ls -A "$src")" ]]; then
    echo "Expected an empty directory or a TDLib checkout at $src" >&2
    exit 1
  fi
  git init -q "$src"
  git -C "$src" remote add origin "$repo"
fi
if [[ "$revision" =~ ^[0-9a-f]{40}$ ]]; then
  if ! git -C "$src" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$src" fetch -q --depth=1 "$repo" "$revision" ||
      git -C "$src" fetch -q "$repo" "$revision"
  fi
else
  git -C "$src" fetch -q "$repo" "$revision"
  revision=FETCH_HEAD
fi
git -C "$src" checkout --quiet --detach --force "$revision"
git -C "$src" reset --hard --quiet HEAD
git -C "$src" clean -fdx
