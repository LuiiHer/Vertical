#!/usr/bin/env python3
"""Restart the actual app with a loopback site and an exclusive WebKit data store."""
import http.server
import json
import pathlib
import subprocess
import tempfile
import threading
import uuid

ROOT = pathlib.Path(__file__).resolve().parents[1]
APP = ROOT / "build" / "Vertical Alpha.app" / "Contents" / "MacOS" / "Vertical"

class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"<html><title>Vertical fixture</title><body>Synthetic test site</body></html>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass

with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/fixture"
    with tempfile.TemporaryDirectory(prefix="vertical-webkit-qa-") as directory:
        identifier = str(uuid.uuid4())
        def run(mode, markers):
            result = subprocess.run([str(APP), "--qa-persistence", mode, directory, identifier, url],
                                    capture_output=True, text=True, timeout=30, check=True)
            for marker in markers:
                if f"[PERSISTENCE] PASS {marker}" not in result.stderr:
                    raise RuntimeError(result.stderr)
                print(f"PASS {marker}")

        run("write", ["synthetic browser data written"])
        state = pathlib.Path(directory) / "session.json"
        document = json.loads(state.read_text())
        assert document.pop("version") == 1
        assert "vertical_fixture" not in state.read_text()
        # Exercise the unversioned format of the previous app and deduplicate tab IDs.
        document["tabs"].append(document["tabs"][0])
        state.write_text(json.dumps(document))
        run("read", ["state after restart", "restored Google tab uses compatibility before loading",
                     "cookie and localStorage after restart"])
        assert json.loads(state.read_text())["version"] == 1
        print("PASS legacy session migration and duplicate-tab handling")
