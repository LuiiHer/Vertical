# Vertical WebKit — Agent Engineering Guidelines

This document defines the mandatory development rules, architectural standards, and workflow protocols for any automated agent or engineer contributing to Vertical.

---

## 1. Core Principles & Philosophy
- **Idiomatic Swift & Apple Platforms**: Write clean, modern Swift targeting AppKit and WebKit on macOS 14.0+ (Sonoma and newer). Use native SwiftUI where appropriate for preferences and overlays.
- **Public Apple APIs First & Guarded Compatibility Adapters**: Use documented public Apple APIs by default. Never link private frameworks, invoke undocumented Mach/XPC calls, or introduce new private WebKit SPI. Existing runtime-checked WebKit adapters are restricted to `Sources/WebKitAudioSPI/WebKitAudioSPI.m` (`_isPlayingAudio`, `_mediaMutedState`, `_setPageMuted:`, `_displayCaptureState`, `_setAllowsPictureInPictureMediaPlayback:`, `_windowOcclusionDetectionEnabled`, `_setWindowOcclusionDetectionEnabled:`), `WebInspectorAdapter` (`_inspector`, `_setDeveloperExtrasEnabled:`), and Picture-in-Picture delegate callbacks; every lookup must guard dynamically (`responds(to:)` / `NSMethodSignature` / `@try`), fail safely without crashing across macOS updates, and stay inventoried in `KNOWN_ISSUES.md`.
- **Security & Privacy by Design**:
  - Never bypass sandbox controls, access controls, or permission prompts.
  - Never intercept, read, log, or exfiltrate sensitive user data, passwords, or Keychain secrets.
  - Content scripts and JavaScript bridges (`WKScriptMessageHandler`) must validate all incoming messages, origins, and payload types.
  - Extension integrations must respect WKWebExtension sandboxing and official protocols.
- **Zero Regressions & No Placeholders**:
  - Every change must preserve existing features, user data, active sessions, cookies, history, and window state.
  - Never leave placeholder stubs, dummy functions, or unfulfilled `TODO` blocks in production code.
- **No Unnecessary Abstractions or Bloat**: Keep code lean and purposeful. Avoid premature general-purpose frameworks, unnecessary micro-dependencies, or complex indirection layers.

---

## 2. Language & Documentation Standards
- **English-First Project**: Vertical is English-first for both developers and users. Write all code, Swift identifiers, types, function names, properties, source comments, documentation, `README.md`, user-facing UI copy, commit messages, pull request titles/descriptions, and changelogs in clear, natural, concise, specific **English**.
- **No AI Filler or Redundant Comments**:
  - Avoid AI-generated boilerplate, hype, or conversational filler in code, docs, commits, and PRs.
  - Comments must explain *why* (rationale, edge cases, workarounds, concurrency guarantees, lifecycle constraints), never restate what the code already says (e.g., `// Set title to tab name`).
- **Localization Architecture**:
  - Keep user-facing strings separated from internal domain logic and respect the existing localization architecture (`Resources/en.lproj`, `Resources/es.lproj`, `tr(...)`).
  - Do not bypass localization tables or break existing localized string keys when updating UI copy.

---

## 3. Architecture & Modularity
- **Separation of Concerns**: Decompose monolithic files. `VerticalController.swift` must delegate specialized concerns (tab management, navigation, bridge dispatch, audio routing, session storage, and test runners) to dedicated, cohesive modules.
- **macOS Decoupling**: Keep domain logic (session management, history, bookmarks, tabs, profiles) decoupled from concrete AppKit/NSView rendering to enable future platform portability.
- **Thread Safety & Concurrency**:
  - UI updates and WebKit view modifications must occur strictly on the `@MainActor` / main thread.
  - Background operations (disk I/O, Favicon fetching, database persistence) must run asynchronously without blocking the main run loop.

---

## 4. Testing, QA & Isolated Builds
- **Isolated QA First**:
  - Always validate changes in an isolated build (`build/Vertical Alpha QA.app`, using `./Scripts/build-app.sh --isolated`) with its own sandboxed data directory (`~/Library/Application Support/VerticalQA`).
  - Run the automated test suites (`--qa-nav-suite`, `--qa-p012`, etc.) before presenting work for review.
- **Extension Compatibility Validation**:
  - Compatibility claims require installing and opening the extension through the normal GUI in an isolated Release build, then restarting the app and opening it again without test flags.
  - Automated checks supplement this manual validation.
- **Harness Safety**:
  - Multi-window test runners must verify that auxiliary windows do not trigger recursive QA suites (e.g., checking `openWindows.count <= 1`).
  - **Prohibited QA Profile Resolution & `HOME`/`CFFIXED_USER_HOME` Overrides**: QA harnesses, tests, and standalone scripts must **NEVER** invoke `BrowserProfile.resolve(...)` with the production bundle identifier (`com.vertical.webkit`) or `forceQA: false`, and must **NEVER** rely on `HOME` or `CFFIXED_USER_HOME` environment overrides (Foundation's `FileManager.urls(for: .applicationSupportDirectory, ...)` and `homeDirectoryForCurrentUser` can ignore `HOME` and resolve the real user's `~/Library`). Always construct QA profiles exclusively with `BrowserProfile.isolatedTemporary(root:...)` and validate explicit temporary roots through `QAIsolationGuard` (canonical paths, symlink rejection, fail-closed before any I/O), and **NEVER** read `~/Library`, real user profiles, or Keychain from QA.
