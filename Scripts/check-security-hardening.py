#!/usr/bin/env python3
"""Compile and run standalone security hardening checks against isolated temporary fixtures."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Sources/Vertical"

REQUIRED_GUARDS = {
    SOURCE / "GrabBridge.swift": [
        'static let contentWorld = WKContentWorld.world(name: "VerticalGrab")',
        "message.world == Self.contentWorld",
    ],
    SOURCE / "ExtensionPopupHost.swift": [
        "ExtensionPopupWindowController.isAllowedURL(url, context: context)",
    ],
    SOURCE / "ExtensionOffscreen.swift": [
        'permissions.contains("offscreen")',
        "decidePolicyFor navigationAction",
        "createWebViewWith configuration",
        "preferences.javaScriptCanOpenWindowsAutomatically = false",
    ],
    SOURCE / "ExtensionSocket.swift": [
        "sanitizedHeaderValue",
    ],
    SOURCE / "CRXPackageHelper.swift": [
        'destStandardized.hasSuffix("/") ? destStandardized : destStandardized + "/"',
        "trimmingCharacters(in: .whitespacesAndNewlines)",
    ],
    SOURCE / "NativeMessagingBridge.swift": [
        "kSecCSStrictValidate",
    ],
    SOURCE / "CredentialAutofillHelper.swift": [
        "kSecAttrAccessibleWhenUnlockedThisDeviceOnly",
    ],
    SOURCE / "ExtensionPageScript.swift": [
        "SecuritySanitizers.matchingSecurityOrigin",
        "SecuritySanitizers.isContainedRegularFile",
    ],
    SOURCE / "VerticalController.swift": [
        "SecuritySanitizers.sanitizedDownloadFilename",
        "SecuritySanitizers.matchingSecurityOrigin",
        "hasRecentNotificationInteraction",
        "fetchValidatedContextImage",
        "resolvedCredentialOrigin",
    ],
}


def verify_static_invariants():
    failures = []
    for path, tokens in REQUIRED_GUARDS.items():
        text = path.read_text(encoding="utf-8")
        for token in tokens:
            if token not in text:
                failures.append(f"{path.relative_to(ROOT)}: missing guard `{token}`")
    if failures:
        for item in failures:
            print(f"FAIL: {item}", file=sys.stderr)
        sys.exit(1)
    print(f"PASS: Static security invariants ({len(REQUIRED_GUARDS)} files verified)")


def main():
    verify_static_invariants()
    with tempfile.TemporaryDirectory(prefix="vertical-security-hardening-") as directory:
        fixtures = Path(directory)
        (fixtures / "TrShim.swift").write_text(
            "import Foundation\nfunc tr(_ key: String, _ args: CVarArg...) -> String { key }\n",
            encoding="utf-8",
        )

        with zipfile.ZipFile(fixtures / "valid.zip", "w") as zf:
            zf.writestr("manifest.json", json.dumps({"manifest_version": 3, "name": "Test", "version": "1.0"}))
        with zipfile.ZipFile(fixtures / "trailing-exec.zip", "w") as zf:
            zf.writestr("manifest.json", json.dumps({"manifest_version": 3, "name": "Test", "version": "1.0"}))
            zf.writestr("payload.dylib ", b"placeholder")

        binary = fixtures / "security-hardening-checks"
        subprocess.run(
            [
                "swiftc",
                "-swift-version", "5",
                str(fixtures / "TrShim.swift"),
                str(SOURCE / "SecuritySanitizers.swift"),
                str(SOURCE / "QAIsolationGuard.swift"),
                str(SOURCE / "SessionStore.swift"),
                str(SOURCE / "PasswordCSVHelper.swift"),
                str(SOURCE / "Migration/MigrationModels.swift"),
                str(SOURCE / "Migration/MigrationSQLiteReader.swift"),
                str(SOURCE / "CRXPackageHelper.swift"),
                str(ROOT / "Tests/SecurityHardeningChecks.swift"),
                "-o", str(binary),
            ],
            check=True,
        )
        subprocess.run([str(binary), str(fixtures)], check=True, timeout=25)


if __name__ == "__main__":
    main()
