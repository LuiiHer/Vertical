# Vertical Alpha launch backlog

Release base: `ad56de66935ac2c268b16d12b4058ab32b733824`.
The first checkpoint covers 01–08, 15–22 and 30–40. The other items require a separate decision. Verify historical fixes against the release candidate before reopening them. Prioritize stability, navigation, protection, session and privacy.

| ID | Work |
| --- | --- |
| 01 | Measure physical footprint per WebContent PID and host. |
| 02 | Map WebContent PIDs or use an external fallback with explicit attribution. |
| 03 | Deduplicate PIDs and report GPU and Networking separately. |
| 04 | Report median, p95, peak, recovery and latency. |
| 05 | Document manual WebKit logMemStats. |
| 06 | Distinguish heap capacity, size, extra memory, objects, documents and activity. |
| 07 | Repeat matched comparisons three times. |
| 08 | Cover idle, generation, typing, scrolling, switching, 30/60/120 seconds and long sessions. |
| 09 | Investigate post-GC retention without inferring a leak. |
| 10 | Avoid oversized snapshots and keep SIP enabled. |
| 11 | Take bounded CPU samples and avoid overlapping instrumentation. |
| 12 | Assess host KVO, state updates, disk, animation and main-thread work. |
| 13 | Test shared-pool latency independently of memory. |
| 14 | Review WebView configuration, UA and caching for regressions. |
| 15 | Assess per-WebView native audio observation and teardown. |
| 16 | Use a minimal public audio fallback. |
| 17 | Remove the AudioContext constructor hook. |
| 18 | Remove the HTMLMediaElement.play wrapper. |
| 19 | Remove redundant audio listeners. |
| 20 | Limit media scans to demand and remove redundant polling. |
| 21 | Aggregate frames and reset on navigation. |
| 22 | Verify mute/unmute and remove the stale AudioContext reference. |
| 23 | Verify audio and notification badges across normal and pinned tabs and favorites. |
| 24 | Review Notification shim, permissions and APIs. |
| 25 | Verify script idempotence and content worlds. |
| 26 | Restrict CWS injection to applicable destinations. |
| 27 | Check gestures before Peek DOM or frame work. |
| 28 | Review linear WeakRef scans for hibernation safety and cost. |
| 29 | Coalesce UI updates and events. |
| 30 | Compare adaptive 2/1/0 attachment with zero on the same workload. |
| 31 | Test detach with DOM, history and session retained. |
| 32 | Measure reattach, first frame and visible flicker. |
| 33 | Protect visible split views, playback, calls, capture, PiP, fullscreen and generation. |
| 34 | Consider throttle only if measurements justify it. |
| 35 | Audit activity assertions, plist settings and test flags. |
| 36 | Let macOS manage App Nap. |
| 37 | Handle occlusion, minimization and multiple windows. |
| 38 | Pause unnecessary hidden-window work. |
| 39 | Preserve playback, calls, downloads, streaming and notifications. |
| 40 | Verify Energy and assertions on the candidate. |
| 41 | Audit KVO, delegates, closures, timers and CWS teardown without clearing shared controllers. |
| 42 | Close media and capture only on permanent destruction. |
| 43 | Verify tabs, windows, Peek and Little Arc close without residues. |
| 44 | Identify residual processes without killing shared services. |
| 45 | Keep hibernation configurable and protect drafts and streaming. Serialize if peaks justify it. |
| 46 | Verify normal/warning/critical pressure behavior and callback cost. |
| 47 | Preserve stock uBOL defaults and protection. |
| 48 | Verify native rules and uBOL installation, worlds and coexistence. |
| 49 | Examine fetch proxies and telemetry retries while preserving tracker blocking. |
| 50 | Measure cosmetic and scriptlet cost and verify popup QA. |
| 51 | Review extension context, workers, permissions, restarts, popups and offscreen behavior. |
| 52 | Measure Wappalyzer CSS and cache on demand. |
| 53 | Verify Bitwarden inline UI, autofill, biometrics, saving and popup. |
| 54 | Investigate public iCloud Passwords APIs, signing, entitlements, distribution and Search UI behavior. |
| 55 | Test YouTube, anime and redirect blocking, CWS and uBOL/MV2 compatibility. |
| 56 | Verify absence of unauthorized first-party telemetry. |
| 57 | Verify Clear Mode hover without reflow or ghosting. |
| 58 | Verify persistent hover favicons, size and live borders. |
| 59 | Center and verify native window controls. |
| 60 | Verify Liquid Glass, blur, frame and divider treatment at 60–120 Hz. |
| 61 | Verify scroll, trackpad and pinch. |
| 62 | Verify pinned/favorite layout and deduplicated badges. |
| 63 | Verify folders, groups, ordering, windows, Spaces and switch previews. |
| 64 | Verify session, favorites, folders, colors, SPA and recovery. |
| 65 | Verify per-Space color and site themes. |
| 66 | Verify command bar blur, autocomplete, history and focus. |
| 67 | Verify Peek and Little Arc context actions, drag and promotion without residues. |
| 68 | Verify compact download UI and progress. |
| 69 | Verify Cmd+Shift+C, URL focus and shortcuts. |
| 70 | Review macOS settings, language and performance. |
| 71 | Verify onboarding, Enable feedback and absence of UI sounds. |
| 72 | Review import/export across Zen, Dia, Ardia, Search, Helium, Vivaldi, Brave, Safari, Arc and Chrome. Protect secrets in bookmarks/history/password CSV/extension workflows. |
| 73 | Review DMG, signing, notarization, reproducibility, GitHub privacy, licenses and README. |
| 74 | Track the isolated-QA host memory incident separately from release. |

Retain configurable 15-minute default hibernation, stock uBOL and Bitwarden. Publication requires explicit authorization.
