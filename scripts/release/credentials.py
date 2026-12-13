#!/usr/bin/env python3
"""Configure local packaging and sync its credentials to GitHub Actions."""

import argparse
import base64
from getpass import getpass
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit

import configure

ROOT = Path(__file__).resolve().parents[2]
STORE = ROOT / ".env.release"
SHARED = (
    "TELEGRAM_API_ID", "TELEGRAM_API_HASH",
    "SENTRY_AUTH_TOKEN", "SENTRY_ORG", "SENTRY_PROJECT", "SENTRY_URL",
)
LOCAL_ONLY = ("NAVO_NVIDIA_API_KEY",)
SCOPES = {
    "android": (
        "FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64", "ANDROID_KEYSTORE_BASE64",
        "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD",
        "TELEGRAM_BOT_TOKEN", "TELEGRAM_CI_CHANNEL", "ANDROID_RELEASE_CERT_SHA256",
    ),
    "ios": (
        "FIREBASE_IOS_GOOGLESERVICE_INFO_PLIST_B64", "IOS_CERTIFICATE_B64",
        "IOS_CERTIFICATE_PASSWORD", "IOS_PROVISIONING_PROFILE_B64",
    ),
    "macos": (
        "FIREBASE_MACOS_GOOGLESERVICE_INFO_PLIST_B64", "MACOS_CERTIFICATE_B64",
        "MACOS_CERTIFICATE_PASSWORD", "MACOS_APNS_PROFILE_B64",
        "APPLE_NOTARY_KEY_B64", "APPLE_NOTARY_KEY_ID", "APPLE_NOTARY_ISSUER",
    ),
    "windows": ("WINDOWS_CERTIFICATE_B64", "WINDOWS_CERTIFICATE_PASSWORD"),
}
FILES = {
    "FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64": "android/app/google-services.json",
    "FIREBASE_IOS_GOOGLESERVICE_INFO_PLIST_B64": "ios/Runner/GoogleService-Info.plist",
    "FIREBASE_MACOS_GOOGLESERVICE_INFO_PLIST_B64": "macos/Runner/GoogleService-Info.plist",
    "ANDROID_KEYSTORE_BASE64": "android/app/upload-keystore.jks",
}
GITHUB_NAMES = {
    "FIREBASE_IOS_GOOGLESERVICE_INFO_PLIST_B64": "FIREBASE_CONFIG_B64",
    "FIREBASE_MACOS_GOOGLESERVICE_INFO_PLIST_B64": "FIREBASE_CONFIG_B64",
    "IOS_CERTIFICATE_B64": "APPLE_CERTIFICATE_B64",
    "IOS_CERTIFICATE_PASSWORD": "APPLE_CERTIFICATE_PASSWORD",
    "MACOS_CERTIFICATE_B64": "APPLE_CERTIFICATE_B64",
    "MACOS_CERTIFICATE_PASSWORD": "APPLE_CERTIFICATE_PASSWORD",
}
KEYS = set(SHARED).union(LOCAL_ONLY, *SCOPES.values())
CLIENT_KEYS = {
    "ENABLE_ADS", "ENABLE_ANALYTICS", "STORE_CHANNEL",
    "NAVO_PLUS_SALES_ENABLED", "NAVO_PLUS_PLAY_BILLING", "NAVO_PLUS_ENVIRONMENT",
    "NAVO_RESOURCE_URL", "NAVO_RESOURCE_ANON_KEY", "REVIEW_RELAY",
    *(f"NAVO_GROUP_CALLS_{platform}" for platform in ("ANDROID", "IOS", "MACOS", "WINDOWS")),
    *(f"ADMOB_{platform}_{kind}" for platform in ("ANDROID", "IOS") for kind in (
        "APP_ID", "NATIVE_UNIT_ID", "BOT_BANNER_UNIT_ID",
        "VIDEO_INTERSTITIAL_UNIT_ID", "MEDIA_INTERSTITIAL_UNIT_ID",
    )),
}


