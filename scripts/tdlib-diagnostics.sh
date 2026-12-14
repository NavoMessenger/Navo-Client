#!/usr/bin/env bash
#
# Reproducible, privacy-safe TDLib diagnostics for macOS.
#
# This script deliberately does not upgrade TDLib and never touches the
# production .tdlib-build checkout. It prepares a separate source tree at the
# pinned commit, applies the exact production patch manifest, and can build
# RelWithDebInfo, AddressSanitizer, or ThreadSanitizer tdjson variants.
#
# Nothing is uploaded. `archive` contains only the exact binary, its dSYM,
# checksums, and an allowlisted manifest. Runtime logs, crash reports, TDLib
# databases, media, URLs, account data, host names, user names, and local paths
# are never collected.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK_ROOT="${NAVO_TDLIB_DIAGNOSTICS_ROOT:-$REPO_ROOT/.tdlib-diagnostics}"
PATCH_DIR="$REPO_ROOT/third_party/tdlib-patches"
PATCH_MANIFEST="$PATCH_DIR/production-manifest.txt"
TD_REPO="${TD_REPO:-https://github.com/tdlib/td.git}"

usage() {
  cat <<'USAGE'
Usage:
  scripts/tdlib-diagnostics.sh audit
  scripts/tdlib-diagnostics.sh dry-run [relwithdebinfo|asan|tsan]
  scripts/tdlib-diagnostics.sh configure [relwithdebinfo|asan|tsan]
  scripts/tdlib-diagnostics.sh build [relwithdebinfo|asan|tsan]
  scripts/tdlib-diagnostics.sh archive [relwithdebinfo|asan|tsan] [output-dir]

Commands:
  audit      Read-only verification of the TDLib pin, production patch set,
             patch hashes, builders, and locally installed native artifacts.
  dry-run    Print the source, patch, and CMake plan; no network or writes.
  configure  Prepare a dedicated patched checkout and configure CMake only.
  build      Configure and build tdjson. This is intentionally never run by
             audit/dry-run/archive and can take a long time.
  archive    Package an already-built binary and dSYM with a privacy-safe
             manifest. It never uploads the archive.

Environment:
  OPENSSL_ROOT_DIR                 Homebrew OpenSSL 3 prefix.
  NAVO_TDLIB_DIAGNOSTICS_ROOT     Dedicated work root (default:
                                  .tdlib-diagnostics inside the repository).
  TD_REPO                         TDLib Git remote; commit remains manifest-pinned.
USAGE
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "$1 is required"
}

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    die "shasum or sha256sum is required"
  fi
}

manifest_value() {
  local key="$1"
  awk -v key="$key" '$1 == key { print $2; exit }' "$PATCH_MANIFEST"
}

load_manifest() {
  [[ -f "$PATCH_MANIFEST" ]] || die "missing $PATCH_MANIFEST"
  TD_VERSION="$(manifest_value tdlib_version)"
  TD_COMMIT="$(manifest_value tdlib_commit)"
  [[ -n "$TD_VERSION" ]] || die "tdlib_version is missing from production manifest"
  [[ "$TD_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "invalid pinned TDLib commit in production manifest"
  PATCH_NAMES=()
  while IFS= read -r patch_name; do
    [[ -n "$patch_name" ]] && PATCH_NAMES+=("$patch_name")
  done < <(awk '$1 == "patch" { print $2 }' "$PATCH_MANIFEST")
  [[ "${#PATCH_NAMES[@]}" -gt 0 ]] || die "production patch manifest is empty"
}

validate_variant() {
  case "$1" in
    relwithdebinfo|asan|tsan) ;;
    *) die "unknown variant '$1' (expected relwithdebinfo, asan, or tsan)" ;;
  esac
}

