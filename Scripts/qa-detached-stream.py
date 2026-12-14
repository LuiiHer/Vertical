#!/usr/bin/env python3
"""Verify that an isolated tab handles events and fetch chunks while detached."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import plistlib
import subprocess
from threading import Event, Lock, Thread
import time
from urllib.parse import parse_qs, urlsplit

PAGE = br"""<!doctype html><title>Detached stream</title>
<textarea>fixture draft</textarea>
<script>
sessionStorage.setItem('fixture', 'same');
const started = new Set();
function acknowledge(kind, id) {
    started.add(kind);
    window.readyToDetach = started.size === 2;
    return fetch('/ack?' + new URLSearchParams({kind, id}), {cache:'no-store'});
}
const events = new EventSource('/sse');
events.onmessage = event => {
    acknowledge('sse', event.data);
    if (event.data === '4') events.close();
};
(async () => {
    const response = await fetch('/fetch');
    const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
    let buffer = '';
    while (true) {
        const {value, done} = await reader.read();
        if (done) break;
        buffer += value;
        const lines = buffer.split('\n');
        buffer = lines.pop();
        for (const line of lines) await acknowledge('fetch', line.trim());
    }
})();
</script>"""


def run(bundle, log):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info["CFBundleIdentifier"] != "com.vertical.webkit.qa":
        raise ValueError("Use an isolated QA bundle")
    binary = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
    detached = Event()
    reattaching = Event()
    lock = Lock()
    acknowledged = set()

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            request = urlsplit(self.path)
            if request.path in ("/sse", "/fetch"):
                kind = request.path[1:]
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream" if kind == "sse" else "text/plain")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                try:
                    self.write_event(kind, 0)
                    if detached.wait(10):
                        for index, delay in enumerate((1, 3, 4, 4), 1):
                            time.sleep(delay)
                            self.write_event(kind, index)
                except (BrokenPipeError, ConnectionResetError):
                    pass
            elif request.path == "/composer":
                self.send_response(200)
                self.send_header("Content-Type", "text/html")
                self.end_headers()
                self.wfile.write(PAGE)
            elif request.path == "/foreground":
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"<!doctype html><title>Foreground fixture</title>")
            else:
                if request.path == "/detached":
                    detached.set()
                if request.path == "/reattaching":
                    reattaching.set()
                if request.path == "/ack" and detached.is_set() and not reattaching.is_set():
                    params = parse_qs(request.query)
                    with lock:
                        acknowledged.add((params["kind"][0], params["id"][0]))
                self.send_response(204)
                self.end_headers()

        def write_event(self, kind, index):
            body = f"data: {index}\n\n" if kind == "sse" else f"{index}\n" + " " * 1024
            self.wfile.write(body.encode())
            self.wfile.flush()

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        origin = f"http://127.0.0.1:{server.server_port}"
        try:
            subprocess.run([binary, "--qa", "--qa-detached-stream", origin + "/composer"],
                           stdout=log, stderr=log, timeout=32, check=True)
        finally:
            server.shutdown()
    for kind in ("sse", "fetch"):
        received = sorted(index for transport, index in acknowledged if transport == kind and index != "0")
        print(f"{kind}: {len(received)}/4 chunks processed while detached", flush=True)
    expected = {(kind, str(index)) for kind in ("sse", "fetch") for index in range(1, 5)}
    if not expected.issubset(acknowledged):
        raise SystemExit("Detached stream validation failed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--log", type=argparse.FileType("w"), required=True)
    options = parser.parse_args()
    run(options.bundle.resolve(), options.log)
