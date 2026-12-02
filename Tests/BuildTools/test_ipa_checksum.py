import hashlib
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest
import zipfile


SCRIPT = pathlib.Path(__file__).resolve().parents[2] / ".ci" / "ipa-checksum.py"


class IPAChecksumTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.ipa = pathlib.Path(temp.name) / "Renamed App.ipa"
        self.checksum = self.ipa.with_suffix(".ipa.sha256")

    def generate(self):
        return subprocess.run(
            [sys.executable, str(SCRIPT), str(self.ipa)], capture_output=True, text=True
        )

    def package(self, info):
        with zipfile.ZipFile(self.ipa, "w") as archive:
            archive.writestr("Payload/Main.app/PlugIns/Widget.appex/Info.plist", plistlib.dumps({
                "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            }))
            archive.writestr("Payload/Main.app/Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))

    def test_checksum_identifies_packaged_version_and_exact_download(self):
        self.checksum.write_bytes(b"previous build\n")
        self.package({"CFBundleShortVersionString": "3.2.1", "CFBundleVersion": "84"})
        downloaded = self.ipa.read_bytes()
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        digest = hashlib.sha256(downloaded).hexdigest()
        self.assertEqual(self.checksum.read_bytes(), (
            f"# Version 3.2.1 (84)\n{digest} *Renamed App.ipa\n"
        ).encode("utf-8"))
        self.assertEqual(self.ipa.read_bytes(), downloaded)

    def test_missing_or_multiline_version_fails_without_writing_a_checksum(self):
        for build in (None, "   ", "84\nextra", ["84"]):
            with self.subTest(build=build):
                info = {"CFBundleShortVersionString": "3.2.1"}
                if build is not None:
                    info["CFBundleVersion"] = build
                self.package(info)
                result = self.generate()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("CFBundleVersion", result.stderr)
                self.assertFalse(self.checksum.exists())

    def test_two_top_level_apps_cannot_claim_one_version(self):
        info = {"CFBundleShortVersionString": "3.2.1", "CFBundleVersion": "84"}
        self.package(info)
        with zipfile.ZipFile(self.ipa, "a") as archive:
            archive.writestr("Payload/Other.app/Info.plist", plistlib.dumps(info))
        result = self.generate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("one top-level app", result.stderr)
        self.assertFalse(self.checksum.exists())
