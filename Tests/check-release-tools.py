#!/usr/bin/env python3
"""Exercise export scrubbing and release argument validation without invoking signing."""
from hashlib import sha256
from pathlib import Path
import os
import shlex
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "Scripts/release"


class ReleaseTools(unittest.TestCase):
    def test_portable_archive_ignores_local_metadata_and_refuses_tampering(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            export = root / "export"
            export.mkdir()
            file = export / "script.sh"
            file.write_bytes(b"#!/bin/sh\n")
            file.chmod(0o755)
            (export / "MANIFEST.sha256").write_text(f"{sha256(file.read_bytes()).hexdigest()}  script.sh\n")
            if sys.platform == "darwin":
                subprocess.run(["xattr", "-w", "com.vertical.qa", "synthetic", str(file)], check=True)
            first, second = root / "first.tar", root / "second.tar"

            def run(target):
                return subprocess.run(
                    [sys.executable, str(SCRIPTS / "archive-clean-source.py"), str(export), str(target)],
                    capture_output=True,
                ).returncode

            self.assertEqual(run(first), 0)
            self.assertEqual(run(second), 0)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            with tarfile.open(first) as archive:
                self.assertEqual(archive.getnames(), ["MANIFEST.sha256", "script.sh"])
                member = archive.getmember("script.sh")
                self.assertEqual((member.uid, member.gid, member.mtime, member.mode), (0, 0, 0, 0o755))
                self.assertEqual(member.pax_headers, {})
                self.assertEqual(archive.extractfile(member).read(), file.read_bytes())
            self.assertNotEqual(run(first), 0)
            self.assertNotEqual(run(export / "nested.tar"), 0)
            file.write_bytes(b"changed")
            self.assertNotEqual(run(root / "bad.tar"), 0)
            self.assertFalse((root / "bad.tar").exists())
            (export / "link").symlink_to(file)
            self.assertNotEqual(run(root / "linked.tar"), 0)

    def test_appcast_rejects_invalid_public_base_url(self):
        with tempfile.TemporaryDirectory() as directory:
            for value in ("http://example.test/", "https://user@example.test/", "https://example.test/?x=1"):
                result = subprocess.run(
                    ["bash", str(SCRIPTS / "prepare-appcast.sh"), "--archives-dir", directory,
                     "--download-prefix", value, "--dry-run"], text=True, capture_output=True,
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("must be an HTTPS base URL", result.stderr)

    def test_appcast_rejects_combined_key_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                ["bash", str(SCRIPTS / "prepare-appcast.sh"), "--archives-dir", directory,
                 "--download-prefix", "https://example.test/", "--ed-key-account", "fixture",
                 "--ed-key-file", "fixture.key", "--dry-run"], text=True, capture_output=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("choose either a Keychain account or a fixture key file", result.stderr)

    def test_release_checks_certificate_class_even_for_fingerprint(self):
        if sys.platform != "darwin":
            self.skipTest("macOS release packaging")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / "Fixture.app"
            app.mkdir()
            fingerprint = "A" * 40
            identity = f'1) {fingerprint} "Apple Development: Fixture"'
            security = root / "security"
            security.write_text(f"#!/bin/sh\nprintf '%s\\n' {shlex.quote(identity)}\n")
            security.chmod(0o755)
            env = {**os.environ, "PATH": f"{root}:{os.environ['PATH']}"}
            for script, flag, extra in (
                ("sign-and-notarize.sh", "--identity", ["--skip-notarize"]),
                ("create-dmg.sh", "--sign-identity", ["--no-finder"]),
            ):
                result = subprocess.run(
                    ["bash", str(SCRIPTS / script), "--app", str(app), flag, fingerprint, *extra],
                    env=env, text=True, capture_output=True,
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("valid matching Developer ID Application", result.stderr)

    def test_final_sparkle_archive_is_created_after_stapling(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(
                ["bash", str(SCRIPTS / "sign-and-notarize.sh"), "--app", directory, "--dry-run"],
                text=True, capture_output=True, check=True,
            )
            self.assertLess(result.stdout.index("submission.zip"), result.stdout.index("stapler staple"))
            self.assertLess(result.stdout.index("stapler validate"), result.stdout.rindex("ditto"))
            self.assertLess(result.stdout.rindex("ditto"), result.stdout.index("mv -f"))

    def test_create_dmg_uses_isolated_workdir_and_safe_applescript_args(self):
        script = (SCRIPTS / "create-dmg.sh").read_text(encoding="utf-8")
        self.assertNotIn("mktemp -u", script)
        self.assertNotIn("/tmp/vertical-dmg-mnt-", script)
        self.assertIn("work_dir=$(mktemp -d)", script)
        self.assertIn("osascript - \"$volume_name\" \"$app_bundle_name\" <<'OSA'", script)

    def test_appcast_loopback_flag_allows_only_local_loopback_with_port(self):
        with tempfile.TemporaryDirectory() as directory:
            ok = subprocess.run(
                ["bash", str(SCRIPTS / "prepare-appcast.sh"), "--archives-dir", directory,
                 "--download-prefix", "http://127.0.0.1:8787/", "--allow-local-loopback", "--dry-run"],
                text=True, capture_output=True,
            )
            self.assertEqual(ok.returncode, 0, ok.stderr)
            for bad in (
                "http://example.test:8787/",
                "http://192.168.1.10:8787/",
                "http://127.0.0.1/",
                "http://127.0.0.1:8787/?token=abc",
            ):
                res = subprocess.run(
                    ["bash", str(SCRIPTS / "prepare-appcast.sh"), "--archives-dir", directory,
                     "--download-prefix", bad, "--allow-local-loopback", "--dry-run"],
                    text=True, capture_output=True,
                )
                self.assertNotEqual(res.returncode, 0, f"expected rejection for {bad}")

    def test_private_channel_guards_public_feed_and_requires_developer_id_by_default(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            key_file = root / "qa.key"
            key_file.write_text("dummy\n")
            forbidden = ROOT / "docs/updates"
            bad_target = subprocess.run(
                ["bash", str(SCRIPTS / "private-channel.sh"), "--archives-dir", directory,
                 "--channel-dir", str(forbidden), "--ed-key-file", str(key_file), "--dry-run"],
                text=True, capture_output=True,
            )
            self.assertNotEqual(bad_target.returncode, 0)
            self.assertIn("docs/updates", bad_target.stderr)

            # Build a tiny valid-structure ad-hoc .app zip and verify private-channel rejects it without --allow-adhoc-qa
            if sys.platform == "darwin":
                app = root / "Vertical Alpha QA.app"
                (app / "Contents/MacOS").mkdir(parents=True)
                exe = app / "Contents/MacOS/Vertical"
                exe.write_bytes(b"#!/bin/sh\nexit 0\n")
                exe.chmod(0o755)
                (app / "Contents/Info.plist").write_text(
                    '<?xml version="1.0" encoding="UTF-8"?>'
                    '<plist version="1.0"><dict>'
                    '<key>CFBundleExecutable</key><string>Vertical</string>'
                    '<key>CFBundleIdentifier</key><string>com.vertical.webkit.qa.fixture</string>'
                    '<key>CFBundleShortVersionString</key><string>0.1.0</string>'
                    '<key>CFBundleVersion</key><string>48</string>'
                    '</dict></plist>'
                )
                subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
                archives = root / "archives"
                archives.mkdir()
                zip_path = archives / "Vertical-0.1.0-build48-arm64.zip"
                subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(zip_path)], check=True)
                rejected = subprocess.run(
                    ["bash", str(SCRIPTS / "private-channel.sh"), "--archives-dir", str(archives),
                     "--channel-dir", str(root / "channel"), "--ed-key-file", str(key_file)],
                    text=True, capture_output=True,
                )
                self.assertNotEqual(rejected.returncode, 0)
                self.assertIn("Developer ID Application", rejected.stderr)


if __name__ == "__main__":
    unittest.main()