def parse_dotenv(text):
    values = {}
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("export "):
            line = line[7:].lstrip()
        name, sep, value = line.partition("=")
        name, value = name.strip(), value.strip()
        if sep and re.fullmatch(r"[A-Z][A-Z0-9_]*", name):
            if len(value) >= 2 and value[0] in ("'", '"') and value[-1] == value[0]:
                value = value[1:-1]
            values[name] = value
    return values


def configured(value):
    return bool(value) and not (value.startswith("<") and value.endswith(">"))


def read_values(path):
    if not path.is_file():
        return {}
    return {
        name: value for name, value in parse_dotenv(path.read_text(encoding="utf-8")).items()
        if name in KEYS and configured(value)
    }


def prepare_client_env(path, template):
    if not path.exists():
        configure.write_private(path, template.encode())
        return parse_dotenv(template)
    original = path.read_text(encoding="utf-8")
    values = parse_dotenv(original)
    missing = {key: value for key, value in parse_dotenv(template).items() if key not in values}
    if missing:
        additions = "".join(f"{key}={value}\n" for key, value in missing.items())
        separator = "\n" if original and not original.endswith("\n") else ""
        configure.write_private(path, (original + separator + "\n" + additions).encode(), replace=True)
    return {**values, **missing}


def is_client_resource_key(value):
    if re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", value):
        return True
    try:
        _, payload, _ = value.split(".")
        claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        return isinstance(claims, dict) and claims.get("role") == "anon"
    except (ValueError, UnicodeError):
        return False


def sync_client_env(repo, values):
    client = {
        key: value for key, value in values.items()
        if key in CLIENT_KEYS and configured(value)
    }
    if not client:
        raise SystemExit("No client configuration to sync.")
    for key in ("NAVO_RESOURCE_URL", "REVIEW_RELAY"):
        if key in client:
            url = urlsplit(client[key])
            if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
                raise SystemExit(f"{key} must be a plain HTTPS URL for the client.")
    resource_key = client.get("NAVO_RESOURCE_ANON_KEY")
    if resource_key and not is_client_resource_key(resource_key):
        raise SystemExit("NAVO_RESOURCE_ANON_KEY must be a Supabase publishable or anon key.")
    dotenv = "".join(f'{key}="{value}"\n' for key, value in sorted(client.items()))
    subprocess.run(
        ["gh", "secret", "set", "NAVO_CLIENT_ENV_B64", "--repo", repo],
        input=base64.b64encode(dotenv.encode()),
        check=True,
    )
    print(f"Set NAVO_CLIENT_ENV_B64 ({len(client)} client settings, repository)")


def load():
    return {
        **read_values(ROOT / ".env"),
        **read_values(STORE),
        **{key: os.environ[key] for key in KEYS if os.environ.get(key)},
    }


def read_file(path):
    if not path.is_file() or path.stat().st_size == 0:
        raise SystemExit(f"File missing or empty: {path}")
    return base64.b64encode(path.read_bytes()).decode("ascii")


def init(platforms):
    values = load()
    for key in (*SHARED, *LOCAL_ONLY, *(key for p in platforms for key in SCOPES[p])):
        if key.endswith(("_B64", "_BASE64")):
            default = ROOT / FILES[key] if key in FILES else None
            hint = "configured; Enter keeps it" if key in values else (
                f"Enter uses {FILES[key]}" if default and default.is_file() else "Enter skips"
            )
            path = input(f"{key} file ({hint}): ").strip()
            if path:
                values[key] = read_file(Path(path).expanduser())
            elif key not in values and default and default.is_file():
                values[key] = read_file(default)
        else:
            hint = "configured; Enter keeps it" if key in values else "Enter skips"
            value = getpass(f"{key} ({hint}): ")
            if value:
                if "\n" in value or "\r" in value:
                    raise SystemExit(f"Expected a single-line value for {key}")
                values[key] = value
    # Double quotes protect whitespace; the parser never interprets shell syntax.
    content = "".join(f'{key}="{values[key]}"\n' for key in sorted(values))
    configure.write_private(STORE, content.encode(), replace=True)
    print(f"Saved {len(values)} entries to ignored .env.release")


