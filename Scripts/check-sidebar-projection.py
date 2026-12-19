#!/usr/bin/env python3
"""Compile production projection and value types without building or opening Vertical."""

from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
ui = root / "Sources/Vertical/UI"
source = (ui / "BrowserState.swift").read_text()
models = source[source.index("struct SidebarGroup:"):source.index("public struct ExtensionItem:")]
with tempfile.TemporaryDirectory(prefix="vertical-projection-") as directory:
    types = Path(directory) / "Models.swift"
    types.write_text("func tr(_ text: String) -> String { text }\n" + models)
    binary = Path(directory) / "check"
    subprocess.run(
        ["swiftc", str(types), str(ui / "SidebarProjection.swift"),
         str(ui / "FavoriteGridMetrics.swift"),
         str(root / "Tests/SidebarProjectionChecks.swift"), "-o", str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
