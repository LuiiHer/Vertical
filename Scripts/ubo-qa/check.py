#!/usr/bin/env python3
"""Run the fixture against a previously signed, dedicated QA app."""
import argparse
import plistlib
import re
from pathlib import Path
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument('app', type=Path)
parser.add_argument('upstream', type=Path)
parser.add_argument('--tabs', action='store_true')
args = parser.parse_args()
app = args.app.resolve()
upstream = args.upstream.resolve()
plist = app / 'Contents/Info.plist'
if not plistlib.loads(plist.read_bytes())['CFBundleIdentifier'].startswith('com.vertical.webkit.ubo-qa.'):
    parser.error('Expected a dedicated --ubo-qa app')

root = Path(tempfile.mkdtemp(prefix='vertical-ubo-fixture-'))
print(root, flush=True)
port = root / 'port'
with (root / 'server.log').open('wb') as server_log:
    server = subprocess.Popen(
        ['python3', str(Path(__file__).with_name('fixture.py')), str(upstream), str(port)],
        stdout=server_log, stderr=server_log)
    try:
        deadline = time.monotonic() + 5
        while not port.exists():
            if time.monotonic() >= deadline or server.poll() is not None:
                raise SystemExit('Fixture server failed to start')
            time.sleep(.05)
        if args.tabs:
            flags = ['--qa-interactive', '--qa-ubo-tabs', 'http://localhost:' + port.read_text()]
            marker = '[UBO_TABS] PASS popup dashboard baseline block allow'
        else:
            flags = ['--qa-ubo-fixture', port.read_text(), str(upstream), str(root / 'runtime')]
            marker = '[UBO_QA] PASS'
        run = subprocess.run([str(app / 'Contents/MacOS/Vertical'), *flags],
                             capture_output=True, text=True, timeout=55)
        (root / 'app.log').write_text(run.stdout + run.stderr)
        print(run.stdout, end='')
        valid = marker in run.stdout.splitlines()
        if not args.tabs:
            decisions = re.findall(
                r'^\[UBO_QA\] DNR updated=(false|true) blockedImageHits=(\d+) '
                r'frameImageHits=\d+ redirectHits=(\d+) redirectLoaded=(true|false)',
                run.stdout, re.MULTILINE)
            valid = valid and decisions == [('false', '0', '0', 'true'), ('true', '1', '0', 'true')]
        raise SystemExit(run.returncode or int(not valid))
    finally:
        server.terminate()
        server.wait(timeout=5)