- **Data Protection & Backups**:
  - Create reversible backups of configuration or database files before migrations.
  - Never wipe or overwrite existing user profiles, tabs, or session state.

---

## 5. Code Signing, Permanent Private Backups & Deployment Boundaries
- **Explicit Stable Signing**:
  - Always sign using explicit Apple Development identities via `./Scripts/build-app.sh --stable-dev-sign`.
  - **Never** fall back silently to ad-hoc (`-`) signing when stable signing is requested; surface certificate or identity errors immediately.
- **Permanent Private Backup Policy (Mandatory for All Agents)**:
  - Use only the maintainer-authorized private backup remote; verify its identity and private visibility before any push.
  - **Do NOT touch other remotes**, change repository visibility, push publicly, or publish releases without separate explicit authorization.
  - **Mandatory Persistent Worktrees (Never `temporary storage`-Only Source)**:
    - Persistent branches and worktrees must live on non-volatile storage outside `temporary storage` (for example under `${VERTICAL_WORKTREES_ROOT:-../vertical-worktrees}`). Volatile `temporary storage` directories may only hold disposable build caches or ephemeral QA artifacts, never the sole copy of any commit or source change.
  - **Commit + Private Push Cadence**:
    - Every agent must create scoped, audited commits and push them (fast-forward only) to the private `webkit` remote after every significant milestone AND before ending a session, handing off, rebooting, or building/installing a release bundle.
    - Keep `main` strictly for verified, stable builds. Use separate branches (`work/*`, `exp/*`, `recovery/*`, `hotfix/*`) for ongoing work and experiments; never force-push (`git push --force`) or rewrite shared history.
    - Preserve real contributor Git authorship without fabricating commit dates, empty commits, or exposing private email addresses in shared reports.
  - **Strict Content Hygiene & Post-Push Verification**:
    - Audit every diff before committing/pushing: never include secrets, tokens, `.env` files, keys, personal paths, user profiles, vaults, cookies, logs, binaries, QA screenshots, or build artifacts.
    - Verify `git remote get-url webkit`, run fast-forward `git push webkit <branch>`, and confirm the remote SHA via `git ls-remote webkit refs/heads/<branch>`.
    - Report pushed commit SHAs, branch names, and exact checks/limitations run.
- **Strict UX, Security & Authorization Boundaries**:
  - Preserve existing UX, animations, Liquid Glass appearance, accessibility, DNR/content-blocking filters, and safety invariants.
  - **Do NOT deploy to, restart, or terminate the user's habitual application (`${VERTICAL_HABITUAL_APP:-<repo-root>/build/Vertical Alpha Native.app}`) without explicit user permission.**

---

## 6. Parameterized Integration & Pre-Deploy Preflight
- **Integration Paths & Branch Parameters**:
  - Configure paths via environment variables or repository-relative defaults instead of hardcoded machine paths:
    - `VERTICAL_REPO_ROOT` (primary repository checkout containing local work and `${VERTICAL_HABITUAL_APP}`)
    - `VERTICAL_WORKTREES_ROOT` (persistent worktree directory outside `temporary storage`)
    - `VERTICAL_INTEGRATION_WORKTREE` (active persistent integration worktree for `${VERTICAL_INTEGRATION_BRANCH:-work/browser-essentials}`)
    - `VERTICAL_QA_APP` (`<worktree>/build/release/Vertical Alpha QA.app` or isolated QA output path)
  - Never deploy stale unverified branches or ad-hoc (`TeamIdentifier=not set`) builds to `${VERTICAL_HABITUAL_APP}`.
  - Preserve any local uncommitted artwork/code in `${VERTICAL_REPO_ROOT}` (such as `Resources/NewTabLogos/principal.png` and `Sources/Vertical/UI/NewTabGlass.swift`); never run destructive `git reset`, `git clean`, `stash`, or overwrite operations there.
- **Mandatory Pre-Deploy Checks (Fail Closed)**:
  1. Confirm `HEAD` in `${VERTICAL_INTEGRATION_WORKTREE}` is clean, audited, and fast-forward backed up on the authorized private backup remote.
  2. Build with `./Scripts/build-app.sh --configuration release --stable-dev-sign`.
  3. Verify `CFBundleIdentifier == com.vertical.webkit`, `arm64` binary, matching `TeamIdentifier`, `codesign --verify --deep --strict`, and `Contents/Resources/BundledExtensions/ubol-stock/manifest.json` before replacing the habitual app.
  4. On authorized replacement: gracefully quit the running habitual PID to flush session state, create a timestamped `.app` backup, atomically swap the bundle, relaunch the same normal profile, and verify the new PID, executable SHA-256, strict signature, and restored window.