def sync(platforms, repo, values):
    targets = [(None, SHARED)] + [(p, SCOPES[p]) for p in platforms]
    for platform, keys in targets:
        for key in keys:
            value = values.get(key)
            if not value:
                continue
            variable = key == "ANDROID_RELEASE_CERT_SHA256"
            command = ["gh", "variable" if variable else "secret", "set",
                       GITHUB_NAMES.get(key, key), "--repo", repo]
            if platform and platform != "android":
                command += ["--env", f"release-{platform}"]
            subprocess.run(command, input=value.encode(), check=True)
            print(f"Set {GITHUB_NAMES.get(key, key)} ({'release-' + platform if platform and platform != 'android' else 'repository'})")


def command(args, env, **kwargs):
    return subprocess.run(args, cwd=ROOT, env=env, check=True, **kwargs)


def packaging_environment(env):
    return {
        key: value for key, value in env.items()
        if key not in KEYS or key in LOCAL_ONLY
        if key not in GITHUB_NAMES.values()
    }


def build(platform, args, values):
    platform_keys = (*SHARED, *LOCAL_ONLY, *SCOPES[platform])
    env = dict(os.environ, **{key: values[key] for key in platform_keys if key in values})
    for key in SCOPES[platform]:
        if key not in values:
            continue
        name = "FIREBASE_CONFIG_B64" if key.startswith("FIREBASE_") else GITHUB_NAMES.get(key, key)
        env[name] = values[key]
    configure.materialize(platform, env, ROOT, local=True)
    args = list(args[1:] if args[:1] == ["--"] else args)
    if platform == "android" and values.get("ANDROID_KEYSTORE_BASE64"):
        env["NAVO_REQUIRE_RELEASE_SIGNING"] = "1"
    package = ["dart", "run", "setup.dart", platform, *args]
    if platform in {"ios", "macos"} and env.get("APPLE_CERTIFICATE_B64"):
        build_apple(platform, package, env)
    elif platform == "windows" and env.get("WINDOWS_CERTIFICATE_B64"):
        signing = packaging_environment(env)
        for key in SCOPES["windows"]:
            if key in env:
                signing[key] = env[key]
        command(
            ["pwsh", "-NoProfile", "-File", "scripts/release/windows-build.ps1", *package], signing
        )
    else:
        command(package, packaging_environment(env))
    if env.get("SENTRY_AUTH_TOKEN") and not any(
        arg in {"--out=native"} or (arg == "--out" and args[i + 1:i + 2] == ["native"])
        for i, arg in enumerate(args)
    ):
        sentry = packaging_environment(env)
        sentry.update({key: value for key, value in values.items() if key.startswith("SENTRY_")})
        command([sys.executable, "scripts/release/sentry-symbols.py", platform], sentry)


