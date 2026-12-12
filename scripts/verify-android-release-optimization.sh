#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
aab_path="${1:-$repo_root/build/app/outputs/bundle/release/app-release.aab}"
mapping_dir="${2:-$repo_root/build/app/outputs/mapping/release}"
native_symbols="${3:-$repo_root/build/app/outputs/native-debug-symbols/release/native-debug-symbols.zip}"

if [[ ! -s "$aab_path" ]]; then
  echo "Missing release AAB: $aab_path" >&2
  exit 1
fi

for artifact in mapping.txt configuration.txt usage.txt resources.txt; do
  if [[ ! -s "$mapping_dir/$artifact" ]]; then
    echo "Missing R8/resource-shrinker artifact: $mapping_dir/$artifact" >&2
    exit 1
  fi
done

if [[ ! -s "$native_symbols" ]]; then
  echo "Missing native debug symbols: $native_symbols" >&2
  exit 1
fi

python3 - "$aab_path" <<'PY'
import hashlib
import json
import sys
import zipfile

aab = sys.argv[1]
metadata_name = "BUNDLE-METADATA/com.android.tools/r8.json"
with zipfile.ZipFile(aab) as bundle:
    names = set(bundle.namelist())
    if metadata_name not in names:
        raise SystemExit(f"Missing {metadata_name}; Release was not processed by R8")
    metadata = json.loads(bundle.read(metadata_name))
    dex_names = sorted(name for name in names if name.endswith(".dex") and "/dex/" in name)
    if not dex_names:
        raise SystemExit("AAB contains no DEX files")
    actual = {hashlib.sha256(bundle.read(name)).hexdigest() for name in dex_names}

dex_metadata = metadata.get("dexFiles") or []
reported = {entry.get("checksum") for entry in dex_metadata if entry.get("checksum")}
if not reported:
    raise SystemExit("r8.json contains no DEX checksums")
if not reported.issubset(actual):
    raise SystemExit(
        "r8.json contains a DEX checksum that is absent from the AAB "
        f"(actual={len(actual)}, reported={len(reported)})"
    )

options = metadata.get("options") or {}
for option in (
    "isObfuscationEnabled",
    "isOptimizationsEnabled",
    "isShrinkingEnabled",
):
    if options.get(option) is not True:
        raise SystemExit(f"R8 option is not enabled: {option}")
if options.get("isProGuardCompatibilityModeEnabled") is True:
    raise SystemExit("R8 is unexpectedly running in ProGuard compatibility mode")

resource_optimization = metadata.get("resourceOptimization") or {}
if resource_optimization.get("isOptimizedShrinkingEnabled") is not True:
    raise SystemExit("Optimized resource shrinking is not enabled")

has_startup_dex = any(entry.get("startup") is True for entry in dex_metadata)
if not has_startup_dex:
    warning = (
        "WARNING: r8.json has no startup-optimized DEX. R8 itself is valid, "
        "but Startup Profile layout optimization is not active."
    )
    if __import__("os").environ.get("NAVO_REQUIRE_STARTUP_PROFILE") == "1":
        raise SystemExit(warning)
    print(warning, file=sys.stderr)

stats = metadata.get("stats") or {}
optimized = {
    "obfuscated": 100.0 - float(stats.get("noObfuscationPercentage", 100.0)),
    "optimized": 100.0 - float(stats.get("noOptimizationPercentage", 100.0)),
    "shrunk": 100.0 - float(stats.get("noShrinkingPercentage", 100.0)),
}

print(
    "R8 verification passed: "
    f"{len(dex_names)} DEX file(s), {len(reported)} R8-managed checksum(s) match; "
    f"obfuscated={optimized['obfuscated']:.2f}%, "
    f"optimized={optimized['optimized']:.2f}%, "
    f"shrunk={optimized['shrunk']:.2f}%, "
    f"startup_dex={'yes' if has_startup_dex else 'no'}"
)
PY

echo "Mapping and shrinker artifacts: $mapping_dir"
echo "Native debug symbols: $native_symbols"
