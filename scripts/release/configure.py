"""Materialize git-ignored platform build configuration from environment variables."""

import base64
import binascii
import os
from pathlib import Path
import re
import sys
import tempfile

FIREBASE = {
    "android": "android/app/google-services.json",
    "ios": "ios/Runner/GoogleService-Info.plist",
    "macos": "macos/Runner/GoogleService-Info.plist",
}


def required(env, name):
    value = env.get(name)
    if not value:
        raise SystemExit(f"Missing environment variable: {name}")
    return value


def decode(name, value):
    try:
        return base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        raise SystemExit(f"Invalid Base64 in {name}") from None


def write_private(path, content, *, replace=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if not replace:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as file:
            file.write(content)
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
        temporary = Path(file.name)
        try:
            file.write(content)
            file.close()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def java_property(value):
    # Gradle reads java.util.Properties; preserve whitespace and literal slashes.
    out = []
    for char in value:
        if char in "\\ \t\r\n\f":
            out.append({"\t": r"\t", "\r": r"\r", "\n": r"\n", "\f": r"\f"}.get(char, "\\" + char))
        elif ord(char) > 127:
            encoded = char.encode("utf-16-be").hex()
            out.extend(r"\u" + encoded[i:i + 4] for i in range(0, len(encoded), 4))
        else:
            out.append(char)
    return "".join(out)


def materialize(platform, env, root=Path("."), *, local=False):
    api_id = required(env, "TELEGRAM_API_ID")
    api_hash = required(env, "TELEGRAM_API_HASH")
    if not re.fullmatch(r"[1-9][0-9]{0,9}", api_id) or not re.fullmatch(
        r"[0-9a-fA-F]{32}", api_hash
    ):
        raise SystemExit("Invalid Telegram API credentials")
    outputs = {}
    if platform in FIREBASE:
        name = "FIREBASE_CONFIG_B64"
        target = FIREBASE[platform]
        if env.get(name) or not (local and (root / target).is_file()):
            outputs[target] = decode(name, required(env, name))
    if platform == "android" and env.get("ANDROID_KEYSTORE_BASE64"):
        outputs["android/app/upload-keystore.jks"] = decode(
            "ANDROID_KEYSTORE_BASE64", env["ANDROID_KEYSTORE_BASE64"]
        )
        password = required(env, "ANDROID_KEYSTORE_PASSWORD")
        properties = {
            "storePassword": password,
            "keyPassword": env.get("ANDROID_KEY_PASSWORD") or password,
            "keyAlias": required(env, "ANDROID_KEY_ALIAS"),
            "storeFile": "upload-keystore.jks",
        }
        outputs["android/key.properties"] = "".join(
            f"{key}={java_property(value)}\n" for key, value in properties.items()
        ).encode("ascii")
    if not local and env.get("NAVO_CLIENT_ENV_B64"):
        outputs[".env"] = decode("NAVO_CLIENT_ENV_B64", env["NAVO_CLIENT_ENV_B64"])
    outputs["lib/config/secrets.dart"] = (
        "class Secrets {\n"
        f"  static const int apiId = {api_id};\n"
        f"  static const String apiHash = '{api_hash}';\n"
        "  static bool get isConfigured => true;\n"
        "}\n"
    ).encode()
    for path, content in outputs.items():
        write_private(root / path, content, replace=local)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in {*FIREBASE, "windows"}:
        sys.exit("Usage: configure.py android|ios|macos|windows")
    materialize(sys.argv[1], os.environ)
