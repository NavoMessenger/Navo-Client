"""Deterministic release metadata for direct installs. No external service."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from urllib.parse import quote

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ROOT = "https://github.com/NavoMessenger/Navo/releases"
TARGETS = {
    "arm64-v8a": "arm64-v8a-release.apk",
    "armeabi-v7a": "armeabi-v7a-release.apk",
    "macos": "macos-arm64.dmg",
    "windows": "windows-setup.exe",
}
LANGUAGES = {"en", "zhHans", "zhHant", "ja", "ko", "de", "es", "fr"}


def automatic_notes():
    # The public build snapshots have generic commit titles. Use the exported
    # changes without disclosing private messages or file names.
    changed = subprocess.check_output(
        ["git", "diff", "--name-only", "HEAD^", "HEAD"], text=True).splitlines()
    areas = {
        "lib/chat": "Chat|聊天|聊天|チャット|채팅|Chats|Chats|Discussions",
        "lib/call": "Calls|通话|通話|通話|통화|Anrufe|Llamadas|Appels",
        "lib/media": "Media|媒体|媒體|メディア|미디어|Medien|Multimedia|Médias",
        "lib/notifications": "Notifications|通知|通知|通知|알림|Benachrichtigungen|Notificaciones|Notifications",
        "lib/settings": "Settings|设置|設定|設定|설정|Einstellungen|Ajustes|Paramètres",
        "lib/update": "Software updates|软件更新|軟體更新|アップデート|업데이트|Softwareupdates|Actualizaciones|Mises à jour",
    }
    affected = [labels.split("|") for prefix, labels in areas.items() if any(f.startswith(prefix) for f in changed)]
    locales = ["en", "zhHans", "zhHant", "ja", "ko", "de", "es", "fr"]
    titles = ["Updated in this release", "本次更新", "本次更新", "更新内容", "업데이트 내용",
              "Neuerungen", "Novedades", "Nouveautés"]
    return {lang: titles[i] + "\n" + "\n".join("• " + area[i] for area in affected)
            if affected else "Navo " + os.environ.get("BUILD_NUMBER", "Release")
            for i, lang in enumerate(locales)}


def release_notes(raw):
    raw = raw.strip()
    if not raw:
        return automatic_notes()
    notes = json.loads(raw) if raw.startswith("{") else {"en": raw}
    if (not notes or not set(notes) <= LANGUAGES or
            any(not isinstance(v, str) or not v.strip() or len(v) > 2000 or
                re.search(r"[\x00-\x08\x0b-\x1f]", v) for v in notes.values())):
        raise ValueError("Invalid update notes")
    return notes


def generate(directory, assets, version, stamp, priority, notes, private, public):
    if priority not in ("normal", "important", "required") or not re.fullmatch(r"\d{1,10}", stamp):
        raise ValueError("Invalid release priority or build")
    prefix = f"navo-{version}+{stamp}-"
    files = {}
    for target, suffix in TARGETS.items():
        name = prefix + suffix
        files[target] = dict(name=name, size=(directory / name).stat().st_size,
                             sha256=assets[name].removeprefix("sha256:"))
    data = dict(schema=1, version=version, build=int(stamp), priority=priority,
                notes=notes, files=files)
    manifest = directory / "update.json"
    manifest.write_bytes(json.dumps(data, sort_keys=True, ensure_ascii=False).encode())
    if manifest.stat().st_size > 65536:
        raise ValueError("Manifest too large")
    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp) / "signing.pem"
        key.write_bytes(private)
        derived = subprocess.check_output(["openssl", "pkey", "-in", key, "-pubout", "-outform", "DER"])
        if len(derived) != 44 or derived[-32:] != base64.b64decode(public, validate=True):
            raise ValueError("Update signing key does not match the pinned public key")

        def sign(path):
            sig = subprocess.check_output(["openssl", "pkeyutl", "-sign", "-rawin",
                                           "-inkey", key, "-in", path])
            if len(sig) != 64:
                raise ValueError("Invalid Ed25519 signature")
            return base64.b64encode(sig).decode()

        (directory / "update.json.sig").write_text(sign(manifest))
        dmg = files["macos"]
        signature = sign(directory / dmg["name"])

    ET.register_namespace("sparkle", SPARKLE)
    ns = "{" + SPARKLE + "}"
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Navo"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Navo {version}"
    ET.SubElement(item, ns + "version").text = stamp
    ET.SubElement(item, ns + "shortVersionString").text = version
    if priority == "required":
        ET.SubElement(item, ns + "criticalUpdate")
    for locale, note in sorted(notes.items(), key=lambda pair: pair[0] != "en"):
        lang = {"zhHans": "zh-Hans", "zhHant": "zh-Hant"}.get(locale, locale)
        ET.SubElement(item, "description", {"{http://www.w3.org/XML/1998/namespace}lang": lang,
                                             ns + "format": "plain-text"}).text = note
    url = f"{ROOT}/download/v{version}-build.{stamp}/" + quote(dmg["name"])
    ET.SubElement(item, "enclosure", {ns + "edSignature": signature}, url=url,
                  length=str(dmg["size"]), type="application/octet-stream")
    ET.ElementTree(rss).write(directory / "appcast.xml", encoding="utf-8", xml_declaration=True)
    for name in ("update.json", "update.json.sig", "appcast.xml"):
        assets[name] = "sha256:" + hashlib.sha256((directory / name).read_bytes()).hexdigest()


def prepare(directory, assets, version, stamp):
    private = os.environ.pop("NAVO_UPDATE_SIGNING_KEY").encode()
    public = re.search(r"updatePublicKey\s*=\s*'([^']+)'",
                       Path("lib/update/update_key.dart").read_text())[1]
    notes = release_notes(os.environ.get("UPDATE_NOTES", ""))
    generate(directory, assets, version, stamp, os.environ.get("UPDATE_PRIORITY", "normal"),
             notes, private, public)
    return notes.get("en", next(iter(notes.values())))
