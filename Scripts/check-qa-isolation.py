#!/usr/bin/env python3
"""Static regression check for QA profile isolation and clean-bootstrap boundaries.

Inspects repository source, tests, scripts, and documentation statically without
building, executing app binaries, or reading user directories.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Sources/Vertical"
TESTS = ROOT / "Tests"
SCRIPTS = ROOT / "Scripts"


def fail(failures, rel, message):
    failures.append(f"{rel}: {message}")


def main():
    failures = []

    guard_file = SOURCES / "QAIsolationGuard.swift"
    profile_file = SOURCES / "BrowserProfile.swift"
    onboarding_file = SOURCES / "OnboardingState.swift"
    session_file = SOURCES / "SessionStore.swift"
    history_file = SOURCES / "HistoryStore.swift"
    export_file = SOURCES / "VerticalExportService.swift"
    first_run_test = TESTS / "FirstRunIsolationChecks.swift"
    agents_doc = ROOT / "AGENTS.md"
    audit_doc = ROOT / "docs/privacy-qa-harness-audit.md"

    for required in (
        guard_file, profile_file, onboarding_file, session_file,
        history_file, export_file, first_run_test, agents_doc, audit_doc,
    ):
        if not required.is_file():
            fail(failures, required.relative_to(ROOT), "required file missing")

    if failures:
        for item in failures:
            print(f"FAIL: {item}", file=sys.stderr)
        return 1

    guard_src = guard_file.read_text(encoding="utf-8")
    for token in (
        "enum QAIsolationError",
        "enum QAIsolationGuard",
        "static func rejectSymlink(",
        "static func rejectProductionOrLibraryPath(",
        "static func validatedTemporaryDirectory(",
        "static func writeRestrictedAtomic(",
    ):
        if token not in guard_src:
            fail(failures, "Sources/Vertical/QAIsolationGuard.swift", f"missing `{token}`")

    profile_src = profile_file.read_text(encoding="utf-8")
    for token in (
        "static func isolatedTemporary(",
        "func requireIsolatedRoot(",
        'appendingPathComponent("Vertical WebKit", isDirectory: true)',
        "QAIsolationGuard.validatedTemporaryDirectory",
    ):
        if token not in profile_src:
            fail(failures, "Sources/Vertical/BrowserProfile.swift", f"missing `{token}`")

    # Normal-user production resolution must remain intact.
    if 'return Self(qaID: nil, root: root, sessionFile: root?.appendingPathComponent("session.json"), websiteStoreID: nil)' not in profile_src:
        fail(failures, "Sources/Vertical/BrowserProfile.swift", "normal user profile resolution altered")

    # Storage layers must enforce symlink rejection.
    if "QAIsolationGuard.rejectSymlink" not in onboarding_file.read_text(encoding="utf-8"):
        fail(failures, "Sources/Vertical/OnboardingState.swift", "missing symlink guard")
    if "QAIsolationGuard.rejectSymlink" not in session_file.read_text(encoding="utf-8"):
        fail(failures, "Sources/Vertical/SessionStore.swift", "missing symlink guard")
    if "Darwin.lstat" not in history_file.read_text(encoding="utf-8"):
        fail(failures, "Sources/Vertical/HistoryStore.swift", "missing symlink lstat guard")
    if "QAIsolationGuard.writeRestrictedAtomic" not in export_file.read_text(encoding="utf-8"):
        fail(failures, "Sources/Vertical/VerticalExportService.swift", "must delegate atomic restricted writes to QAIsolationGuard")

    # BrowserProfile.resolve(...) must never be called outside BrowserProfile.swift (except negative QA-only tests).
    self_path = Path(__file__).resolve()
    for path in sorted(list(SOURCES.rglob("*.swift")) + list(TESTS.glob("*.swift")) + list(SCRIPTS.rglob("*.py"))):
        if path.resolve() == self_path:
            continue
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        if path != profile_file and path != first_run_test and re.search(r"\bBrowserProfile\.resolve\s*\(", text):
            fail(failures, rel, "prohibited BrowserProfile.resolve(...) call outside BrowserProfile.swift")
        if path != profile_file and "CFFIXED_USER_HOME" in text:
            fail(failures, rel, "prohibited CFFIXED_USER_HOME reliance in code/tests/scripts")

    # QA harnesses and tests must never reference production profiles, hardcoded instance UUIDs, or fixed /tmp artifact paths.
    qa_swift_files = sorted(
        list(TESTS.glob("*.swift"))
        + [p for p in SOURCES.glob("*QA*.swift")]
    )
    forbidden_qa_patterns = [
        ("Library/Application Support/Vertical WebKit", "references production Application Support profile"),
        ("F1B213B6-2A15-40E3-BB93-283537558544", "contains hardcoded machine extension instance UUID"),
        ("/tmp/neon_", "writes QA artifact to fixed /tmp path instead of isolated root"),
        ("/tmp/qa_inline_menu", "writes QA artifact to fixed /tmp path instead of isolated root"),
        ("/tmp/ubol-stock-unmodified", "hardcodes /tmp fixture path instead of temporaryDirectory/env"),
        ("com.vertical.webkit\"", "references production bundle identifier"),
        ("forceQA: false", "passes forceQA: false"),
    ]
    for path in qa_swift_files:
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8")
        for needle, reason in forbidden_qa_patterns:
            if needle in text:
                fail(failures, rel, reason)

    controller_src = (SOURCES / "VerticalController.swift").read_text(encoding="utf-8")
    for needle, reason in (
        ("Library/Application Support/Vertical WebKit", "references production Application Support profile"),
        ("F1B213B6-2A15-40E3-BB93-283537558544", "contains hardcoded machine extension instance UUID"),
        ("/tmp/qa-glance-preview.png", "writes QA screenshot to fixed /tmp path"),
        ("/tmp/qa-float-preview.png", "writes QA screenshot to fixed /tmp path"),
    ):
        if needle in controller_src:
            fail(failures, "Sources/Vertical/VerticalController.swift", reason)

    # First-run isolation test must exercise all required invariants.
    first_run_src = first_run_test.read_text(encoding="utf-8")
    for token in (
        "BrowserProfile.isolatedTemporary",
        "requireIsolatedRoot",
        "QAIsolationGuard.validatedTemporaryDirectory",
        "QAIsolationError.productionPathForbidden",
        "QAIsolationError.outsideTemporaryRoot",
        "QAIsolationError.nonCanonicalPath",
        "QAIsolationError.symlinkRejected",
        "QAIsolationError.missingIsolatedProfile",
    ):
        if token not in first_run_src:
            fail(failures, "Tests/FirstRunIsolationChecks.swift", f"missing `{token}` check")

    # Documentation must explicitly state the prohibition.
    agents_src = agents_doc.read_text(encoding="utf-8")
    audit_src = audit_doc.read_text(encoding="utf-8")
    if "BrowserProfile.isolatedTemporary" not in agents_src or "CFFIXED_USER_HOME" not in agents_src:
        fail(failures, "AGENTS.md", "missing documented QA profile isolation prohibition")
    if "BrowserProfile.isolatedTemporary" not in audit_src or "QAIsolationGuard" not in audit_src:
        fail(failures, "docs/privacy-qa-harness-audit.md", "missing documented QA profile isolation invariant")

    for item in failures:
        print(f"FAIL: {item}", file=sys.stderr)
    print(f"[QA_ISOLATION_CHECK] checked static invariants; {len(failures)} findings")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
