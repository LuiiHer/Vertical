#!/usr/bin/env python3
"""Compile and execute standalone extension subsystem checks against production modules."""

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Sources/Vertical"


def main():
    with tempfile.TemporaryDirectory(prefix="vertical-ext-checks-") as td:
        tmp = Path(td)
        stub = """
import Foundation
import WebKit

func tr(_ format: String, _ args: CVarArg...) -> String {
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args)
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionPopupHost {
    static let shared = ExtensionPopupHost()
    func beginNativeMessagingInteraction(for context: WKWebExtensionContext) -> UUID? { UUID() }
    func endNativeMessagingInteraction(tokenID: UUID) {}
}
"""
        stub_file = tmp / "Stubs.swift"
        stub_file.write_text(stub, encoding="utf-8")

        binary = tmp / "ext-checks"
        cmd = [
            "swiftc",
            "-swift-version", "5",
            str(stub_file),
            str(SOURCES / "QAIsolationGuard.swift"),
            str(SOURCES / "ExtensionAdaptationLayer.swift"),
            str(SOURCES / "CRXPackageHelper.swift"),
            str(SOURCES / "ExtensionCompatibilityEngine.swift"),
            str(SOURCES / "NativeMessagingBridge.swift"),
            str(ROOT / "Tests/ExtensionSubsystemChecks.swift"),
            "-o", str(binary),
        ]
        subprocess.run(cmd, check=True)
        res = subprocess.run([str(binary)], text=True, capture_output=True)
        if res.returncode != 0:
            raise RuntimeError(f"ext-checks failed ({res.returncode}): stdout={res.stdout} stderr={res.stderr}")
        print(res.stdout.strip())


if __name__ == "__main__":
    main()
