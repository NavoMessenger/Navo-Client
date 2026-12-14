#!/usr/bin/env bash
# Retry only Maven Central transport failures. Verification runs separately.
set -euo pipefail
log=$(mktemp)
init_dir="${GRADLE_USER_HOME:-$HOME/.gradle}/init.d"
mirror=
cleanup() {
  rm -f "$log"
  if [[ -n "$mirror" ]]; then rm -f "$mirror"; fi
}
trap cleanup EXIT

for attempt in 1 2 3; do
  if dart buildscripts/setup.dart android "$@" 2>&1 | tee "$log"; then
    exit 0
  else
    result=("${PIPESTATUS[@]}")
    status=${result[0]}
    if (( result[1] != 0 )); then exit "${result[1]}"; fi
  fi
  if (( attempt == 3 )) ||
     ! grep -Eq '(repo\.maven\.apache\.org/.*Received status code (429|50[0234])\b|Could not (GET|HEAD|download|resolve|find resource).*maven-central\.storage-download\.googleapis\.com/maven2/)' "$log"; then
    exit "$status"
  fi
  if (( attempt == 1 )); then
    mkdir -p "$init_dir"
    mirror=$(mktemp "$init_dir/navo-XXXXXXXX.gradle")
    cp scripts/release/central-mirror.init.gradle "$mirror"
    delay=$((30 + RANDOM % 31))
    source_name="Google's Maven Central mirror"
  else
    rm -f "$mirror"
    mirror=
    delay=$((90 + RANDOM % 31))
    source_name="Maven Central"
  fi
  echo "::warning::Dependency download failed. Retrying with $source_name in ${delay}s."
  sleep "$delay"
done
