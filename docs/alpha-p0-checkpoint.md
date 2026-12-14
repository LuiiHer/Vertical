# Alpha P0 checkpoint

Base: `ad56de66935ac2c268b16d12b4058ab32b733824`.
Run all QA against the native **isolated** bundle, one process at a time. Its QA profiles are separate from the habitual installation. The working configuration keeps the adaptive 2/1/0 warm pool, inactive scheduling at `.suspend`, and the existing configurable 15-minute hibernation default.

## Footprint

```shell
Scripts/qa-footprint.py inventory > /tmp/vertical-webkit-before.json
Scripts/qa-footprint.py snapshot "$qa_pid" --exclude-inventory /tmp/vertical-webkit-before.json
Scripts/qa-footprint.py snapshot "$qa_pid" --webkit "$known_webcontent_pid" "$known_gpu_pid"
```

The script reads `ri_phys_footprint` from public Darwin process accounting. A row is a single PID with a start time to spot PID reuse. Failed reads retain the PID and return null bytes. The inventory difference is a set of **candidate** WebKit processes, since launchd is their parent and other apps can start helpers concurrently. Keep host, WebContent, GPU, Networking and WebExtension rows separate. Use explicit WebKit PIDs only when independently identified. Avoid summing unrelated or shared helpers into an ownership estimate.

For a matched foreground run:

```shell
Scripts/benchmark-alpha-conversation.py "$qa_bundle" --log /tmp/vertical-foreground.log > /tmp/vertical-foreground.jsonl
```

The loopback fixture seeds a fresh QA profile, restores one active tab, and grows the same document from 100 to 500 synthetic turns while editing and scrolling. It captures growth markers and 30/60/120-second recovery with the page open. Run without an inspector and keep the QA window foreground. Use three serial matched repetitions for conclusions. Median and nearest-rank p95 refer to sampled points, and the highest sample is a lower bound on peak. Separate host switch timing from the double-animation-frame proxy and from first composited frame or flicker.

For a one-off external WebKit diagnostic, manually send `/usr/bin/notifyutil -p com.apple.WebKit.logMemStats` and inspect the relevant local unified log entries by PID. This notification is system-wide. Keep those logs local. Heap capacity, live heap size, extra memory, object/document counts, activity, RSS, dirty pages and physical footprint are different measurements.

## Audio

Public WebKit headers expose playback state and media capture state. This build uses an isolated-world HTML media event monitor and aggregates audible document IDs. The monitor removes its listeners with its document and the controller removes its bridge during WebView teardown. Navigation clears the tab's aggregate. Audibility is a heuristic for connected HTML media. Sound produced solely through Web Audio, instantaneous silence within an audio track, unusual frame or media teardown, and full-frame muting need further verification. The existing mute command affects main-document HTML media. The fixture exercises local audible media, mute/unmute, concurrent frame reporting and navigation reset.

## Attachment and App Nap

The `--qa-warm-pool-zero` option applies only to the loopback tab-switch fixture in an isolated build. It cannot enable zero attachment for regular browsing. `--qa-warm-pool-frames` reports a double-`requestAnimationFrame` latency proxy and verifies that the original document token survives switching. Keep production policy until first composited frame, flicker and live media/generation protection can be verified.

The source, build script and resources had no explicit App Nap override or power assertion. The app continues to rely on macOS scheduling. Host card auto-refresh uses per-window occlusion and minimization. Hover previews cancel when the window is hidden. The changes do not suspend WebKit or page activity.

## Personal test continuation

The default stage detaches inactive WebViews without reloading or destroying them. It keeps visible split pages, fullscreen, Picture-in-Picture, capture, audible playback, in-flight navigations and downloads attached where applicable. ChatGPT origins are conservatively retained because WebKit loading state cannot identify an in-page generation. Hidden retained views are excluded from split geometry. Hibernation remains a separate policy with the existing configurable 15-minute default. Launch with `--adaptive-warm-pool` to restore the previous bounded policy locally.

The desktop test uses optional WebKit SPI for page-wide audible state, mute, display capture detection and Picture-in-Picture notifications. The Objective-C adapter checks API availability, handles KVC/registration exceptions, checks mute signatures and changes only the audio flag. The isolated HTML media observer is installed on view creation if native observation cannot register or if `--disable-native-tab-audio` is passed. The fallback cannot observe arbitrary Web Audio and uses main-document HTML mute. This private SPI is for the authorized local desktop trial. Public distribution compatibility is unverified and the SPI is unsuitable for Mac App Store distribution.

Normal tab and preview teardown explicitly invalidates the audible observer. Popup teardown leaves inherited content controllers alone. The existing notification, Peek and CWS document guards were checked. Their broader lifecycle, CWS ownership, and hibernation listener refactors are deferred.

Open backlog work includes repeated matched foreground measurement and host attribution (04, 06–14), real-site audio and pinned/favorite coverage (15–23), remaining bridge and listener work (24–29), first-frame and live PiP/call/streaming validation (32–33), App Nap energy validation (37–40), full teardown and extension lifecycle (41–56), existing navigation/geometry failures (57–70 where relevant), and later launch work (71–74). An opt-in local installation is separate from release approval.

## Input and favorite audio hotfix

