#!/usr/bin/env python3
"""Loopback-only fixture. Records requests independently of WebKit."""
import argparse
import base64
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from urllib.parse import urlsplit

PNG = base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jN1sAAAAASUVORK5CYII='
)

PAGE = '''<!doctype html>
<title>Vertical · MV2 compatibility test</title>
<link rel="stylesheet" href="/projected.css">
<p class="fixture-ad">Cosmetic filter fixture</p>
<img src="http://localhost:{port}/blocked.png">
<img src="http://localhost:{port}/allowed.png">
<img src="http://localhost:{port}/frame-block.png">
<script src="http://localhost:{port}/blocked.png"></script>
<script src="http://localhost:{port}/redirect.js" onload="window.redirectLoaded=true"></script>
<iframe src="http://localhost:{port}/frame"></iframe>
<iframe src="http://127.0.0.1:{port}/other-frame"></iframe>
'''


def serve(upstream, port_file):
    counts = Counter()
    source = Path(__file__).resolve().parent

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = urlsplit(self.path).path
            port = self.server.server_port
            if path == '/counts':
                return self.respond(json.dumps(dict(counts)), 'application/json')
            if path == '/compiler':
                return self.respond('<!doctype html><title>Filter compiler fixture</title>', 'text/html')
            if path in ('/compiler.js', '/projection.js', '/filters.txt'):
                return self.respond((source / path[1:]).read_bytes(),
                                    'text/javascript' if path.endswith('.js') else 'text/plain')
            if path == '/upstream/assets/ublock/filters.min.txt':
                return self.respond((upstream / 'assets/ublock/filters.min.txt').read_bytes(), 'text/plain')
            if path.startswith(('/upstream/js/', '/upstream/lib/')):
                file = (upstream / path.removeprefix('/upstream/')).resolve()
                allowed = any(file.is_relative_to(upstream / folder) for folder in ('js', 'lib'))
                if allowed and file.suffix == '.js' and file.is_file():
                    return self.respond(file.read_bytes(), 'text/javascript')
            if path == '/probe':
                return self.respond('<p class="fixture-ad">Ad</p><img src="/mv2.png">', 'text/html')
            if path == '/page':
                return self.respond(PAGE.format(port=port), 'text/html')
            if path in ('/frame', '/other-frame'):
                name = 'matching' if path == '/frame' else 'other'
                return self.respond(f'<img src="http://localhost:{port}/frame-block.png?{name}">', 'text/html')
            if path in ('/blocked.png', '/allowed.png', '/frame-block.png', '/redirect.js', '/mv2.png', '/projected.css'):
                query = urlsplit(self.path).query
                key = (path + ('?' + query if query else '') + ':' +
                       self.headers.get('Sec-Fetch-Dest', ''))
                counts[key] += 1
                if path == '/projected.css':
                    return self.respond('body { color: black }', 'text/css')
                if path == '/redirect.js':
                    return self.respond('window.originalRedirectReached=true', 'text/javascript')
                return self.respond(PNG, 'image/png')
            self.send_error(404)

        def respond(self, body, mime):
            self.send_response(200)
            self.send_header('Content-Type', mime)
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            self.wfile.write(body.encode() if isinstance(body, str) else body)

    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        port_file.write_text(str(server.server_port))
        server.serve_forever()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('upstream', type=Path)
    parser.add_argument('port_file', type=Path)
    args = parser.parse_args()
    serve(args.upstream.resolve(), args.port_file)
