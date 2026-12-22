"""Run with python3 scripts/release/test_update_feed.py and OpenSSL 3."""
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

import update_feed

spec = importlib.util.spec_from_file_location("publish", Path(__file__).with_name("publish-github.py"))
publish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publish)


class TestFeed(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)
        self.version, self.stamp = "4.10.1", "26122215"
        self.key = subprocess.check_output(["openssl", "genpkey", "-algorithm", "Ed25519"])
        public = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"], input=self.key)
        self.pub = base64.b64encode(public[-32:]).decode()
        (self.directory / "pub.der").write_bytes(public)
        prefix = f"navo-{self.version}+{self.stamp}-"
        for suffix in publish.SUFFIXES:
            (self.directory / (prefix + suffix)).write_bytes(b"test artifact")
        self.dmg = prefix + "macos-arm64.dmg"
        digest = hashlib.sha256(b"test artifact").hexdigest()
        (self.directory / (self.dmg + ".sha256")).write_text(f"{digest}  {self.dmg}")
        self.assets = publish.packages(self.directory, self.version, self.stamp)

    def verify(self, name, signature):
        (self.directory / "sig").write_bytes(base64.b64decode(signature))
        subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-inkey", "pub.der",
                        "-keyform", "DER", "-in", name, "-sigfile", "sig"], cwd=self.directory, check=True)

    def generate(self):
        update_feed.generate(self.directory, self.assets, self.version, self.stamp, "required",
                             {"zhHans": "修复 < &", "en": "New build"}, self.key, self.pub)

    def test_assets(self):
        self.generate()
        digests = self.assets.copy()
        self.generate()
        self.assertEqual(digests, self.assets)
        self.assertEqual(len(digests), len(publish.SUFFIXES) + 3)
        self.verify("update.json", (self.directory / "update.json.sig").read_text())
        manifest = json.loads((self.directory / "update.json").read_bytes())
        self.assertEqual(set(manifest["files"]), set(update_feed.TARGETS))
        self.assertEqual(manifest["build"], int(self.stamp))
        item = ET.parse(self.directory / "appcast.xml").find("./channel/item")
        namespace = "{" + update_feed.SPARKLE + "}"
        self.assertIsNotNone(item.find(namespace + "criticalUpdate"))
        self.assertEqual(item.findtext(namespace + "version"), self.stamp)
        self.assertIn("%2B", item.find("enclosure").get("url"))
        self.verify(self.dmg, item.find("enclosure").get(namespace + "edSignature"))

    def test_invalid_input(self):
        self.pub = base64.b64encode(bytes(32)).decode()
        with self.assertRaises(ValueError):
            self.generate()
        for value in ["{}", '{"bad":"x"}', '{"en":12}', '{"ja":""}']:
            with self.assertRaises(ValueError):
                update_feed.release_notes(value)
        self.assertEqual(update_feed.release_notes("Hello"), {"en": "Hello"})
        self.assertEqual(update_feed.release_notes('{"ja":"更新"}'), {"ja":"更新"})


if __name__ == "__main__":
    unittest.main()
