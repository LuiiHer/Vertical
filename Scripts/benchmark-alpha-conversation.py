#!/usr/bin/env python3
"""Measure a local foreground conversation without attaching an inspector."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import plistlib
from queue import Queue
import runpy
import subprocess
import tempfile
from threading import Thread
import time
from urllib.parse import parse_qs, urlsplit
import uuid

SCRIPTS = Path(__file__).resolve().parent
DIAGNOSTICS = runpy.run_path(str(SCRIPTS / "qa-footprint.py"))
RECOVERY_SECONDS = (30, 60, 120)
ATTRIBUTION = "new WebKit PID candidates since inventory; ownership unverified"


def benchmark(bundle, log, brief=False, foreground_probe=None):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info["CFBundleIdentifier"] != "com.vertical.webkit.qa":
        raise ValueError("Use an isolated Vertical Alpha QA bundle.")
    if (bundle / "Contents/Resources/UI/index.html").exists():
        raise ValueError("This fixture requires the native QA bundle.")
    binary = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
    html = (SCRIPTS / "fixtures/alpha-conversation.html").read_bytes()
    samples = (5, 15, 30) if brief else RECOVERY_SECONDS
    growth_count = 4 if brief else 8
    events = Queue()

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            url = urlsplit(self.path)
            if url.path == "/conversation":
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(html)))
                self.end_headers()
                self.wfile.write(html)
            elif url.path == "/sample":
                events.put((time.monotonic(), {key: values[0] for key, values in parse_qs(url.query).items()}))
                self.send_response(204)
                self.end_headers()
            else:
                self.send_error(404)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(
        prefix="vertical-webkit-qa-"
    ) as profile:
        Thread(target=server.serve_forever, daemon=True).start()
        origin = f"http://127.0.0.1:{server.server_port}"
        address = origin + "/conversation" + ("?brief" if brief else "")
        session = {
            "version": 1,
            "config": {"startupBehavior": "restore-session", "activeSpaceId": "space-general"},
            "activeID": "qa-conversation",
            "tabs": [{"id": "qa-conversation", "spaceId": "space-general",
                      "url": address, "title": "Vertical QA Conversation"}],
        }
        (Path(profile) / "session.json").write_text(json.dumps(session))
        prior = DIAGNOSTICS["webkit_pids"]()
        args = [binary, "--qa", "--qa-interactive", "--qa-persistence", "read", profile,
                str(uuid.uuid4()), origin + "/unused"]
        with subprocess.Popen(args, stdout=log, stderr=log) as app:
            def capture(phase, **metadata):
                roles = {pid: role for pid, role in DIAGNOSTICS["webkit_pids"]().items() if pid not in prior}
                row = DIAGNOSTICS["snapshot"](app.pid, roles, ATTRIBUTION)
                if foreground_probe:
                    status = subprocess.run([foreground_probe, str(app.pid)], capture_output=True, text=True)
                    metadata["foreground"] = status.returncode == 0
                print(json.dumps({"phase": phase, **metadata, **row}), flush=True)
                if row["processes"] and not any(
                    p["role"] == "Host" and p["physical_footprint_bytes"] is not None for p in row["processes"]
                ):
                    raise RuntimeError("QA host exited during the measurement")

            try:
                phases = ["idle", *(f"growth-{n}" for n in range(1, growth_count + 1)), "recovery-start"]
                document_id = None
                for phase in phases:
                    timestamp, state = events.get(timeout=25)
                    document_id = document_id or state.get("documentID")
                    if state.get("phase") != phase or state.get("documentID") != document_id:
                        raise RuntimeError(f"Unexpected phase or document at {phase}")
                    if state.get("visibility") != "visible":
                        raise RuntimeError(f"Fixture is not visible at {phase}")
                    capture(phase, fixture=state)
                for delay in samples:
                    time.sleep(max(0, timestamp + delay - time.monotonic()))
                    if not events.empty():
                        raise RuntimeError("The fixture document restarted during recovery")
                    capture(f"recovery-{delay}s")
            finally:
                if app.poll() is None:
                    app.terminate()
                    app.wait(timeout=10)
                server.shutdown()


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("bundle", type=Path)
    cli.add_argument("--log", type=argparse.FileType("w"), required=True)
    cli.add_argument("--brief", action="store_true", help="Use 100 turns and 5/15/30 s recovery")
    cli.add_argument("--foreground-probe", type=Path, help="Executable taking a PID and succeeding only for the foreground app with a visible window")
    arguments = cli.parse_args()
    benchmark(arguments.bundle.resolve(), arguments.log, arguments.brief, arguments.foreground_probe)