def build_apple(platform, package, env):
    if sys.platform != "darwin":
        raise SystemExit("Apple packaging requires macOS.")
    project = ROOT / "ios/Runner.xcodeproj/project.pbxproj"
    original = project.read_bytes() if platform == "ios" else None
    original_search = shlex.split(command(
        ["security", "list-keychains", "-d", "user"], env, capture_output=True, text=True
    ).stdout)
    original_default = shlex.split(command(
        ["security", "default-keychain", "-d", "user"], env, capture_output=True, text=True
    ).stdout)
    with tempfile.TemporaryDirectory(prefix="navo-signing-") as directory:
        temp = Path(directory)
        env = dict(env, RUNNER_TEMP=directory)
        restore_profile = None
        try:
            identity = "Apple Distribution:" if platform == "ios" else "Developer ID Application:"
            command(["bash", "scripts/release/apple-keychain.sh", identity], env)
            if platform == "ios":
                encoded = configure.required(env, "IOS_PROVISIONING_PROFILE_B64")
                profile = temp / "release.mobileprovision"
                profile.write_bytes(configure.decode("IOS_PROVISIONING_PROFILE_B64", encoded))
                decoded = temp / "profile.plist"
                with decoded.open("wb") as file:
                    command(["security", "cms", "-D", "-i", str(profile)], env, stdout=file)
                options = temp / "export.plist"
                uuid = command(["ruby", "scripts/release/ios-signing.rb", str(decoded), str(options)],
                               env, capture_output=True, text=True).stdout.strip()
                target = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles" / f"{uuid}.mobileprovision"
                restore_profile = (target, target.read_bytes() if target.exists() else None)
                configure.write_private(target, profile.read_bytes(), replace=True)
                env["NAVO_IOS_EXPORT_OPTIONS"] = str(options)
            else:
                if env.get("APPLE_NOTARY_KEY_B64"):
                    key = temp / "notary.p8"
                    key.write_bytes(configure.decode("APPLE_NOTARY_KEY_B64", env["APPLE_NOTARY_KEY_B64"]))
                    command(["xcrun", "notarytool", "store-credentials", "navo-release-env", "--key", str(key),
                             "--key-id", configure.required(env, "APPLE_NOTARY_KEY_ID"),
                             "--issuer", configure.required(env, "APPLE_NOTARY_ISSUER")], env)
                    package += ["--notarize", "--notary-profile=navo-release-env"]
                if env.get("MACOS_APNS_PROFILE_B64"):
                    profile = temp / "release.provisionprofile"
                    profile.write_bytes(configure.decode("MACOS_APNS_PROFILE_B64", env["MACOS_APNS_PROFILE_B64"]))
                    package += ["--apns-profile", str(profile)]
            command(package, packaging_environment(env))
        finally:
            if original is not None and project.read_bytes() != original:
                project.write_bytes(original)
            if restore_profile:
                target, contents = restore_profile
                if contents is None:
                    target.unlink(missing_ok=True)
                else:
                    configure.write_private(target, contents, replace=True)
            for args in (
                ["security", "list-keychains", "-d", "user", "-s", *original_search],
                ["security", "default-keychain", "-d", "user", "-s", *original_default],
                ["security", "delete-keychain", str(temp / "navo-release.keychain-db")],
            ):
                if args[1] == "delete-keychain" and not Path(args[2]).exists():
                    continue
                subprocess.run(args, cwd=ROOT, env=env, check=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    for name in ("init", "sync"):
        operation = sub.add_parser(name)
        operation.add_argument("--platform", choices=[*SCOPES, "all"], default="all")
        operation.add_argument("--repo", required=name == "sync")
    client = sub.add_parser("client-env", help="Complete .env and optionally sync client settings")
    client.add_argument("--repo", help="Sync the client settings to a GitHub repository")
    package = sub.add_parser("run")
    package.add_argument("platform", choices=SCOPES)
    package.add_argument("args", nargs=argparse.REMAINDER)
    sentry = sub.add_parser("sentry")
    sentry.add_argument("args", nargs=argparse.REMAINDER)
    opts = parser.parse_args()
    if opts.action in {"init", "sync"}:
        platforms = list(SCOPES) if opts.platform == "all" else [opts.platform]
        if opts.action == "init":
            init(platforms)
        if opts.repo:
            sync(platforms, opts.repo, load())
    elif opts.action == "client-env":
        values = prepare_client_env(ROOT / ".env", (ROOT / ".env.example").read_text(encoding="utf-8"))
        print("Client settings are present in .env. Existing values were preserved.")
        if opts.repo:
            sync_client_env(opts.repo, values)
    elif opts.action == "run":
        build(opts.platform, opts.args, load())
    else:
        args = opts.args[1:] if opts.args[:1] == ["--"] else opts.args
        env = dict(os.environ, **load())
        configure.required(env, "SENTRY_AUTH_TOKEN")
        command(["sentry-cli", *args], env)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError:
        # CLI argv may contain credentials. Never include it in the error.
        sys.exit("A packaging command failed. See the command output for details.")
