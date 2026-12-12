#!/usr/bin/env bash
set -euo pipefail

apk="${1:?Usage: verify-android-signature.sh APK REPORT}"
report="${2:?Usage: verify-android-signature.sh APK REPORT}"
: "${EXPECTED_CERT_SHA256:?Configure the approved Release certificate SHA256}"
signer="$(find "${ANDROID_HOME:?Set ANDROID_HOME}/build-tools" -name apksigner -type f | sort | tail -1)"
"${signer:?Android SDK build tools must include apksigner}" verify --print-certs-pem "$apk" > "$report"

python3 - "$report" <<'PY'
import hashlib
import os
from pathlib import Path
import re
import ssl
import sys

report = Path(sys.argv[1]).read_text()
expected = re.sub(r"[:\s]", "", os.environ["EXPECTED_CERT_SHA256"]).lower()
certificates = re.findall(
    r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", report, re.S
)
fingerprints = {
    hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert)).hexdigest() for cert in certificates
}
if not re.fullmatch(r"[0-9a-f]{64}", expected) or fingerprints != {expected}:
    sys.exit("APK signing certificate does not match the approved release certificate.")
if "CN=Android Debug" in report:
    sys.exit("APK uses an Android debug signing certificate.")
print("APK signing certificate matches the approved release certificate.")
PY
