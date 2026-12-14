#!/usr/bin/env python3
"""Exercise restored pinned rows against an isolated local WebKit fixture."""

import base64
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import threading
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "build/release/Vertical Alpha QA.app/Contents/MacOS/Vertical"
TRANSPARENT = (
    "data:image/png;base64,"
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII="
)
# Opaque 1x1 PNG fallbacks used when optional Resources/SiteIcons are excluded.
FALLBACK_FAST_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
)
FALLBACK_SLOW_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
)
LEGACY_SVG = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" width="32" height="32">
  <rect width="32" height="32" rx="7" fill="#3B82F6"/>
  <text x="16" y="22" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="16" font-weight="bold" fill="white" text-anchor="middle">L</text>
</svg>"""
LEGACY = "data:image/svg+xml;base64," + base64.b64encode(LEGACY_SVG.encode()).decode()


def run(folder: Path) -> None:
    helper_requests = Counter()
    guard = threading.Lock()
    delivered_slow = threading.Event()
    fast_icon = ROOT / "Resources/SiteIcons/chatgpt.com.png"
    slow_icon = ROOT / "Resources/SiteIcons/github.com.png"
    icons = {
        "/fast.png": fast_icon.read_bytes() if fast_icon.is_file() else FALLBACK_FAST_PNG,
        "/slow.png": slow_icon.read_bytes() if slow_icon.is_file() else FALLBACK_SLOW_PNG,
    }

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            is_helper = self.headers.get("Accept") == "image/*,*/*;q=0.8"
            if self.path in icons:
                if is_helper:
                    with guard:
                        helper_requests[self.path] += 1
                if self.path == "/slow.png" and is_helper:
                    (folder / "slow-started").touch()
                    time.sleep(0.9)
                self.reply(icons[self.path], "image/png")
                if self.path == "/slow.png" and is_helper:
                    delivered_slow.set()
                return
            icon = "slow.png" if self.path == "/slow-page" else "fast.png"
            self.reply(f'<!doctype html><title>Pinned QA</title><link rel="icon" href="/{icon}">'.encode(),
                       "text/html")

        def reply(self, body, mime):
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, \
         ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as other:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        site = f"http://127.0.0.1:{server.server_port}"
        space = "space-general"
        tabs = [
            {"id": "pinned-first", "url": site + "/slow-page", "title": "Restored transparent", "favicon": TRANSPARENT},
            {"id": "pinned-peer", "url": site + "/peer-page", "title": "Restored legacy", "favicon": LEGACY},
            {"id": "pinned-other", "url": f"http://127.0.0.1:{other.server_port}/cold", "title": "Cold fallback"},
        ]
        for tab in tabs:
            tab.update(spaceId=space, isPinned=True)
        tabs.append({"id": "initial-ntp", "url": "vertical://newtab", "spaceId": space})
        config = {
            "startupBehavior": "restore-session",
            "favorites": [{"id": "pinned-favorite", "title": "Favorite", "url": site + "/favorite", "favicon": LEGACY}],
            "tabHibernationMinutes": "off",
        }
        (folder / "session.json").write_text(json.dumps({"version": 1, "config": config,
                                                         "activeID": "initial-ntp", "tabs": tabs}))
        cmd = [str(APP), "--qa",
               "--qa-interactive" if os.environ.get("VERTICAL_QA_INTERACTIVE") == "1" else "--qa-offscreen",
               "--qa-pinned-favicons", "--qa-persistence", "read", str(folder), str(uuid.uuid4()), site]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=25, check=True)
        print(result.stdout, end="")
        print(result.stderr, end="")
        checks = re.findall(r"^PINNED_FAVICON (PASS|FAIL) ", result.stdout, re.M)
        assert checks == ["PASS"] * 13, checks
        assert delivered_slow.is_set(), "Delayed favicon was never delivered"
        assert helper_requests == {"/fast.png": 1, "/slow.png": 1}, helper_requests
        print("PINNED_FAVICON PASS one app request per icon across restored same-origin URLs")


if __name__ == "__main__":
    darwin_tmp = os.popen("getconf DARWIN_USER_TEMP_DIR 2>/dev/null").read().strip() or None
    with tempfile.TemporaryDirectory(prefix="vertical-webkit-qa-", dir=darwin_tmp) as directory:
        run(Path(directory))