validate_work_root() {
  [[ -n "$WORK_ROOT" && "$WORK_ROOT" != "/" && "$WORK_ROOT" != "$HOME" && "$WORK_ROOT" != "$REPO_ROOT" ]] \
    || die "refusing unsafe diagnostics root"
  case "/$WORK_ROOT/" in
    */../*|*/./*) die "diagnostics root may not contain path traversal components" ;;
  esac
  local resolved="$WORK_ROOT"
  if [[ -e "$WORK_ROOT" ]]; then
    resolved="$(realpath "$WORK_ROOT")"
  fi
  case "$resolved" in
    "$REPO_ROOT"/.tdlib-diagnostics|"$REPO_ROOT"/.tdlib-diagnostics/*|/tmp/navo-tdlib-diagnostics|/tmp/navo-tdlib-diagnostics/*|/private/tmp/navo-tdlib-diagnostics|/private/tmp/navo-tdlib-diagnostics/*) ;;
    *)
      [[ "${NAVO_ALLOW_CUSTOM_TDLIB_DIAGNOSTICS_ROOT:-0}" == "1" ]] \
        || die "custom diagnostics root requires NAVO_ALLOW_CUSTOM_TDLIB_DIAGNOSTICS_ROOT=1"
      [[ "$(basename "$resolved")" == *tdlib-diagnostics* ]] \
        || die "custom diagnostics root basename must contain 'tdlib-diagnostics'"
      ;;
  esac
}

patch_fingerprint() {
  local combined=""
  local patch_name patch_path patch_hash
  for patch_name in "${PATCH_NAMES[@]}"; do
    patch_path="$PATCH_DIR/$patch_name"
    [[ -f "$patch_path" ]] || die "missing production patch $patch_path"
    patch_hash="$(sha256_file "$patch_path")"
    combined+="$patch_name $patch_hash"$'\n'
  done
  printf '%s' "$combined" | {
    if command -v shasum >/dev/null 2>&1; then
      shasum -a 256 | awk '{print $1}'
    else
      sha256sum | awk '{print $1}'
    fi
  }
}

audit_builders() {
  local builder expected actual patch_name declared_commit
  expected="$(printf '%s\n' "${PATCH_NAMES[@]}" | LC_ALL=C sort)"

  for builder in \
    "$REPO_ROOT/scripts/build-tdjson-android.sh" \
    "$REPO_ROOT/scripts/build-tdjson-ios.sh" \
    "$REPO_ROOT/scripts/build-tdjson-macos.sh" \
    "$REPO_ROOT/scripts/build-tdjson-windows.sh"
  do
    [[ -f "$builder" ]] || die "missing production builder $builder"
    declared_commit="$(sed -nE 's/.*TD_COMMIT=.*([0-9a-f]{40}).*/\1/p' "$builder" | head -n 1)"
    [[ "$declared_commit" == "$TD_COMMIT" ]] \
      || die "$(basename "$builder") pins '$declared_commit', expected '$TD_COMMIT'"
    actual="$(sed -nE 's#.*third_party/tdlib-patches/([^" ]+\.patch).*#\1#p' "$builder" \
      | LC_ALL=C sort -u)"
    if [[ "$actual" != "$expected" ]]; then
      printf '%s\n' "expected patches:" "$expected" "actual patches:" "$actual" >&2
      die "$(basename "$builder") patch set differs from production-manifest.txt"
    fi
    for patch_name in "${PATCH_NAMES[@]}"; do
      grep -Fq "$patch_name" "$builder" \
        || die "$(basename "$builder") does not reference $patch_name"
    done
    printf 'builder_ok=%s\n' "$(basename "$builder")"
  done
}

find_native_binary() {
  local target="$1"
  if [[ -f "$target" ]]; then
    printf '%s\n' "$target"
  elif [[ -f "$target/Versions/A/tdjson" ]]; then
    printf '%s\n' "$target/Versions/A/tdjson"
  elif [[ -f "$target/tdjson" ]]; then
    printf '%s\n' "$target/tdjson"
  fi
}

