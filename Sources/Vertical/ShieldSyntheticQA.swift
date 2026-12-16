#if VERTICAL_ISOLATED_BUILD
import AppKit
import Foundation
import WebKit

/// Isolated dynamic QA runner for Vertical Shield (YouTube preroll + sponsored card + exceptions).
/// Runs against a local synthetic 127.0.0.1 YouTube fixture (zero real accounts/cookies) and
/// optionally a public non-logged-in YouTube watch URL.
@available(macOS 15.4, *)
@MainActor
final class ShieldSyntheticQA: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var passed = 0
    private var failed = 0

    nonisolated override init() {
        super.init()
    }

    private func check(_ cond: Bool, _ label: String) {
        if cond {
            passed += 1
            fputs("[QA_SHIELD PASS] \(label)\n", stderr)
        } else {
            failed += 1
            fputs("[QA_SHIELD FAIL] \(label)\n", stderr)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await runAll()
            fputs("[QA_SHIELD_SUMMARY] passed=\(passed) failed=\(failed)\n", stderr)
            NSApp.terminate(nil)
        }
    }

    private func evalJSON(_ web: WKWebView, _ jsBody: String) async -> [String: Any] {
        let wrapped = """
        const __res = await (async () => {
        \(jsBody)
        })();
        return JSON.stringify(__res ?? {});
        """
        return await withCheckedContinuation { cont in
            var resumed = false
            let finish: ([String: Any]) -> Void = { dict in
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: dict)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
                finish(["__evalTimeout": true])
            }
            web.callAsyncJavaScript(wrapped, arguments: [:], in: nil, in: .page) { res in
                switch res {
                case .success(let val):
                    if let str = val as? String,
                       let data = str.data(using: .utf8),
                       let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        finish(dict)
                    } else {
                        finish(["__raw": String(describing: val)])
                    }
                case .failure(let err):
                    finish(["__evalError": err.localizedDescription])
                }
            }
        }
    }

    private func runAll() async {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--qa-shield-youtube"), args.count > idx + 1 else {
            check(false, "Usage: --qa-shield-youtube <fixtureBaseURL>")
            return
        }
        let fixtureBase = args[idx + 1]
        let qaID = UUID()
        let qaRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vertical-webkit-qa-shield-\(qaID.uuidString)", isDirectory: true)
        guard let profile = try? BrowserProfile.isolatedTemporary(root: qaRoot, identifier: qaID),
              let isolatedRoot = profile.root else {
            check(false, "QA root failed isolation guard")
            return
        }
        try? FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)

        // 1. Compile ContentRules.json via OfflineContentRules
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            OfflineContentRules.shared.prepare(fixture: nil, profile: profile) {
                cont.resume()
            }
        }
        guard let ruleList = OfflineContentRules.shared.list else {
            check(false, "ContentRules.json compiled cleanly into WKContentRuleList")
            return
        }
        check(true, "ContentRules.json compiled cleanly into WKContentRuleList")

        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 960, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vertical Shield YouTube QA"
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView
        window.makeKeyAndOrderFront(nil)

        // 2. Synthetic YouTube fixture WITH Shield ENABLED
        let cfgOn = WKWebViewConfiguration()
        cfgOn.websiteDataStore = .nonPersistent()
        cfgOn.userContentController.add(ruleList)
        let webOn = WKWebView(frame: rootView.bounds, configuration: cfgOn)
        rootView.addSubview(webOn)

        if let ytFixtureURL = URL(string: "\(fixtureBase)/yt-fixture") {
            VerticalShieldEngine.syncUserScripts(for: ytFixtureURL, enabled: true, in: webOn, allowLoopbackFixture: true)
            webOn.load(URLRequest(url: ytFixtureURL))
            for _ in 0..<25 where webOn.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(700))

            let resOn = await evalJSON(webOn, """
              const playerResp = await fetch('/youtubei/v1/player', { method: 'POST', body: '{}' }).then(r => r.json());
              const nextResp = await fetch('/youtubei/v1/next', { method: 'POST', body: '{}' }).then(r => r.json());
              return {
                shieldActive: window.__verticalShieldActive === true,
                initAdPlacementsLen: (window.ytInitialPlayerResponse?.adPlacements || []).length,
                initPlayerAdsLen: (window.ytInitialPlayerResponse?.playerAds || []).length,
                initVideoTitle: window.ytInitialPlayerResponse?.videoDetails?.title || '',
                fetchAdPlacementsLen: (playerResp.adPlacements || []).length,
                fetchPlayerAdsLen: (playerResp.playerAds || []).length,
                fetchStreamingOk: !!(playerResp.streamingData && playerResp.streamingData.formats && playerResp.streamingData.formats.length === 1),
                nextContentsCount: (nextResp.contents || []).length,
                nextHasRealVideo: (nextResp.contents || []).some(c => !!c.compactVideoRenderer),
                nextHasSponsoredAd: (nextResp.contents || []).some(c => !!c.adSlotRenderer || !!c.promotedSparklesWebRenderer),
                thirdPartyBlocked: window.__doubleclickBlocked === true
              };
            """)
            fputs("[QA_SHIELD DIAG] shield_on=\(resOn)\n", stderr)
            check((resOn["initAdPlacementsLen"] as? Int) == 0 && (resOn["initPlayerAdsLen"] as? Int) == 0,
                  "ytInitialPlayerResponse adPlacements & playerAds pruned when Shield is ON")
            check((resOn["initVideoTitle"] as? String) == "Synthetic Yummy Video",
                  "ytInitialPlayerResponse real videoDetails preserved intact")
            check((resOn["fetchAdPlacementsLen"] as? Int) == 0 && (resOn["fetchPlayerAdsLen"] as? Int) == 0 && (resOn["fetchStreamingOk"] as? Bool) == true,
                  "fetch(/youtubei/v1/player) prunes preroll ads while preserving streamingData")
            check((resOn["nextHasRealVideo"] as? Bool) == true && (resOn["nextHasSponsoredAd"] as? Bool) == false,
                  "fetch(/youtubei/v1/next) strips sponsored cards while preserving real recommendations")
            check((resOn["thirdPartyBlocked"] as? Bool) == true,
                  "Third-party ad domain (doubleclick.net) blocked by WKContentRuleList")
        }

        // 3. Synthetic YouTube fixture WITH Shield DISABLED (respects user toggle / site exception)
        let cfgOff = WKWebViewConfiguration()
        cfgOff.websiteDataStore = .nonPersistent()
        let webOff = WKWebView(frame: rootView.bounds, configuration: cfgOff)
        rootView.addSubview(webOff)
        if let ytFixtureURL = URL(string: "\(fixtureBase)/yt-fixture") {
            VerticalShieldEngine.syncUserScripts(for: ytFixtureURL, enabled: false, in: webOff, allowLoopbackFixture: true)
            webOff.load(URLRequest(url: ytFixtureURL))
            for _ in 0..<25 where webOff.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(500))

            let resOff = await evalJSON(webOff, """
              const playerResp = await fetch('/youtubei/v1/player', { method: 'POST', body: '{}' }).then(r => r.json());
              return {
                shieldInstalled: !!window.__verticalYTShieldInstalled,
                initAdPlacementsLen: (window.ytInitialPlayerResponse?.adPlacements || []).length,
                fetchAdPlacementsLen: (playerResp.adPlacements || []).length
              };
            """)
            fputs("[QA_SHIELD DIAG] shield_off=\(resOff)\n", stderr)
            check((resOff["shieldInstalled"] as? Bool) == false && (resOff["initAdPlacementsLen"] as? Int) == 1 && (resOff["fetchAdPlacementsLen"] as? Int) == 1,
                  "Shield disabled/exception leaves YouTube responses completely untouched")
        }

        // 4. Public non-logged-in YouTube watch smoke check (cosmetic CSS + scriptlet + video intact)
        if let publicYT = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ") {
            let cfgPub = WKWebViewConfiguration()
            cfgPub.websiteDataStore = .nonPersistent()
            cfgPub.userContentController.add(ruleList)
            let webPub = WKWebView(frame: rootView.bounds, configuration: cfgPub)
            rootView.addSubview(webPub)
            VerticalShieldEngine.syncUserScripts(for: publicYT, enabled: true, in: webPub)
            webPub.load(URLRequest(url: publicYT))
            for _ in 0..<45 where webPub.isLoading { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(3))

            let pubRes = await evalJSON(webPub, """
              const adEl = document.createElement('ytd-ad-slot-renderer');
              document.body.appendChild(adEl);
              const adDisplay = getComputedStyle(adEl).display;
              adEl.remove();
              const player = document.querySelector('.html5-video-player');
              return {
                host: location.hostname,
                shieldInstalled: !!window.__verticalYTShieldInstalled,
                adSlotHiddenByCSS: adDisplay === 'none',
                hasVideoElement: !!document.querySelector('video'),
                adShowingActive: !!(player && player.classList.contains('ad-showing')),
                initAdPlacementsLen: (window.ytInitialPlayerResponse?.adPlacements || []).length
              };
            """)
            fputs("[QA_SHIELD DIAG] public_youtube=\(pubRes)\n", stderr)
            check((pubRes["shieldInstalled"] as? Bool) == true && (pubRes["adSlotHiddenByCSS"] as? Bool) == true,
                  "Public YouTube (non-logged-in): Shield scriptlet active & ytd-ad-slot-renderer hidden by WKContentRuleList CSS")
            check((pubRes["hasVideoElement"] as? Bool) == true && (pubRes["adShowingActive"] as? Bool) == false,
                  "Public YouTube (non-logged-in): video element present with no ad-showing preroll active")
        }
    }
}
#endif
