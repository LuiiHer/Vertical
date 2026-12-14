#!/usr/bin/env python3
"""Exercise the signed app using loopback origins and browser stores isolated from the real profile."""
import argparse
import plistlib
import base64
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
ISOLATED_APP = ROOT / "build" / "Vertical Alpha QA.app" / "Contents" / "MacOS" / "Vertical"
PIXEL = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X3OIAAAAASUVORK5CYII=")
requests = Counter()

class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        requests[self.path] += 1
        if self.path.endswith(".png"):
            return self.send(PIXEL, "image/png")
        if self.path == "/download":
            return self.send(b"new file\n", "application/octet-stream", filename="collision.txt")
        if self.path == "/slow":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="slow.bin"')
            self.send_header("Content-Length", str(2 * 1024 * 1024))
            self.end_headers()
            try:
                for _ in range(128):
                    self.wfile.write(b"x" * 16384)
                    self.wfile.flush()
                    time.sleep(.03)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        port = self.server.server_port
        page = f'''<!doctype html><title>Vertical local fixture</title>
            <img id=first-party src="/first-party.png">
            <img id=tracker src="http://localhost:{port}/synthetic-tracker.png">
            <ins class=adsbygoogle>Advertisement</ins>
            <a href="/preview-second">Next page</a>
            <script>
              const img = document.getElementById('tracker');
              window.trackerLoaded = null;
              img.addEventListener('load', () => window.trackerLoaded = true);
              img.addEventListener('error', () => window.trackerLoaded = false);
            </script>'''
        self.send(page.encode(), "text/html; charset=utf-8")

    def send(self, body, mime, filename=None):
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        if filename:
            self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass

parser = argparse.ArgumentParser()
parser.add_argument("--native", action="store_true", help="Retained for compatibility. The native offscreen suite is the default.")
parser.add_argument("--app", type=Path, default=None, help="Path to Vertical executable")
parser.add_argument("--sandbox", type=Path, default=None, help="Optional sandbox-exec profile path")
args = parser.parse_args()

release_app = ISOLATED_APP.parents[3] / "release" / ISOLATED_APP.relative_to(ISOLATED_APP.parents[3])
APP = (args.app or (release_app if release_app.is_file() else ISOLATED_APP)).resolve(strict=True)
with (APP.parent.parent / "Info.plist").open("rb") as info:
    if plistlib.load(info).get("CFBundleIdentifier") != "com.vertical.webkit.qa":
        parser.error("--app must point to the isolated QA build")
marker = "[PRIVACY_NATIVE_QA] PASS complete"

with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    site = f"http://127.0.0.1:{server.server_port}/fixture"
    with tempfile.TemporaryDirectory(prefix="privacy-fixture-", dir=APP.parents[3]) as directory:
        folder = Path(directory)
        (folder / "collision.txt").write_bytes(b"original file\n")
        command = [str(APP), "--qa-privacy", site, directory, "--qa-privacy-native", "--qa-offscreen"]
        if args.sandbox is not None:
            command = ["sandbox-exec", "-f", str(args.sandbox)] + command
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=60, check=True)
        except subprocess.TimeoutExpired as error:
            if error.stderr:
                print(error.stderr.decode(errors="replace"), end="")
            raise
        print(result.stderr, end="")
        if marker not in result.stderr:
            raise SystemExit("Native privacy QA did not report successful completion")
        assert requests["/first-party.png"] >= 1 and requests["/synthetic-tracker.png"] >= 1, requests
        assert (folder / "collision.txt").read_bytes() == b"original file\n"
        assert (folder / "collision (2).txt").read_bytes() == b"new file\n"