audit_local_artifacts() {
  local label target provenance platform binary uuid hash expected_hash expected_fingerprint patch_name patch_hash
  expected_fingerprint="$(patch_fingerprint)"
  while IFS='|' read -r label target provenance platform; do
    [[ -n "$label" ]] || continue
    binary="$(find_native_binary "$target")"
    if [[ -z "$binary" ]]; then
      printf 'artifact_%s=missing\n' "$label"
      continue
    fi
    hash="$(sha256_file "$binary")"
    [[ -f "$provenance" ]] || die "missing provenance for $label: $provenance"
    grep -Fqx "platform $platform" "$provenance" \
      || die "$label provenance platform mismatch"
    grep -Fqx "tdlib_commit $TD_COMMIT" "$provenance" \
      || die "$label provenance commit mismatch"
    grep -Fqx "patch_fingerprint $expected_fingerprint" "$provenance" \
      || die "$label provenance patch fingerprint mismatch"
    expected_hash="$(awk '$1 == "binary_sha256" { print $2; exit }' "$provenance")"
    [[ "$expected_hash" == "$hash" ]] || die "$label binary does not match provenance"
    for patch_name in "${PATCH_NAMES[@]}"; do
      patch_hash="$(sha256_file "$PATCH_DIR/$patch_name")"
      grep -Fqx "patch $patch_name $patch_hash" "$provenance" \
        || die "$label provenance is missing $patch_name"
    done
    if strings "$binary" | grep -Fq 'x_navo_encrypted_push_'; then
      die "$label contains undeclared encrypted Apple push capability"
    fi
    uuid="unknown"
    if command -v dwarfdump >/dev/null 2>&1; then
      uuid="$(dwarfdump --uuid "$binary" 2>/dev/null | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' | paste -sd, -)"
      [[ -n "$uuid" ]] || uuid="unknown"
    fi
    printf 'artifact_%s_sha256=%s\n' "$label" "$hash"
    printf 'artifact_%s_uuid=%s\n' "$label" "$uuid"
    printf 'artifact_%s_provenance=ok\n' "$label"
  done <<EOF
macos|$REPO_ROOT/macos/tdjson/tdjson.framework|$REPO_ROOT/macos/tdjson/provenance.txt|macos
ios_device|$REPO_ROOT/ios/tdjson/tdjson.xcframework/ios-arm64/tdjson.framework|$REPO_ROOT/ios/tdjson/provenance-device.txt|ios-device
ios_simulator|$REPO_ROOT/ios/tdjson/tdjson.xcframework/ios-arm64-simulator/tdjson.framework|$REPO_ROOT/ios/tdjson/provenance-simulator.txt|ios-simulator
EOF

  local installed_macos repo_macos
  installed_macos="$(find_native_binary "${NAVO_INSTALLED_MACOS_APP:-/Applications/Navo.app}/Contents/Frameworks/tdjson.framework")"
  repo_macos="$(find_native_binary "$REPO_ROOT/macos/tdjson/tdjson.framework")"
  if [[ -n "$installed_macos" && -n "$repo_macos" ]]; then
    local installed_uuid repo_uuid
    installed_uuid="$(dwarfdump --uuid "$installed_macos" 2>/dev/null | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' | paste -sd, -)"
    repo_uuid="$(dwarfdump --uuid "$repo_macos" 2>/dev/null | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' | paste -sd, -)"
    if [[ -n "$installed_uuid" && "$installed_uuid" == "$repo_uuid" ]]; then
      printf 'installed_macos_provenance=matches_workspace\n'
    else
      printf 'installed_macos_provenance=stale_or_foreign\n'
    fi
  else
    printf 'installed_macos_provenance=not_available\n'
  fi

  local installed_ios repo_ios installed_ios_uuid repo_ios_uuid
  installed_ios=""
  if [[ -n "${NAVO_INSTALLED_IOS_APP:-}" ]]; then
    installed_ios="$(find_native_binary "$NAVO_INSTALLED_IOS_APP/Frameworks/tdjson.framework")"
  fi
  repo_ios="$(find_native_binary "$REPO_ROOT/ios/tdjson/tdjson.xcframework/ios-arm64/tdjson.framework")"
  if [[ -n "$installed_ios" && -n "$repo_ios" ]]; then
    installed_ios_uuid="$(dwarfdump --uuid "$installed_ios" 2>/dev/null | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' | paste -sd, -)"
    repo_ios_uuid="$(dwarfdump --uuid "$repo_ios" 2>/dev/null | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' | paste -sd, -)"
    if strings "$installed_ios" | grep -Fq 'x_navo_encrypted_push_'; then
      printf 'installed_ios_provenance=undeclared_capability\n'
    elif [[ -n "$installed_ios_uuid" && "$installed_ios_uuid" == "$repo_ios_uuid" ]]; then
      printf 'installed_ios_provenance=matches_workspace\n'
    else
      printf 'installed_ios_provenance=stale_or_foreign\n'
    fi
  else
    printf 'installed_ios_provenance=not_available\n'
  fi
}

