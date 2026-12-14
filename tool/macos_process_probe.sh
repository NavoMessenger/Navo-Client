#!/bin/bash
# Run a disposable Release copy with empty TDLib slots. The original bundle,
# preferences and account files are never opened by the probe.
set -euo pipefail
if [[ $# -ne 2 || ! -x "$1/Contents/MacOS/Navo" || ! "$2" =~ ^[1-6]$ ]]; then
  echo "usage: bash tool/macos_process_probe.sh /path/to/Navo.app <1-6>" >&2
  exit 64
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/navo-resource.XXXXXXXX")
domain="im.navo.processprobe.$(uuidgen | tr '[:upper:]' '[:lower:]')"
app="$work/Navo.app"
pid=""
cleanup() {
  if [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  defaults delete "$domain" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
ditto "$1" "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $domain" "$app/Contents/Info.plist"
codesign --force --deep --sign - "$app" >/dev/null
slots=()
for ((i=0; i<$2; i++)); do slots+=("$i"); done
defaults write "$domain" flutter.drachma.accountSlots -array "${slots[@]}"
home="$work/home"
mkdir -p "$home/Library/Application Support" "$home/Library/Caches"
# Navo ignores secondary slots without a binlog. Let TDLib initialize each
# empty log in this disposable home. Never reuse a real account database.
for ((i=1; i<$2; i++)); do
  db="$home/Library/Application Support/$domain/tdlib/account-$i"
  mkdir -p "$db"
  touch "$db/td.binlog"
done
HOME="$home" CFFIXED_USER_HOME="$home" NAVO_ALLOW_DUPLICATE_INSTANCE=1 \
  "$app/Contents/MacOS/Navo" >"$work/log" 2>&1 &
pid=$!
sleep 16
threads=$(ps -M -p "$pid" | awk 'END { print NR-1 }')
vmmap -summary "$pid" >"$work/summary"
grep -F '"phase":"tdlib_configuration_ready"' "$work/log" | grep -Fq "\"configured_slot_count\":$2," || {
  echo "Unexpected TDLib client configuration" >&2
  exit 1
}
grep -F '"phase":"final_route"' "$work/log" | grep -Fq '"route":"onboarding"' || {
  echo "Unexpected initial route" >&2
  exit 1
}
printf 'slots=%s route=onboarding sample=16s threads=%s\n' "$2" "$threads"
grep 'Physical footprint' "$work/summary"
