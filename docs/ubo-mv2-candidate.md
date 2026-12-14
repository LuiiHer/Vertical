# uBlock Origin MV2 candidate

The candidate adds the original upstream 1.76.0 popup, dashboard and background
engine to the native QA build. The build verifies the SHA-256 of the known MV2
ZIP before unpacking, then applies the auditable host changes in
`Scripts/ubo-qa/adapt.py`. The original distribution and corresponding source
snapshot are retained separately with their notices.

```sh
work="$(mktemp -d)"
Scripts/build-app.sh --ubo-qa "$work/build" --ubo-upstream /path/to/upstream.zip --stable-dev-sign --configuration debug
app="$work/build/Vertical uBO Lab.app"
python3 Scripts/ubo-qa/check.py "$app" /path/to/uBlock0.chromium
```

Launch the QA bundle directly for normal tabs and its uBlock Origin menu.
The ordinary launch uses a profile tied to its unique QA bundle identity.
Automated QA runs use disposable roots. Private windows retain their existing
isolated store and Shield behavior.

The original lists remain available to the extension engine. The host does
not project their network decisions. The popup's MV2 counters are not WebKit
network counters. The native host omits the network logger and withholds the
original public resource glob because WebKit cannot enforce its original
blocking guard. This limits picker and resource-backed scriptlets.

## DNR fixture correction

The first fixture used `||localhost/path` against `localhost:port/path`. This
cannot match the port between the host and the slash. The fixture now sends
absolute, anchored URLs including the runtime port. On macOS 27.3, WebKit DNR
then blocked the image before it reached the server, admitted it after an
exception update and redirected the script to the upstream local replacement
with zero origin hits. This verifies the separate fixture's DNR context.

The frame-scoped rule still produced two origin hits. WebKit translates
`initiatorDomains` to `if-frame-url`, with a regex that requires a slash after
the domain. A non-default port therefore prevents the rule from matching. A draft research patch adding the optional port (kept out of curated source exports pending upstream revision/license attribution) applies to the reference source and its regex was checked against port, port-free and wrong-domain cases. It was not built or applied to the system WebKit.

## A WebKit API for blocking listeners

The proposal would add a bounded, asynchronous policy stage before
`WebLoaderStrategy::scheduleLoad` commits the resource load and a coordinated
navigation-stage check before loading a main document. Each navigation or
subresource load must enter exactly one request-stage gate for its current URL.
Redirects re-enter with a bounded hop count. Cached resources must also pass
the policy check. Workers, keepalive, WebSockets and preloads need explicitly
mapped entry points and test cases before the API can claim complete coverage.

A WebProcess-to-UIProcess asynchronous request would include a load identifier,
resource kind, destination URL, top-document and initiating origins, and
authoritative page/frame identifiers already known to the engine. The
UIProcess would resolve the tab and extension context, enforce both host
permission and profile/private eligibility, and then dispatch a blocking event
to the eligible extension background. The reply would be a single typed
allow, cancel or validated redirect. Header policy belongs in distinct
request-header and response-header phases with separate authorization.
Response-body modification needs a separate stream design.

The pending load is owned by the loader. It must be cancelled if its frame,
context or page disappears. Late or duplicate replies are discarded. If the
extension process is unresponsive, the loader applies a bounded fail-open
deadline and reports the timeout as such. Extension-generated traffic must
avoid recursive dispatch to itself. Redirect handling must preserve WebKit's
normal URL, CSP, CORS and credential checks. No request cookies or bodies are
required for this first gate.

Decision caching is safe only for an explicit cacheable reply. Entries must be
partitioned by profile, extension, permissions, policy generation, top origin,
initiator, destination, resource type and any declared tab/frame dependency.
A change of rules, trusted sites, permissions, navigation context or extension
lifetime revokes dependent entries before accepting further cached decisions.
Timeouts and unresolved decisions should never enter the policy cache.

This is a design boundary. The proposed engine protocol requires integration
tests across WebCore, WebProcess and NetworkProcess before it can become an
upstream patch. The QA app continues to use public WebKit APIs.