An isolated same-origin fixture reproduced a wrong hit result on the installed 6b31c3a code. With a selected pinned tab visible, hit testing chose the overlapping, retained WebView. PageHost presentation order is now authoritative for hit testing and Window first-responder eligibility. Focus is relinquished before moving an inactive page out of the displayed set. Split panes remain eligible, and chrome and preview focus continue through the existing responder chain.

Favorite mute is a separate button outside the selection button. Its target is the same stable tab ID that supplies the displayed favorite badge. The public-event fallback records playback independently from audibility, so muting a background favorite no longer detaches a still-playing view before it can be unmuted.

## Bounded lifecycle checkpoint

| Backlog item | Status |
| --- | --- |
| 27 | Ordinary clicks exit Peek's handler before link DOM work. Existing context/drag gestures keep their own checks. |
| 35–36 | Reviewed activity assertions and bundle keys. Existing macOS App Nap policy is used. No forced pressure or GC was added. |
| 29, 41, 43 | Partial. Window lifecycle owns and unregisters hibernation notifications, eleven redundant QA observer pairs were removed, eligible window teardown invalidates tab observers, and CWS bridge removal is scoped to owned views. Shared popup content controllers and root-session persistence paths are preserved. Full extension and multi-window lifecycle verification is pending. |
| 28, 45 | Partial. Automatic sweeps scan downloads once and iterate tabs once, then validate membership and downloads when asynchronous answers arrive. Existing timeout and draft safety are preserved. The WeakRef tracker is unchanged. |
| 24–26 | Notification and CWS document guards remain in place. A compatibility fixture is required before changing permission behavior or moving storefront injection across navigation. |
| 30–34, 37–40 | Attachment remains independent of hibernation. ChatGPT retains the conservative attachment exception because no validated signal distinguishes live generation from idle SPA state. First-frame and real streaming validation, matched memory measurements and Energy checks remain pending. |
| 48, 51, 53 | uBOL packaging and extension runtime configuration are unchanged. Full uBOL/Bitwarden lifecycle and compatibility runs remain pending. |

This checkpoint reduces retained observers and scanning work. It has no new measurement of physical memory savings.

## Site-independent attachment and background work

- **30–31, 33 (short functional scope)** — Removed the ChatGPT hostname exemption. Existing media, capture, Picture-in-Picture, fullscreen, split and download checks still decide attachment. The public WebKit suspension policy is unchanged. The isolated fixture acknowledged 4/4 SSE events and 4/4 incremental Fetch chunks during an 18-second detached interval, then verified the same WebView, draft, session storage and focus. Long-lived streams, real X/ChatGPT sessions and native calls remain open. No site-specific scheduling or network interception was added.
- **25, 28** — The hibernation script has an idempotence guard. A WeakSet deduplicates edits without traversing existing references per input. The eligibility check still traverses live references and keeps a sticky guard for observed detached controls until submission. The timeout, media checks and configurable inactivity threshold remain independent of attachment.
- **29, 41, 43 (partial)** — Coalesced loading/back/forward/title KVO into a pending refresh per bound tab. Old callbacks cannot update replacement views. Only the displayed primary WebView drives background color. Favicons use the existing deferred session write. Closed windows remove their event monitor and cancel hover, toast and pending chrome work. Held views are excluded from drag and drop as well as clicks and keyboard focus. Full root-window view release and extension lifecycle auditing still require separate fixtures.
- **01–08 (partial)** — One matched 100-turn pair, 9/9 foreground samples per build, no inspector. Host peak 451.3/335.5 MiB (reference/candidate), host median 190.7/188.5 MiB. WebContent candidate aggregate peaked at 110.3/110.4 MiB and GPU at 26.2/26.0 MiB. At 30 seconds the same document's host reported 316.5/299.8 MiB, WebContent 76.6/76.5 MiB and GPU 12.6/12.5 MiB. WebKit PID ownership is inferred from prelaunch inventory, with no direct mapping to tabs. The measured candidate is `01cbd32`, before the window and favicon follow-up. A single pair does not establish savings or a regression.
- **Native paste** — The QA fixture preserves the general clipboard and exercises WebKit's native macOS Services reader with a unique named pasteboard, synthetic text and a valid PNG. Only the selected composer receives the data. This covers native paste ingestion and selected-responder routing. Exact Cmd+V from the populated system pasteboard remains untested.
- **Pending** — 09–14 repeated host/WebContent diagnosis, shared pool/cache changes; 15–23 remaining real-site audio and distribution checks; 24–26 Notification/CWS behavior and script scope; 27 remaining non-click gesture review; 32–34 first-frame, long-stream/capture and scheduling coverage; 37–40 Energy and live window cases; 41–56 deeper teardown, extension worker/context lifecycle, uBOL/Bitwarden/Wappalyzer compatibility and attribution. Existing isolated popup and audio tests are kept. No worker policy, extension permissions, host power assertion or user profile was modified.

Reproduce the short memory fixture with `swiftc Scripts/qa-foreground.swift -o /tmp/vertical-qa-foreground` and `Scripts/benchmark-alpha-conversation.py <isolated-bundle> --brief --foreground-probe /tmp/vertical-qa-foreground --log <app-log>`. Run the reference and candidate serially. The detached transport fixture is `python3 Scripts/qa-detached-stream.py <isolated-bundle> --log <app-log>`. The focus and named pasteboard fixture accepts `--qa --qa-input-isolation --qa-native-pasteboard` on the isolated binary.