run_audit() {
  load_manifest
  printf 'tdlib_version=%s\n' "$TD_VERSION"
  printf 'tdlib_commit=%s\n' "$TD_COMMIT"
  printf 'patch_fingerprint=%s\n' "$(patch_fingerprint)"
  local patch_name
  for patch_name in "${PATCH_NAMES[@]}"; do
    printf 'patch=%s sha256=%s\n' "$patch_name" "$(sha256_file "$PATCH_DIR/$patch_name")"
  done
  audit_builders
  audit_local_artifacts
}

openssl_root() {
  local root="${OPENSSL_ROOT_DIR:-}"
  if [[ -z "$root" && -d /opt/homebrew/opt/openssl@3 ]]; then
    root=/opt/homebrew/opt/openssl@3
  elif [[ -z "$root" && -d /usr/local/opt/openssl@3 ]]; then
    root=/usr/local/opt/openssl@3
  fi
  [[ -n "$root" && -d "$root" ]] || die "OpenSSL 3 not found; set OPENSSL_ROOT_DIR"
  printf '%s\n' "$root"
}

variant_flags() {
  local variant="$1"
  local source_alias=/src/tdlib
  local work_alias=/build/tdlib
  COMMON_FLAGS="-fno-omit-frame-pointer -fdebug-prefix-map=$WORK_ROOT/source=$source_alias -ffile-prefix-map=$WORK_ROOT/source=$source_alias -fdebug-prefix-map=$WORK_ROOT=$work_alias -ffile-prefix-map=$WORK_ROOT=$work_alias"
  case "$variant" in
    relwithdebinfo)
      COMPILE_FLAGS="$COMMON_FLAGS -O2 -g"
      LINK_FLAGS=""
      ;;
    asan)
      COMPILE_FLAGS="$COMMON_FLAGS -O1 -g -fsanitize=address"
      LINK_FLAGS="-fsanitize=address"
      ;;
    tsan)
      COMPILE_FLAGS="$COMMON_FLAGS -O1 -g -fsanitize=thread"
      LINK_FLAGS="-fsanitize=thread"
      ;;
  esac
}

print_plan() {
  local variant="$1"
  load_manifest
  validate_variant "$variant"
  validate_work_root
  variant_flags "$variant"
  printf 'action=dry-run\n'
  printf 'tdlib_version=%s\n' "$TD_VERSION"
  printf 'tdlib_commit=%s\n' "$TD_COMMIT"
  printf 'variant=%s\n' "$variant"
  printf 'patch_fingerprint=%s\n' "$(patch_fingerprint)"
  printf 'source_alias=/src/tdlib\n'
  printf 'build_alias=/build/tdlib\n'
  printf 'cmake_build_type=RelWithDebInfo\n'
  printf 'lto=OFF\n'
  printf 'compile_flags=%s\n' "${COMPILE_FLAGS//$WORK_ROOT/<diagnostics-root>}"
  printf 'link_flags=%s\n' "${LINK_FLAGS:-none}"
  printf 'note=no network, source preparation, build, archive, or upload was performed\n'
}