- [WebKit WebLoaderStrategy](https://github.com/WebKit/WebKit/blob/126477a9abf03ca69853cd3eaad79c2601dea1ad/Source/WebKit/WebProcess/Network/WebLoaderStrategy.cpp)
- [WebKit webRequest dispatch](https://github.com/WebKit/WebKit/blob/126477a9abf03ca69853cd3eaad79c2601dea1ad/Source/WebKit/WebProcess/Extensions/API/Cocoa/WebExtensionAPIWebRequestCocoa.mm)

## Recorded validation

The signed debug candidate passed the normal-tab fixture on macOS 27.3. The
control request reached the HTTP server. Saving the exact image rule from the
original dashboard reduced origin hits to zero in the same WebView. Saving
the exception restored one hit. The original cosmetic and scriptlet paths
both changed the fixture document. The original popup and dashboard also
opened through the dedicated menu on a normal launch without QA flags.

The candidate's navigation and P012 suite runs passed 16/16 and 79/79.
A public YouTube video played in an isolated test store, advancing from
0.214 to 2.274 seconds. This measures playback only. The run did not establish
advertisement blocking or complete a live filter-list download. Picker and
MV2 dynamic network enforcement remain outside the candidate. The engine
design above does not modify the installed WebKit.

## Static projection

The extension sends the original uBO 1.76.0 compiler's network output for
enabled **My filters** through a bounded translator. It accepts literal
HTTP(S) URLs and prefixes, destination domains, and image, script, stylesheet,
font and media types. A positive hostname scope on a block maps to the
initiating frame URL, including explicit ports. Scoped allows are deferred
until inherited and opaque frame origins have equivalent semantics.

The translator orders the compiled actions by priority and places an allow
after an equal-priority block. Rules and their exceptions stay in one list,
with a 500-rule limit. An unsupported rule or exception rejects the complete
batch. Native compilation completes before the current list is replaced.
WebKit rejects malformed lists, and a superseded result is discarded.
The original extension storage remains the source for rules on restart.

Party selectors, excluded domains, untyped rules, arbitrary regular
expressions, redirects and header mutations are outside this adapter.
WebExtension DNR can redirect to a packaged replacement in the separate
fixture. Vertical's native list does not expose that action as an enforced
uBO rule. The original publisher lists still feed the extension's original
engine. The native adapter projects only My filters. The fixture compiles two
unchanged examples from the pinned publisher list alongside local equivalents.

Shield continues to apply its own policy. Shield's site switch gates the
native projection, and uBO trusted hosts remove the projection without
reconfiguring Shield. The two engines can overlap on explicitly authored
rules. Private windows retain their separate data store and do not receive
the uBO projection.

This implementation uses upstream uBO and system WebKit.
[ublock-webkit-filters](https://github.com/bnema/ublock-webkit-filters) is a
GPL-3.0 Go parser and converter with explicit skip reasons.
[Nook](https://github.com/nook-browser/Nook) is GPL-3.0 and its blocker uses a
Brave adblock-rust FFI and WebKit JSON. [Chord](https://github.com/Drzaln/chord-browser)
compiles ABP-style lists and keeps exceptions in the same native list. Its
reviewed repository metadata and tree did not expose a license.

The upstream picker embeds an extension page and uses its own blocking
listener to protect access to the web-accessible resource. The current host
keeps that resource private because system WebKit cannot enforce that
listener. A picker port needs an authenticated replacement for that boundary.


The signed Release QA fixture verified pre-network suppression, a same-WebView
exception update, resource type, destination-domain and frame/port rules, and
upstream cosmetic and scriptlet behavior. Normal-tab QA also verified that a
stylesheet rule saved in the original dashboard suppressed the next request,
survived relaunch and stayed out of a private window. The restored tab made a
request before the extension policy was ready during cold startup. A reload
after startup used the restored rule. Coverage starts when the extension
publishes its policy.

The navigation and P012 suites passed 16/16 and 79/79 in this phase. The
separate Bitwarden v5 synthetic suite passed 12/12, including popup reopen and
inline autofill. A real click on a loopback link with `target="_blank"`
reached the server in a new tab. Remote list refresh and live site ad
blocking remain unverified.
