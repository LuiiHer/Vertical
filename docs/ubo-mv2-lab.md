# Experimental MV2 compatibility lab

The native QA build can verify a narrow declarative subset using the original
gorhill/uBlock 1.76.0 Chromium MV2 release. The fixture runs in a separate
AppKit window, against an HTTP loopback server, with nonpersistent WebKit stores.
It is isolated from normal browser tabs and from the extension registry.
The release package is loaded briefly without granting host access to inspect
manifest support. The independent cancellation probe grants only loopback
access. The generated declarative context and scriptlets run only in the fixture.

The normal-tab follow-up and corrected DNR result are recorded in the
[candidate documentation](ubo-mv2-candidate.md).

## Reproduce

Run from the native project root on macOS 15.4 or later, with Xcode, an Apple
Development signing identity and Python 3.10 or later.

```sh
work="$(mktemp -d)"
Scripts/ubo-qa/fetch-upstream.sh "$work/upstream"
Scripts/build-app.sh --ubo-qa "$work/build" --stable-dev-sign --configuration debug
app="$work/build/Vertical uBO Lab.app"
python3 Scripts/ubo-qa/check.py "$app" "$work/upstream/uBlock0.chromium"
"$app/Contents/MacOS/Vertical" --qa-interactive --qa-nav-suite
"$app/Contents/MacOS/Vertical" --qa-interactive --qa-p012
```

The checker creates a fresh temporary directory, records the application and
server logs, and returns failure if the verified subset fails. The standalone
DNR comparison is diagnostic. The build requires a new output directory and
creates a unique bundle identity. The standard QA suites exercise the isolated
browser, including the existing Shield behavior, with separate synthetic session
roots. The lab does not participate in normal Shield or Bitwarden decisions.

## Scope

| Behavior | Lab coverage |
| --- | --- |
| Original MV2 package | Parsed and loaded as a WebKit extension context. This establishes manifest acceptance only. |
| MV2 blocking listener | The cancellation probe sent one image request to the server despite requesting a blocking listener. The OS granted observational `webRequest`. |
| Static declarative rules | Original parser and compiler produce the fixture's decisions. The direct WKContentRuleList projection accepts exact localhost image filters and exceptions. The independent server measures whether requests reached origin. |
| WebExtension DNR | Both fixture revisions loaded without context errors on macOS 27.3. The server still saw the blocked image, both frame images and the redirect target. This historical run used a URL filter without the fixture port. The corrected fixture verifies block, exception and redirect enforcement. The frame-initiator match remains unresolved in the installed engine. |
| Types and exceptions | The blocked URL produced zero image hits and one script hit. An explicit exception produced one image hit. |
| Replacement policy | Recompiling with a new exception produced one image hit on a fresh view. Coverage excludes same-tab cache invalidation and live asset updates. |
| Cosmetics and scriptlets | A simple selector from the upstream parser went through WKContentRuleList. The upstream generator and scriptlet ran at document start. Procedural selectors and per-site controls remain outside the fixture. |
| Other MV2 features | Dynamic per-tab decisions, network logger, picker, popup/dashboard behavior, storage and messaging parity, response filtering and default-on browsing remain outside the implementation. |
| Other validation | No HTTPS fixture, Firefox comparison, YouTube playback or comparable idle RAM/CPU baseline. |

## Recorded run

The signed debug lab passed on macOS 27.3 build 26C5035r and made its window
visible as PID 89014. The isolated navigation suite reported 16 passed and
zero failed. P012 reported 79 passed and zero failed. The habitual process
remained PID 80820.

## Engine boundary

The SDK declares that WKURLSchemeHandler cannot register a scheme handled
internally by WebKit. WKNavigationDelegate decides navigation policy, while
WKContentRuleList and declarativeNetRequest apply precompiled decisions.
WebKit's open implementation of webRequest removes the `blocking` option
from listener metadata and dispatches `onBeforeRequest` from
`resourceLoadDidSendRequest`, discarding the listener result. An application
cannot obtain a blocking MV2 transaction through that event.

For an engine-level proposal, start at WebCore's `ResourceLoader::start` and
WebKit's `WebLoaderStrategy::scheduleLoad` before handing the load to the network
process. This is a candidate integration point. A design still needs coverage
for cache hits, redirects, workers, WebSockets and document navigations, with
frame/tab/initiator context and a policy revision in any decision cache.
Response-header policy requires its own response-stage hook. Implementing either
hook requires an engine change or a documented platform API.

- [WebKit WebRequest listener implementation](https://github.com/WebKit/WebKit/blob/126477a9abf03ca69853cd3eaad79c2601dea1ad/Source/WebKit/WebProcess/Extensions/API/Cocoa/WebExtensionAPIWebRequestEventCocoa.mm)
- [WebKit request dispatch implementation](https://github.com/WebKit/WebKit/blob/126477a9abf03ca69853cd3eaad79c2601dea1ad/Source/WebKit/WebProcess/Extensions/API/Cocoa/WebExtensionAPIWebRequestCocoa.mm)
- [WebKit WebLoaderStrategy](https://github.com/WebKit/WebKit/blob/126477a9abf03ca69853cd3eaad79c2601dea1ad/Source/WebKit/WebProcess/Network/WebLoaderStrategy.cpp)
- [Apple WKURLSchemeHandler](https://developer.apple.com/documentation/webkit/wkurlschemehandler)
- [Orion describes its Resource Interceptor and Policy Cache](https://help.kagi.com/orion/faq/faq.html)

## Provenance and licensing

- Original [release 1.76.0](https://github.com/gorhill/uBlock/releases/tag/1.76.0), [source commit aa9236cb351e369cbb68113dbe8175b87f3cd134](https://github.com/gorhill/uBlock/tree/aa9236cb351e369cbb68113dbe8175b87f3cd134).
- Chromium MV2 ZIP SHA-256 `e76a1912426caa7b8679ad11dd140d1529c23db22ddbe892b6f901e9b7763456`.
- GitHub source archive SHA-256 `52b5c1af94d032214d0108dfd42a1ec3b7a9731627f3b88f59063847018198b7`.
- The unpacked upstream archive retains its GPLv3 notice, source headers,
  third-party notices and list headers. The lab uses its compiler, assets and
  script generator in place. The signed Vertical bundle does not embed the
  upstream archive or generated rules. The source snapshot and release ZIP are
  retained locally. No distribution or relicensing of Vertical is authorized.
