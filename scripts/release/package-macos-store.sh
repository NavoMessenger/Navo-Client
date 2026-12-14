#!/usr/bin/env bash
set -euo pipefail
app="${1:?Missing app path}"
profile="${2:?Missing Mac App Store profile path}"
package="${3:?Missing package destination}"
team="${4:?Missing Apple team ID}"
bundle_id="${5:?Missing bundle ID}"

umask 077
scratch=$(mktemp -d "${TMPDIR:-/tmp}/navo-store-signing.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
security cms -D -i "$profile" > "$scratch/profile.plist"
security find-identity -v -p codesigning > "$scratch/identities"
identity=$(python3 - "$scratch" "$team" "$bundle_id" <<'PY'
from datetime import datetime, timezone
import hashlib
from pathlib import Path
import plistlib
import re
import sys

scratch = Path(sys.argv[1])
team, bundle_id = sys.argv[2:]
profile = plistlib.loads((scratch / "profile.plist").read_bytes())
entitlements = profile.get("Entitlements", {})
app_id = entitlements.get("com.apple.application-identifier", "")
prefixes = profile.get("ApplicationIdentifierPrefix", [])
expiration = profile.get("ExpirationDate")
if (
    team not in profile.get("TeamIdentifier", [])
    or app_id not in {f"{prefix}.{bundle_id}" for prefix in prefixes}
    or entitlements.get("com.apple.developer.aps-environment") != "production"
    or entitlements.get("get-task-allow")
    or entitlements.get("com.apple.security.get-task-allow")
    or profile.get("ProvisionedDevices")
    or profile.get("ProvisionsAllDevices")
    or expiration is None
    or expiration.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc)
):
    sys.exit(f"An unexpired Mac App Store profile with production APNs for {bundle_id} is required.")

certificates = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get("DeveloperCertificates", [])}
identities = re.findall(r'\b([A-F0-9]{40}) "(?:Apple Distribution|3rd Party Mac Developer Application):',
                        (scratch / "identities").read_text())
identity = next((item for item in identities if item in certificates), None)
if identity is None:
    sys.exit("The Mac App Store profile does not match an installed distribution identity.")

signing = plistlib.loads(Path("macos/Runner/Release.entitlements").read_bytes())
prefix = app_id.removesuffix(bundle_id)
signing["keychain-access-groups"] = [
    group.replace("$(AppIdentifierPrefix)", prefix)
    for group in signing["keychain-access-groups"]
]
signing["com.apple.application-identifier"] = app_id
signing["com.apple.developer.team-identifier"] = team
(scratch / "entitlements.plist").write_bytes(plistlib.dumps(signing))
print(identity)
PY
)

installer=$(security find-certificate -c '3rd Party Mac Developer Installer:' |
  sed -n 's/.*"labl"<blob>="\(3rd Party Mac Developer Installer: .*\)"$/\1/p')
: "${installer:?Missing Mac Installer Distribution identity}"
cp "$profile" "$app/Contents/embedded.provisionprofile"
bash scripts/fix-macos-app-bundle.sh "$app" --sign "$identity" \
  --entitlements "$scratch/entitlements.plist" --hardened-runtime
productbuild --component "$app" /Applications --sign "$installer" "$package"
pkgutil --check-signature "$package" > "$scratch/package-signature.txt"
grep -F -- "$installer" "$scratch/package-signature.txt"