prepare_source() {
  require_command git
  mkdir -p "$WORK_ROOT"
  # A marker prevents reset/clean from ever running in a pre-existing directory
  # that wasn't created for this workflow.
  local marker="$WORK_ROOT/.navo-tdlib-diagnostics-root"
  if [[ ! -f "$marker" ]]; then
    if [[ -n "$(find "$WORK_ROOT" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
      die "$WORK_ROOT is non-empty and lacks the diagnostics ownership marker"
    fi
    printf 'navo-tdlib-diagnostics-v1\n' >"$marker"
  fi
  [[ "$(<"$marker")" == "navo-tdlib-diagnostics-v1" ]] \
    || die "invalid diagnostics ownership marker"
  validate_work_root
  local source="$WORK_ROOT/source"
  if [[ ! -d "$source/.git" ]]; then
    [[ ! -e "$source" ]] || die "$source exists but is not a Git checkout"
    git clone --no-checkout "$TD_REPO" "$source"
  fi
  git -C "$source" fetch --quiet origin "$TD_COMMIT"
  git -C "$source" checkout --quiet --force "$TD_COMMIT"
  git -C "$source" reset --hard "$TD_COMMIT" >/dev/null
  git -C "$source" clean -fdx >/dev/null

  local patch_name patch_path
  for patch_name in "${PATCH_NAMES[@]}"; do
    patch_path="$PATCH_DIR/$patch_name"
    printf 'applying_patch=%s\n' "$patch_name"
    if [[ "$patch_name" == "navo-session-backup.patch" ]]; then
      git -C "$source" apply --unidiff-zero --check "$patch_path"
      git -C "$source" apply --unidiff-zero "$patch_path"
    elif git -C "$source" apply --reverse --check "$patch_path" 2>/dev/null; then
      printf 'already_integrated=%s\n' "$patch_name"
    else
      git -C "$source" apply --check "$patch_path"
      git -C "$source" apply "$patch_path"
    fi
  done

  local export_list="$source/tdclientjson_export_list"
  if [[ -f "$export_list" ]]; then
    local symbol
    for symbol in _td_navo_export_session_string _td_navo_import_session_string _td_navo_last_error; do
      grep -qx "$symbol" "$export_list" || printf '%s\n' "$symbol" >>"$export_list"
    done
  fi
}

configure_variant() {
  local variant="$1"
  [[ "$(uname -s)" == "Darwin" ]] || die "macOS is required for Darwin diagnostics"
  require_command cmake
  require_command git
  require_command gperf
  load_manifest
  validate_variant "$variant"
  validate_work_root
  prepare_source
  variant_flags "$variant"

  local ssl_root build_dir arch
  ssl_root="$(openssl_root)"
  build_dir="$WORK_ROOT/build-macos-$variant"
  arch="$(uname -m)"
  mkdir -p "$build_dir"
  cmake -S "$WORK_ROOT/source" -B "$build_dir" \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.15}" \
    -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
    -DCMAKE_C_FLAGS_RELWITHDEBINFO="$COMPILE_FLAGS" \
    -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="$COMPILE_FLAGS" \
    -DCMAKE_EXE_LINKER_FLAGS_RELWITHDEBINFO="$LINK_FLAGS" \
    -DCMAKE_SHARED_LINKER_FLAGS_RELWITHDEBINFO="$LINK_FLAGS" \
    -DTD_ENABLE_LTO=OFF \
    -DOPENSSL_ROOT_DIR="$ssl_root" \
    -DOPENSSL_INCLUDE_DIR="$ssl_root/include" \
    -DOPENSSL_CRYPTO_LIBRARY="$ssl_root/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$ssl_root/lib/libssl.a"

  cat >"$build_dir/navo-diagnostics.env" <<EOF
TDLIB_VERSION=$TD_VERSION
TDLIB_COMMIT=$TD_COMMIT
PATCH_FINGERPRINT=$(patch_fingerprint)
BUILD_TYPE=RelWithDebInfo
SANITIZER=$variant
ARCH=$arch
EOF
  printf 'configured=%s\n' "$variant"
}

build_variant() {
  local variant="$1"
  configure_variant "$variant"
  local jobs
  jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 4)"
  cmake --build "$WORK_ROOT/build-macos-$variant" --target tdjson -j"$jobs"
  printf 'built=%s\n' "$variant"
}

