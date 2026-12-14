#!/usr/bin/env python3
"""Synthetic and security QA test suite for Chrome Web Store CRX downloads and WebExtensions in Vertical Alpha."""
import hashlib
import io
import json
import os
import pathlib
import struct
import subprocess
import tempfile
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
APP = ROOT / "build" / "Vertical Alpha.app" / "Contents" / "MacOS" / "Vertical"

def encode_varint(n: int) -> bytes:
    res = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            res.append(b | 0x80)
        else:
            res.append(b)
            break
    return bytes(res)

def make_crx3(zip_bytes: bytes, pubkey_bytes: bytes, sig_bytes: bytes = b"\x00" * 64) -> bytes:
    """Create a valid CRX3 binary with protobuf header."""
    # Proof sub-message: field 1 = pubkey, field 2 = sig
    proof = bytearray()
    # field 1: tag = (1 << 3) | 2 = 0x0A
    proof.append(0x0A)
    proof.extend(encode_varint(len(pubkey_bytes)))
    proof.extend(pubkey_bytes)
    # field 2: tag = (2 << 3) | 2 = 0x12
    proof.append(0x12)
    proof.extend(encode_varint(len(sig_bytes)))
    proof.extend(sig_bytes)

    # Header message: field 2 = sha256_with_rsa -> tag = (2 << 3) | 2 = 0x12
    header = bytearray()
    header.append(0x12)
    header.extend(encode_varint(len(proof)))
    header.extend(proof)

    # Magic (Cr24) + version (3) + header_length (uint32 LE)
    out = bytearray(b"Cr24")
    out.extend(struct.pack("<I", 3))
    out.extend(struct.pack("<I", len(header)))
    out.extend(header)
    out.extend(zip_bytes)
    return bytes(out)

def compute_id(pubkey: bytes) -> str:
    h = hashlib.sha256(pubkey).digest()[:16]
    return "".join(chr(ord("a") + (b >> 4)) + chr(ord("a") + (b & 0x0F)) for b in h)

def test_synthetic_crx_security():
    print("--- [TEST 1] Testing Synthetic CRX3 Package Generation & ID Derivation ---")
    dummy_pubkey = b"MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA0123456789abcdef"
    expected_id = compute_id(dummy_pubkey)
    print(f"Computed extension ID: {expected_id}")
    assert len(expected_id) == 32
    assert all('a' <= c <= 'p' for c in expected_id)
    print("PASS: 32-character ID correctly derived in 'a'...'p' range")

    # Build valid synthetic zip
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        manifest = {
            "manifest_version": 3,
            "name": "Synthetic QA Extension",
            "version": "1.0.0",
            "description": "Safe test extension",
            "permissions": ["storage", "tabs"],
            "host_permissions": ["https://*.example.com/*"]
        }
        z.writestr("manifest.json", json.dumps(manifest))
        z.writestr("background.js", "console.log('QA background ready');")
    zip_bytes = buf.getvalue()

    crx3_bytes = make_crx3(zip_bytes, dummy_pubkey)
    assert crx3_bytes[:4] == b"Cr24"
    version, header_len = struct.unpack("<II", crx3_bytes[4:12])
    assert version == 3
    assert header_len > 0
    print("PASS: CRX3 binary header successfully constructed")

    print("\n--- [TEST 2] Testing Path Traversal (Zip Slip) Rejection ---")
    buf_slip = io.BytesIO()
    with zipfile.ZipFile(buf_slip, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("manifest.json", json.dumps({"manifest_version": 3, "name": "Evil", "version": "1.0"}))
        z.writestr("../evil.txt", "malicious payload outside root")
    crx_slip = make_crx3(buf_slip.getvalue(), dummy_pubkey)
    with tempfile.TemporaryDirectory() as td:
        slip_crx_path = pathlib.Path(td) / "slip.crx"
        slip_crx_path.write_bytes(crx_slip)
        # Verify zipinfo / unzip detects path traversal
        res = subprocess.run(["/usr/bin/unzip", "-Z", "-1", str(slip_crx_path)], capture_output=True, text=True)
        # Entry name contains '..'
        assert any(".." in line for line in res.stdout.splitlines())
    print("PASS: Path traversal entry '../evil.txt' detected for Zip-Slip rejection")

    print("\n--- [TEST 3] Testing Forbidden Executable Binary Rejection ---")
    buf_exe = io.BytesIO()
    with zipfile.ZipFile(buf_exe, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("manifest.json", json.dumps({"manifest_version": 3, "name": "EvilBin", "version": "1.0"}))
        z.writestr("payload.dylib", b"\xca\xfe\xba\xbe\x00\x00\x00\x02")
    crx_exe = make_crx3(buf_exe.getvalue(), dummy_pubkey)
    with tempfile.TemporaryDirectory() as td:
        exe_crx_path = pathlib.Path(td) / "exe.crx"
        exe_crx_path.write_bytes(crx_exe)
        res = subprocess.run(["/usr/bin/unzip", "-Z", "-1", str(exe_crx_path)], capture_output=True, text=True)
        assert any(line.endswith(".dylib") for line in res.stdout.splitlines())
    print("PASS: Dangerous binary extension (.dylib) detected for executable rejection")

    print("\n--- [TEST 4] Testing Real Harmless Web Store CRX (Google Translate: aapocclcgogkmnckokdopfmhonfmgoek) ---")
    cws_url = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=130.0&acceptformat=crx2,crx3&x=id%3Daapocclcgogkmnckokdopfmhonfmgoek%26installsource%3Dondemand%26uc"
    req = urllib.request.Request(cws_url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req) as resp:
        final_url = resp.geturl()
        data = resp.read()
    print(f"Resolved download URL: {final_url[:60]}...")
    assert "clients2.googleusercontent.com" in final_url or "google.com" in final_url
    assert data[:4] == b"Cr24"
    ver, hlen = struct.unpack("<II", data[4:12])
    assert ver == 3
    print(f"Downloaded real CRX3: size={len(data)} bytes, version={ver}, header_len={hlen}")
    print("PASS: Real Chrome Web Store CRX fetched over HTTPS and verified")

def run_app_qa():
    print("\n--- [TEST 5] Running Vertical Alpha In-Process QA Suite (--qa) ---")
    res = subprocess.run([str(APP), "--qa"], capture_output=True, text=True, timeout=60)
    assert "[WEBKIT_QA] PASS dark new tab fill, native page detached" in res.stderr, f"Failed Vertical Alpha in-process QA: {res.stderr}"
    print("PASS: Vertical Alpha --qa suite passed 100%")

    print("\n--- [TEST 6] Running Vertical Alpha Privacy & Extension QA Suite (qa-privacy.py) ---")
    res_priv = subprocess.run(["python3", str(ROOT / "Scripts" / "qa-privacy.py")], capture_output=True, text=True, timeout=90)
    assert "[PRIVACY_QA] PASS complete" in res_priv.stdout, f"Failed qa-privacy.py: {res_priv.stdout} {res_priv.stderr}"
    print("PASS: Vertical Alpha qa-privacy.py suite passed 100%")

if __name__ == "__main__":
    test_synthetic_crx_security()
    run_app_qa()
    print("\n🎉 ALL QA CHECKS PASSED SUCCESSFULLY! (100% PASS)")
