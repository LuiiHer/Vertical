#!/usr/bin/env python3
"""Ephemeral end-to-end Sparkle 2.9.6 QA suite (isolated bundle ID, profile, and disposable EdDSA keys)."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import plistlib
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
BUILD_SCRIPT = ROOT / "Scripts/build-app.sh"
PRIVATE_CHANNEL_SCRIPT = ROOT / "Scripts/release/private-channel.sh"


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def generate_disposable_ed25519(key_path: Path) -> str:
    swift_code = (
        "import CryptoKit\nimport Foundation\n"
        "let k = Curve25519.Signing.PrivateKey()\n"
        "print(k.rawRepresentation.base64EncodedString())\n"
        "print(k.publicKey.rawRepresentation.base64EncodedString())\n"
    )
    out = subprocess.check_output(["swift", "-e", swift_code], text=True).strip().splitlines()
    priv_b64, pub_b64 = out[0], out[1]
    key_path.write_text(priv_b64 + "\n", encoding="utf-8")
    key_path.chmod(0o600)
    return pub_b64


def read_plist_version(app_path: Path) -> tuple[str, str]:
    with (app_path / "Contents/Info.plist").open("rb") as f:
        info = plistlib.load(f)
    return str(info.get("CFBundleShortVersionString", "")), str(info.get("CFBundleVersion", ""))


def run_qa():
    qa_uuid = str(uuid.uuid4()).lower()
    bundle_id = f"com.vertical.webkit.qa.sparkle.{qa_uuid}"

    # Use Darwin's standard user temporary directory and unset custom TMPDIR for app runs so
    # LaunchServices-relaunched B49.app shares the exact same canonical FileManager.temporaryDirectory.
    darwin_tmp = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    raw_tmp = Path(tempfile.mkdtemp(prefix="vertical-sparkle-qa-", dir=darwin_tmp)).resolve()
    app_env = {k: v for k, v in os.environ.items() if k != "TMPDIR"}
    try:
        profile_dir = raw_tmp / "profile"
        profile_dir.mkdir(parents=True, exist_ok=True)
        key_file = raw_tmp / "qa-ed25519.key"
        pub_key = generate_disposable_ed25519(key_file)
        print(f"[QA_SPARKLE] Isolated bundle={bundle_id} tmp={raw_tmp}")

        b48_app = raw_tmp / "build48/Vertical Alpha QA.app"
        b49_app = raw_tmp / "build49/Vertical Alpha QA.app"
        relaunch_marker = profile_dir / "relaunch-marker.json"

        # 1. Build B48 (build 48) and B49 (build 49) with isolated bundle ID and profile dir
        for build_num, out_app in ((48, b48_app), (49, b49_app)):
            out_app.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [
                    "bash", str(BUILD_SCRIPT),
                    "--isolated", "--without-ubol", "--configuration", "debug",
                    "--version", "0.1.0", "--build-number", str(build_num),
                    "--public-ed-key", pub_key,
                    "--bundle-id", bundle_id,
                    "--output-app", str(out_app),
                    "--qa-profile-dir", str(profile_dir),
                ],
                cwd=str(ROOT), check=True,
            )

        # Configure B49 with relaunch marker key in Info.plist and re-sign ad-hoc
        plist_path = b49_app / "Contents/Info.plist"
        with plist_path.open("rb") as f:
            b49_info = plistlib.load(f)
        b49_info["VerticalQASparkleRelaunchMarker"] = str(relaunch_marker)
        with plist_path.open("wb") as f:
            plistlib.dump(b49_info, f)
        subprocess.run(["codesign", "--force", "--sign", "-", str(b49_app)], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(b49_app)], check=True)

        # 2. Package B49 archive + HTML release notes and stage via Scripts/release/private-channel.sh
        archives_dir = raw_tmp / "archives"
        archives_dir.mkdir()
        b49_zip = archives_dir / "Vertical-0.1.0-build49-arm64.zip"
        subprocess.run(
            ["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(b49_app), str(b49_zip)],
            check=True,
        )
        (archives_dir / "Vertical-0.1.0-build49-arm64.html").write_text(
            "<h2>Vertical B49 Notes</h2><ul><li>Release notes rendered</li></ul>\n",
            encoding="utf-8",
        )

        port = free_port()
        channel_dir = raw_tmp / "channel"
        subprocess.run(
            [
                "bash", str(PRIVATE_CHANNEL_SCRIPT),
                "--archives-dir", str(archives_dir),
                "--channel-dir", str(channel_dir),
                "--port", str(port),
                "--min-build", "48",
                "--ed-key-file", str(key_file),
                "--allow-adhoc-qa",
            ],
            cwd=str(ROOT), check=True,
        )

        valid_appcast = (channel_dir / "appcast.xml").read_text(encoding="utf-8")
        bad_sig_appcast = valid_appcast.replace('sparkle:edSignature="', 'sparkle:edSignature="AAAA', 1)
        # Ensure signature actually changed while remaining valid base64-length text
        ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
        root_xml = ET.fromstring(valid_appcast)
        enc = root_xml.find(".//enclosure")
        orig_sig = enc.attrib[f"{{{ns['sparkle']}}}edSignature"]
        flipped = ("B" if orig_sig[0] != "B" else "C") + orig_sig[1:]
        bad_sig_appcast = valid_appcast.replace(orig_sig, flipped, 1)
        uptodate_appcast = valid_appcast.replace("<sparkle:version>49</sparkle:version>", "<sparkle:version>48</sparkle:version>")
        uptodate_appcast = uptodate_appcast.split("<!-- sparkle-signatures:")[0]

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                if self.path == "/appcast-valid.xml":
                    data = valid_appcast.encode("utf-8")
                    ctype = "application/xml; charset=utf-8"
                elif self.path == "/appcast-bad-xml.xml":
                    data = b"<rss><channel><item><broken"
                    ctype = "application/xml; charset=utf-8"
                elif self.path == "/appcast-bad-sig.xml":
                    data = bad_sig_appcast.split("<!-- sparkle-signatures:")[0].encode("utf-8")
                    ctype = "application/xml; charset=utf-8"
                elif self.path == "/appcast-uptodate.xml":
                    data = uptodate_appcast.encode("utf-8")
                    ctype = "application/xml; charset=utf-8"
                elif self.path == "/Vertical-0.1.0-build49-arm64.zip":
                    data = (channel_dir / "Vertical-0.1.0-build49-arm64.zip").read_bytes()
                    ctype = "application/octet-stream"
                else:
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        base_url = f"http://127.0.0.1:{port}"
        with ThreadingHTTPServer(("127.0.0.1", port), Handler) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                # Phase 1: notes, defer, skip, errors, up-to-date
                p1_app = raw_tmp / "run1/Vertical Alpha QA.app"
                p1_app.parent.mkdir(parents=True)
                shutil.copytree(b48_app, p1_app, symlinks=True)
                res1 = subprocess.run(
                    [str(p1_app / "Contents/MacOS/Vertical"), "--qa-sparkle-ux", "notes-defer-error", base_url],
                    env=app_env, text=True, timeout=75,
                )
                if res1.returncode != 0:
                    raise RuntimeError(f"Phase 1 (notes-defer-error) failed: rc={res1.returncode}")

                # Phase 2: ready-dismiss behavior observation
                p2_app = raw_tmp / "run2/Vertical Alpha QA.app"
                p2_app.parent.mkdir(parents=True)
                shutil.copytree(b48_app, p2_app, symlinks=True)
                res2 = subprocess.run(
                    [str(p2_app / "Contents/MacOS/Vertical"), "--qa-sparkle-ux", "ready-dismiss", f"{base_url}/appcast-valid.xml"],
                    env=app_env, text=True, timeout=45,
                )
                if res2.returncode != 0:
                    raise RuntimeError(f"Phase 2 (ready-dismiss) failed: rc={res2.returncode}")
                upgraded_after_close = False
                for _ in range(40):
                    if read_plist_version(p2_app) == ("0.1.0", "49"):
                        upgraded_after_close = True
                        break
                    time.sleep(0.25)
                if not upgraded_after_close:
                    raise RuntimeError(f"Phase 2 bundle did not install on quit after closing SUStatus (got {read_plist_version(p2_app)})")
                print(f"[QA_SPARKLE PASS] After closing Ready-to-Install and quitting, bundle upgraded to {read_plist_version(p2_app)}")

                # Phase 3: install on quit (background auto download -> willInstallUpdateOnQuit -> exit -> Autoupdate upgrades bundle)
                p3_app = raw_tmp / "run3/Vertical Alpha QA.app"
                p3_app.parent.mkdir(parents=True)
                shutil.copytree(b48_app, p3_app, symlinks=True)
                res3 = subprocess.run(
                    [str(p3_app / "Contents/MacOS/Vertical"), "--qa-sparkle-ux", "install-on-quit", f"{base_url}/appcast-valid.xml"],
                    env=app_env, text=True, timeout=45,
                )
                if res3.returncode != 0:
                    raise RuntimeError(f"Phase 3 (install-on-quit) failed: rc={res3.returncode}")
                upgraded_on_quit = False
                for _ in range(40):
                    _, bnum = read_plist_version(p3_app)
                    if bnum == "49":
                        upgraded_on_quit = True
                        break
                    time.sleep(0.25)
                if not upgraded_on_quit:
                    raise RuntimeError(f"Phase 3 bundle did not upgrade to 49 on quit (got {read_plist_version(p3_app)})")
                print("[QA_SPARKLE PASS] Install on Quit replaced B48 -> B49 on disk after process exit")

                # Phase 4: full download -> extraction -> Install and Relaunch -> B49 launches and preserves isolated session
                if relaunch_marker.exists():
                    relaunch_marker.unlink()
                p4_app = raw_tmp / "run4/Vertical Alpha QA.app"
                p4_app.parent.mkdir(parents=True)
                shutil.copytree(b48_app, p4_app, symlinks=True)
                res4 = subprocess.run(
                    [str(p4_app / "Contents/MacOS/Vertical"), "--qa-sparkle-ux", "install-relaunch", f"{base_url}/appcast-valid.xml"],
                    env=app_env, text=True, timeout=45,
                )
                if res4.returncode != 0:
                    raise RuntimeError(f"Phase 4 (install-relaunch) failed: rc={res4.returncode}")

                for _ in range(60):
                    if relaunch_marker.exists():
                        break
                    time.sleep(0.25)
                if not relaunch_marker.exists():
                    raise RuntimeError("Phase 4 relaunch marker not created by upgraded B49.app")
                marker = json.loads(relaunch_marker.read_text(encoding="utf-8"))
                print(f"[QA_SPARKLE INFO] Relaunch marker={marker}")
                assert marker["buildVersion"] == "49", marker
                assert marker["shortVersion"] == "0.1.0", marker
                assert marker["sessionPreserved"] is True, marker
                assert read_plist_version(p4_app) == ("0.1.0", "49")
                print("[QA_SPARKLE PASS] Full Install & Relaunch upgraded B48 -> B49 and preserved isolated session")
            finally:
                server.shutdown()
    finally:
        shutil.rmtree(raw_tmp, ignore_errors=True)
        # Remove only ephemeral entries created for this exact random QA UUID
        lib = Path.home() / "Library"
        for sub in (
            lib / "Preferences" / f"{bundle_id}.plist",
            lib / "Caches" / bundle_id,
            lib / "HTTPStorages" / bundle_id,
        ):
            if sub.is_dir():
                shutil.rmtree(sub, ignore_errors=True)
            elif sub.exists():
                sub.unlink(missing_ok=True)


if __name__ == "__main__":
    run_qa()