locate_built_binary() {
  local variant="$1"
  local build_dir="$WORK_ROOT/build-macos-$variant"
  local candidate
  for candidate in \
    "$build_dir/tdjson.framework/Versions/A/tdjson" \
    "$build_dir/tdjson.framework/tdjson" \
    "$build_dir/libtdjson.dylib"
  do
    if [[ -f "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/[[:cntrl:]]/ /g'
}

uuid_csv() {
  dwarfdump --uuid "$1" 2>/dev/null \
    | sed -nE 's/^UUID: ([0-9A-F-]+).*/\1/p' \
    | LC_ALL=C sort \
    | paste -sd, -
}

assert_no_private_paths() {
  local target="$1"
  local file
  while IFS= read -r file; do
    if [[ -n "${HOME:-}" ]] && LC_ALL=C grep -aFq "$HOME/" "$file"; then
      die "private home path found in generated symbols; archive was not approved"
    fi
    if LC_ALL=C grep -aFq "$REPO_ROOT/" "$file"; then
      die "private repository path found in generated symbols; archive was not approved"
    fi
    if LC_ALL=C grep -aFq "$WORK_ROOT/" "$file"; then
      die "private diagnostics path found in generated symbols; archive was not approved"
    fi
  done < <(find "$target" -type f -print)
}

archive_variant() {
  local variant="$1"
  local requested_output="${2:-}"
  [[ "$(uname -s)" == "Darwin" ]] || die "macOS is required to create a dSYM archive"
  require_command dsymutil
  require_command dwarfdump
  require_command plutil
  require_command strip
  load_manifest
  validate_variant "$variant"
  validate_work_root

  local binary
  binary="$(locate_built_binary "$variant")" \
    || die "no built tdjson for $variant; run '$0 build $variant' first"

  local app_commit app_dirty created stamp output arch binary_hash binary_uuids dsym_uuids
  app_commit="$(git -C "$REPO_ROOT" rev-parse HEAD)"
  if [[ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]]; then
    app_dirty=true
  else
    app_dirty=false
  fi
  created="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  stamp="$(date -u '+%Y%m%dT%H%M%SZ')"
  output="${requested_output:-$WORK_ROOT/archives/tdjson-$variant-${app_commit:0:12}-$stamp}"
  [[ ! -e "$output" ]] || die "archive output already exists: $output"
  mkdir -p "$output"

  cp "$binary" "$output/tdjson"
  # Invoke dsymutil from the binary directory so its optional relocation YAML
  # stores only a relative binary name, never a local build directory.
  (
    cd "$(dirname "$binary")"
    dsymutil "$(basename "$binary")" -o "$output/tdjson.dSYM"
  )
  # Mach-O debug-map entries contain absolute object paths even when DWARF
  # source paths use prefix maps. The deployable copy is stripped only after
  # dsymutil has linked those symbols; strip preserves LC_UUID.
  strip -S "$output/tdjson"
  assert_no_private_paths "$output/tdjson"
  assert_no_private_paths "$output/tdjson.dSYM"
  binary_uuids="$(uuid_csv "$output/tdjson")"
  dsym_uuids="$(uuid_csv "$output/tdjson.dSYM")"
  [[ -n "$binary_uuids" && "$binary_uuids" == "$dsym_uuids" ]] \
    || die "binary/dSYM UUID mismatch ($binary_uuids != $dsym_uuids)"
  binary_hash="$(sha256_file "$output/tdjson")"
  arch="$(lipo -archs "$output/tdjson" 2>/dev/null || uname -m)"

  local cmake_version clang_version os_version patch_name comma
  cmake_version="$(cmake --version | head -n 1)"
  clang_version="$(clang --version | head -n 1)"
  os_version="$(sw_vers -productVersion)"
  {
    printf '{\n'
    printf '  "schema": 1,\n'
    printf '  "created_utc": "%s",\n' "$(json_escape "$created")"
    printf '  "application_commit": "%s",\n' "$app_commit"
    printf '  "application_worktree_dirty": %s,\n' "$app_dirty"
    printf '  "tdlib_version": "%s",\n' "$TD_VERSION"
    printf '  "tdlib_commit": "%s",\n' "$TD_COMMIT"
    printf '  "build_type": "RelWithDebInfo",\n'
    printf '  "sanitizer": "%s",\n' "$variant"
    printf '  "architecture": "%s",\n' "$(json_escape "$arch")"
    printf '  "binary_sha256": "%s",\n' "$binary_hash"
    printf '  "binary_form": "UUID-preserving debug-map-stripped runtime copy",\n'
    printf '  "binary_uuid": "%s",\n' "$binary_uuids"
    printf '  "dsym_uuid": "%s",\n' "$dsym_uuids"
    printf '  "patch_fingerprint": "%s",\n' "$(patch_fingerprint)"
    printf '  "debug_path_policy": "/src/tdlib and /build/tdlib aliases only",\n'
    printf '  "private_path_scan": "passed",\n'
    printf '  "toolchain": {"macos": "%s", "cmake": "%s", "clang": "%s"},\n' \
      "$(json_escape "$os_version")" "$(json_escape "$cmake_version")" "$(json_escape "$clang_version")"
    printf '  "patches": [\n'
    comma=""
    for patch_name in "${PATCH_NAMES[@]}"; do
      printf '%s    {"name": "%s", "sha256": "%s"}' \
        "$comma" "$patch_name" "$(sha256_file "$PATCH_DIR/$patch_name")"
      comma=$',\n'
    done
    printf '\n  ],\n'
    printf '  "privacy": "No runtime logs, crash dumps, account data, content, URLs, host names, user names, or local paths collected."\n'
    printf '}\n'
  } >"$output/manifest.json"

  plutil -convert xml1 -o /dev/null "$output/manifest.json" \
    || die "generated diagnostics manifest is not valid JSON"

  (
    cd "$output"
    find tdjson tdjson.dSYM manifest.json -type f -print \
      | LC_ALL=C sort \
      | while IFS= read -r file; do shasum -a 256 "$file"; done \
      >SHA256SUMS
  )
  printf 'archive_created=%s\n' "$output"
  printf 'binary_uuid=%s\n' "$binary_uuids"
  printf 'note=archive remains local; no upload was performed\n'
}

command_name="${1:-}"
variant="${2:-relwithdebinfo}"

case "$command_name" in
  audit)
    [[ "$#" -eq 1 ]] || die "audit accepts no additional arguments"
    run_audit
    ;;
  dry-run)
    [[ "$#" -le 2 ]] || die "dry-run accepts at most one variant"
    print_plan "$variant"
    ;;
  configure)
    [[ "$#" -le 2 ]] || die "configure accepts at most one variant"
    configure_variant "$variant"
    ;;
  build)
    [[ "$#" -le 2 ]] || die "build accepts at most one variant"
    build_variant "$variant"
    ;;
  archive)
    [[ "$#" -le 3 ]] || die "archive accepts a variant and optional output directory"
    archive_variant "$variant" "${3:-}"
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    usage >&2
    exit 64
    ;;
esac
