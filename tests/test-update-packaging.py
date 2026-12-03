import base64
import importlib.util
import hashlib
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def module(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / (name + ".py"))
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


metadata = module("write-app-info")
updates = module("prepare-update")
signing_kit = module("make-signing-kit")


class UpdatePackagingTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / "updates").mkdir()
        (self.root / ".build").mkdir()
        (self.root / "VERSION").write_text("0.2.0-alpha.1\n")
        (self.root / "BUILD_NUMBER").write_text("200001\n")
        (self.root / "updates/public-key.txt").write_text("")
        self.key = base64.b64encode(bytes(range(32))).decode()
        self.signature = base64.b64encode(bytes(range(64))).decode()
        self.feed = self.root / "updates/appcast.xml"
        self.feed.write_text('<rss version="2.0"><channel><title>Test updates</title></channel></rss>')

    def archive(self, info):
        path = self.root / ("SteamMacManager-" + info["SMMReleaseVersion"] + "-arm64.zip")
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("Steam Mac Manager.app/Contents/Info.plist", plistlib.dumps(info))
        return path

    def test_development_without_key_does_not_enable_updater(self):
        info = metadata.metadata(self.root)
        self.assertNotIn("SUPublicEDKey", info)
        self.assertEqual(info["CFBundleVersion"], "200001")
        self.assertEqual(info["CFBundleShortVersionString"], "0.2.0")

    def test_stable_requires_key_and_local_key_must_match(self):
        (self.root / "VERSION").write_text("0.2.0")
        with self.assertRaises(ValueError):
            metadata.metadata(self.root)
        (self.root / "updates/public-key.txt").write_text(self.key)
        info = metadata.metadata(self.root)
        self.assertIn("/main/updates/", info["SUFeedURL"])
        (self.root / ".build/update-public-key.txt").write_text(base64.b64encode(bytes(32)).decode())
        with self.assertRaises(ValueError):
            metadata.metadata(self.root)

    def test_preview_feed_matches_exact_bundle_and_signature(self):
        (self.root / "updates/public-key.txt").write_text(self.key)
        info = metadata.metadata(self.root)
        self.assertTrue(info["SUVerifyUpdateBeforeExtraction"])
        self.assertTrue(info["SURequireSignedFeed"])
        self.assertFalse(info["SUSendProfileInfo"])
        archive = self.archive(info)
        notes = '<h2>Changes</h2><p>Names &amp; prefixes.</p>'
        document = updates.prepare(archive, self.key, self.signature, self.feed, notes)
        item = document.getroot().find("channel/item")
        ns = "{" + updates.SPARKLE + "}"
        self.assertEqual(item.findtext(ns + "channel"), "preview")
        self.assertEqual(item.findtext(ns + "version"), "200001")
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get(ns + "edSignature"), self.signature)
        self.assertEqual(int(enclosure.get("length")), archive.stat().st_size)
        self.assertTrue(enclosure.get("url").endswith("/v0.2.0-alpha.1/" + archive.name))
        self.assertTrue(item.findtext("description").startswith(notes))
        document.write(self.feed)
        with self.assertRaises(ValueError):
            updates.prepare(archive, self.key, self.signature, self.feed)

    def test_wrong_key_or_filename_is_rejected(self):
        (self.root / "updates/public-key.txt").write_text(self.key)
        archive = self.archive(metadata.metadata(self.root))
        with self.assertRaises(ValueError):
            updates.prepare(archive, "another key", self.signature, self.feed)
        wrong = archive.with_name("other.zip")
        archive.rename(wrong)
        with self.assertRaises(ValueError):
            updates.prepare(wrong, self.key, self.signature, self.feed)

    def test_stable_feed_has_no_preview_channel(self):
        (self.root / "VERSION").write_text("0.2.0")
        (self.root / "BUILD_NUMBER").write_text("200100")
        (self.root / "updates/public-key.txt").write_text(self.key)
        archive = self.archive(metadata.metadata(self.root))
        item = updates.prepare(archive, self.key, self.signature, self.feed).getroot().find("channel/item")
        ns = "{" + updates.SPARKLE + "}"
        self.assertIsNone(item.find(ns + "channel"))
        self.assertEqual(item.findtext(ns + "version"), "200100")
        self.assertTrue(item.find("enclosure").get("url").endswith("/v0.2.0/" + archive.name))

    def test_signing_kit_rejects_changed_bytes_and_wrong_build(self):
        (self.root / "VERSION").write_text("0.2.0")
        (self.root / "BUILD_NUMBER").write_text("200100")
        (self.root / "updates/public-key.txt").write_text(self.key)
        info = metadata.metadata(self.root)
        archive = self.archive(info)
        checksum = archive.with_suffix(".zip.sha256")
        def record_checksum():
            checksum.write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "  " + archive.name + "\n")
        record_checksum()
        self.assertEqual(signing_kit.validate_archive(self.root, archive), ("0.2.0", checksum))
        archive.write_bytes(archive.read_bytes() + b"changed")
        with self.assertRaises(ValueError):
            signing_kit.validate_archive(self.root, archive)
        info["CFBundleVersion"] = "200004"
        archive = self.archive(info)
        record_checksum()
        with self.assertRaises(ValueError):
            signing_kit.validate_archive(self.root, archive)
        info["CFBundleVersion"] = "200100"
        info["SUFeedURL"] = info["SUFeedURL"].replace("/main/", "/release/0.2.0/")
        archive = self.archive(info)
        record_checksum()
        with self.assertRaises(ValueError):
            signing_kit.validate_archive(self.root, archive)


if __name__ == "__main__":
    unittest.main()
