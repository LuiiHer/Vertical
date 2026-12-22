#!/usr/bin/env python3
"""Compile and execute standalone Swift unit and isolation checks in temporary directories."""

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Sources/Vertical"
TESTS = ROOT / "Tests"


def main():
    with tempfile.TemporaryDirectory(prefix="vertical-unit-suites-") as directory:
        fixtures = Path(directory)
        tr_shim = fixtures / "TrShim.swift"
        tr_shim.write_text(
            "import Foundation\nfunc tr(_ key: String, _ args: CVarArg...) -> String { key }\n",
            encoding="utf-8",
        )

        suites = [
            (
                "AppearanceModeChecks",
                [SOURCE / "AppearanceSchedule.swift", TESTS / "AppearanceModeChecks.swift"],
            ),
            (
                "QuickSearchChecks",
                [SOURCE / "QuickSearch.swift", SOURCE / "QuickSearchCatalog.swift",
                 SOURCE / "SiteIdentity.swift", TESTS / "QuickSearchChecks.swift"],
            ),
            (
                "SiteTweaksChecks",
                [SOURCE / "SiteTweaks.swift", TESTS / "SiteTweaksChecks.swift"],
            ),
            (
                "TabWorkflowChecks",
                [SOURCE / "TabWorkflows.swift", SOURCE / "SiteIdentity.swift", TESTS / "TabWorkflowChecks.swift"],
            ),
            (
                "MediaPermissionLifecycleChecks",
                [SOURCE / "MediaPermissionLifecycle.swift", TESTS / "MediaPermissionLifecycleChecks.swift"],
            ),
            (
                "ExtensionFocusReplayChecks",
                [SOURCE / "ExtensionFocusReplay.swift", TESTS / "ExtensionFocusReplayChecks.swift"],
            ),
            (
                "CommandHistoryChecks",
                [SOURCE / "HistoryStore.swift", TESTS / "CommandHistoryChecks.swift"],
            ),
            (
                "FirstRunIsolationChecks",
                [
                    tr_shim,
                    SOURCE / "QAIsolationGuard.swift",
                    SOURCE / "BrowserProfile.swift",
                    SOURCE / "OnboardingState.swift",
                    SOURCE / "SessionStore.swift",
                    SOURCE / "HistoryStore.swift",
                    TESTS / "FirstRunIsolationChecks.swift",
                ],
            ),
        ]

        for name, files in suites:
            binary = fixtures / name
            subprocess.run(
                ["swiftc", "-swift-version", "5", *[str(path) for path in files], "-o", str(binary)],
                check=True,
            )
            arguments = [str(ROOT / "Resources/QuickSearchCatalog.json")] if name == "QuickSearchChecks" else []
            subprocess.run([str(binary), *arguments], check=True, timeout=25)


if __name__ == "__main__":
    main()
