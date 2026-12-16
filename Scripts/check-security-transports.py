#!/usr/bin/env python3
"""Compile the production transports and check them against inert loopback fixtures."""

from base64 import b64encode
from hashlib import sha1
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import struct
import subprocess
import tempfile
from threading import Lock, Thread
import zlib

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Sources/Vertical"
lock = Lock()
icon_requests = 0
authenticated_requests = 0
shortcut_page_requests = 0


def chunk(name, data):
    return struct.pack("!I", len(data)) + name + data + struct.pack("!I", zlib.crc32(name + data))


PNG = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack("!IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(b"\x00\xff\x22\x33"))
       + chunk(b"IEND", b""))


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        global icon_requests, authenticated_requests, shortcut_page_requests
        if self.path == "/socket" and self.headers.get("Upgrade", "").lower() == "websocket":
            self.protocol_version = "HTTP/1.1"
            self.send_response(101)
            self.send_header("Connection", "Upgrade")
            self.send_header("Upgrade", "websocket")
            key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            self.send_header("Sec-WebSocket-Accept", b64encode(sha1(key.encode()).digest()).decode())
            self.end_headers()
            message = b"vertical-security-fixture"
            self.wfile.write(bytes((0x81, len(message))) + message + b"\x88\x02\x03\xe8")
        elif self.path == "/icon.png":
            with lock:
                icon_requests += 1
                if self.headers.get("Cookie") or self.headers.get("Authorization"):
                    authenticated_requests += 1
            self.send_response(200)
            self.send_header("Set-Cookie", "fixture=1; Path=/")
            self.send_header("Content-Type", "image/png")
            self.end_headers()
            self.wfile.write(PNG)
        elif self.path == "/":
            with lock:
                shortcut_page_requests += 1
            icon = "/icon.png" if self.headers["Host"].startswith("127.0.0.1:") else "/unavailable.png"
            other_host = "localhost" if self.headers["Host"].startswith("127.0.0.1:") else "127.0.0.1"
            external = "http://" + other_host + ":" + str(self.server.server_port) + "/icon.png"
            body = f"<html><head><link rel='icon' href='{external}'><link href='{icon}' rel='shortcut icon'></head></html>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(body.encode())
        elif self.path == "/shortcut-count":
            with lock:
                status = f"{shortcut_page_requests},{icon_requests},{authenticated_requests}".encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(status)
        elif self.path == "/requests":
            with lock:
                result = f"{icon_requests},{authenticated_requests}".encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(result)
        else:
            self.send_error(404)


with tempfile.TemporaryDirectory(prefix="vertical-security-") as directory:
    fixtures = Path(directory)
    identity = (SOURCE / "BrowserPrivacy.swift").read_text().split("enum SiteIdentity {", 1)[1]
    (fixtures / "SiteIdentity.swift").write_text(
        "import Foundation\n\nenum SiteIdentity {" + identity.split("\nstruct PrivacyQA {", 1)[0]
    )
    (fixtures / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": "Security transport fixture", "version": "1.0",
        "permissions": ["nativeMessaging"], "host_permissions": ["http://127.0.0.1/*"],
    }))
    binary = fixtures / "check"
    subprocess.run(
        ["swiftc", "-swift-version", "5", str(SOURCE / "ExtensionSocket.swift"),
         str(SOURCE / "LocalFaviconHelper.swift"), str(fixtures / "SiteIdentity.swift"),
         str(ROOT / "Tests/SecurityTransportChecks.swift"), "-o", str(binary)],
        check=True,
    )
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            subprocess.run([str(binary), f"http://127.0.0.1:{server.server_port}", str(fixtures)],
                           check=True, timeout=25)
        finally:
            server.shutdown()
            worker.join()
