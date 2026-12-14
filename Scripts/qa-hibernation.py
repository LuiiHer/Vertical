#!/usr/bin/env python3
"""Verify hibernation preference persistence across two offscreen QA processes."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import plistlib
from pathlib import Path
import re
import subprocess
import tempfile
import threading
import uuid
import wave


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        page = self.path.rsplit("/", 1)[-1]
        if page == "silence.wav":
            buffer = io.BytesIO()
            with wave.open(buffer, "wb") as wav:
                wav.setparams((1, 1, 8000, 0, "NONE", "not compressed"))
                wav.writeframes(bytes([128]) * 8000)
            self.send_body(buffer.getvalue(), "audio/wav")
            return
        if page not in {"first", "second", "form", "media"}:
            self.send_error(404)
            return
        media = '<video muted playsinline preload="auto" src="silence.wav"></video>' if page == "media" else ""
        body = f"<title>{page}</title><body style='height:3000px'><input>{media}</body>".encode()
        self.send_body(body, "text/html")

    def send_body(self, body, content_type):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True, help="isolated QA executable")
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    with (app.parent.parent / "Info.plist").open("rb") as info:
        if plistlib.load(info).get("CFBundleIdentifier") != "com.vertical.webkit.qa":
            parser.error("--app must point to the isolated QA build")
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(
        prefix="vertical-webkit-qa-"
    ) as directory:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_port}/fixture"
        store = str(uuid.uuid4())
        for phase in ("write", "read"):
            result = subprocess.run(
                [str(app), "--qa-offscreen", "--qa-hibernation",
                 "--qa-persistence", phase, directory, store, url],
                capture_output=True, text=True, timeout=75,
            )
            summaries = re.findall(r"^\[HIBERNATION_QA\] passed=(\d+) failed=(\d+)$", result.stderr, re.M)
            for line in result.stderr.splitlines():
                if line.startswith("[HIBERNATION_QA"):
                    print(line)
            if phase == "write":
                session = json.loads((Path(directory) / "session.json").read_text())
                preference = session["config"].get("tabHibernationMinutes")
                print(f"Preference on disk after write exit: {preference!r}")
                if preference != "60":
                    raise SystemExit("Write exit did not store the 1 h preference")
            if result.returncode or len(summaries) != 1 or int(summaries[0][0]) < (
                32 if phase == "write" else 1
            ) or summaries[0][1] != "0":
                raise SystemExit(f"Hibernation {phase} failed")


if __name__ == "__main__":
    main()
