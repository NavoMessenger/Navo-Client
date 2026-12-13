#!/usr/bin/env bash
set -euo pipefail

artifact="${1:?Usage: verify-android-signature.sh APK_OR_AAB REPORT}"
report="${2:?Usage: verify-android-signature.sh APK_OR_AAB REPORT}"
: "${EXPECTED_CERT_SHA256:?Configure the approved Release certificate SHA256}"
if [[ "$artifact" == *.aab ]]; then
  verification="$(jarsigner -J-Duser.language=en -J-Duser.country=US -verify "$artifact")"
  if ! grep -Fxq 'jar verified.' <<< "$verification" ||
     grep -Fqi 'unsigned entries' <<< "$verification"; then
    echo 'AAB signature verification failed.' >&2
    exit 1
  fi
  keytool -printcert -rfc -jarfile "$artifact" > "$report"
else
  signer="$(find "${ANDROID_HOME:?Set ANDROID_HOME}/build-tools" -name apksigner -type f | sort | tail -1)"
  "${signer:?Android SDK build tools must include apksigner}" verify --print-certs-pem "$artifact" > "$report"
fi

python3 - "$report" "$artifact" <<'PY'
import hashlib
import os
from pathlib import Path
import re
import ssl
import sys
import zipfile

report = Path(sys.argv[1]).read_text()
artifact = Path(sys.argv[2])
kind = artifact.suffix[1:].upper()
expected = re.sub(r"[:\s]", "", os.environ["EXPECTED_CERT_SHA256"]).lower()
certificates = re.findall(
    r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", report, re.S
)
fingerprints = {
    hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert)).hexdigest() for cert in certificates
}
if not re.fullmatch(r"[0-9a-f]{64}", expected) or fingerprints != {expected}:
    sys.exit(f"{kind} signing certificate does not match the approved release certificate.")
if "CN=Android Debug" in report:
    sys.exit(f"{kind} uses an Android debug signing certificate.")
print(f"{kind} signing certificate matches the approved release certificate.")

if kind == "AAB":
    with zipfile.ZipFile(artifact) as bundle:
        files = set(bundle.namelist())
        abis = {name.split("/")[2] for name in files if name.startswith("base/lib/") and name.endswith(".so")}
        if abis != {"arm64-v8a", "armeabi-v7a"}:
            sys.exit(f"Unexpected AAB architectures: {', '.join(sorted(abis))}")
        required = {"BundleConfig.pb", "base/manifest/AndroidManifest.xml", "base/dex/classes.dex"}
        required.update(f"base/lib/{abi}/{library}" for abi in abis for library in (
            "libapp.so", "libflutter.so", "libtdjson.so", "libntgcalls.so", "libtwquickjs.so",
        ))
        if missing := required - files:
            sys.exit("Required AAB files missing: " + ", ".join(sorted(missing)))
    print("AAB contains the Android manifest, DEX and native libraries for arm64-v8a and armeabi-v7a.")
PY
