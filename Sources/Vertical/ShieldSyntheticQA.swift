#if VERTICAL_ISOLATED_BUILD
import AppKit
import Foundation
import WebKit

/// Isolated dynamic QA runner for Vertical Shield & YouTube player compatibility.
/// Keeps synthetic loopback tests (`--qa-shield-youtube <fixtureBaseURL>`) strictly separate
/// from real non-logged-in YouTube tests (`--qa-youtube-real [watchURL]`).
@available(macOS 15.4, *)
@MainActor
final class ShieldSyntheticQA: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var passed = 0
    private var failed = 0
    private var summaryTag = "QA_SHIELD_SUMMARY"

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
            if CommandLine.arguments.contains("--qa-youtube-real") {
                summaryTag = "QA_YT_REAL_SUMMARY"
                await runRealYouTube()
            } else if CommandLine.arguments.contains("--qa-shield-rust") {
                summaryTag = "QA_SHIELD_RUST_SUMMARY"
                await runRustShieldQA()
            } else {
                summaryTag = "QA_SHIELD_SYNTHETIC_SUMMARY"
                await runAll()
            }
            fputs("[\(summaryTag)] passed=\(passed) failed=\(failed)\n", stderr)
            NSApp.terminate(nil)
        }
    }

    private func windowPoint(in web: WKWebView, cssX: Double, cssY: Double) -> NSPoint {
        let localY = web.isFlipped ? CGFloat(cssY) : (web.bounds.height - CGFloat(cssY))
        return web.convert(NSPoint(x: CGFloat(cssX), y: localY), to: nil)
    }

    private func dispatchMouse(_ event: NSEvent, in window: NSWindow, targetHit: NSView?) {
        if CommandLine.arguments.contains("--qa-offscreen") || !window.isKeyWindow {
            guard let hit = targetHit ?? window.contentView?.hitTest(event.locationInWindow) else { return }
            switch event.type {
            case .mouseMoved:
                hit.mouseMoved(with: event)
            case .leftMouseDown:
                hit.mouseDown(with: event)
            case .leftMouseDragged:
                hit.mouseDragged(with: event)
            case .leftMouseUp:
                hit.mouseUp(with: event)
            default:
                break
            }
            return
        }
        window.sendEvent(event)
    }

    private func sendMouseMove(in window: NSWindow, to ptInWindow: NSPoint, targetHit: NSView? = nil) {
        if let move = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: ptInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 8999,
            clickCount: 0,
            pressure: 0.0
        ) {
            dispatchMouse(move, in: window, targetHit: targetHit)
        }
    }

    private func sendMouseDrag(in window: NSWindow, from startInWindow: NSPoint, to endInWindow: NSPoint, steps: Int = 10) async {
        let hit = window.contentView?.hitTest(startInWindow)
        sendMouseMove(in: window, to: startInWindow, targetHit: hit)
        try? await Task.sleep(for: .milliseconds(40))
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: startInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 9001,
            clickCount: 1,
            pressure: 1.0
        ) {
            dispatchMouse(down, in: window, targetHit: hit)
        }
        try? await Task.sleep(for: .milliseconds(25))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let pt = NSPoint(
                x: startInWindow.x + (endInWindow.x - startInWindow.x) * t,
                y: startInWindow.y + (endInWindow.y - startInWindow.y) * t
            )
            if let drag = NSEvent.mouseEvent(
                with: .leftMouseDragged,
                location: pt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 9001 + step,
                clickCount: 1,
                pressure: 1.0
            ) {
                dispatchMouse(drag, in: window, targetHit: hit)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        if let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: endInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 9100,
            clickCount: 1,
            pressure: 0.0
        ) {
            dispatchMouse(up, in: window, targetHit: hit)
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

        let offscreen = CommandLine.arguments.contains("--qa-offscreen")
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: NSSize(width: 960, height: 680)),
            styleMask: offscreen ? [.borderless] : [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vertical Shield YouTube QA"
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView
        if offscreen {
            window.alphaValue = 0.01
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
        }

        // 2. Synthetic YouTube fixture WITH Shield + YouTubePlayerFix ENABLED
        let cfgOn = WKWebViewConfiguration()
        cfgOn.websiteDataStore = .nonPersistent()
        cfgOn.userContentController.add(ruleList)
        YouTubePlayerFix.install(in: cfgOn.userContentController, allowLoopbackFixture: true)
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
        webOff.removeFromSuperview()

        // 4. Synthetic YouTube player slider drag + ad-mute restore check
        let dragCheck = await evalJSON(webOn, """
          const container = document.createElement('div');
          container.className = 'html5-video-player';
          container.style.cssText = 'position:fixed;left:40px;top:40px;width:400px;height:200px;z-index:99999;background:#111;';
          const video = document.createElement('video');
          video.muted = false;
          video.volume = 0.85;
          const slider = document.createElement('div');
          slider.className = 'ytp-volume-slider';
          slider.setAttribute('draggable', 'true');
          slider.setAttribute('role', 'slider');
          slider.style.cssText = 'position:relative;width:120px;height:24px;background:#444;';
          container.appendChild(video);
          container.appendChild(slider);
          document.body.appendChild(container);

          window.__qaSynthDragStats = { mousemoves: 0, dragstarts: 0, uncancelledDragstarts: 0, volumes: [], downTarget: null, downXY: null, dragging: false };
          const stats = window.__qaSynthDragStats;
          document.addEventListener('mousedown', e => {
            stats.downTarget = e.target ? (e.target.className || e.target.tagName) : 'none';
            stats.downXY = [Math.round(e.clientX), Math.round(e.clientY)];
          }, true);
          document.addEventListener('dragstart', e => {
            stats.dragstarts++;
            if (!e.defaultPrevented) stats.uncancelledDragstarts++;
          });
          document.addEventListener('mousemove', e => {
            if (!stats.dragging) return;
            stats.mousemoves++;
            const r = slider.getBoundingClientRect();
            const v = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
            video.volume = Number(v.toFixed(2));
            stats.volumes.push(video.volume);
          });
          slider.addEventListener('mousedown', () => { stats.dragging = true; });
          document.addEventListener('mouseup', () => { stats.dragging = false; });

          const cs = getComputedStyle(slider);
          const rect = slider.getBoundingClientRect();
          const dispDrag = slider.dispatchEvent(new DragEvent('dragstart', { cancelable: true, bubbles: true }));
          stats.dragstarts = 0;
          stats.uncancelledDragstarts = 0;
          document.dispatchEvent(new Event('yt-navigate-finish'));
          return {
            fixInstalled: !!window.__verticalYTPlayerFixInstalled,
            webkitUserDrag: cs.webkitUserDrag || cs.getPropertyValue('-webkit-user-drag'),
            userSelect: cs.userSelect || cs.getPropertyValue('-webkit-user-select'),
            syntheticDragstartCancelled: dispDrag === false,
            rect: { left: rect.left, top: rect.top, width: rect.width, height: rect.height },
            hidden: document.hidden
          };
        """)
        window.acceptsMouseMovedEvents = true
        window.makeFirstResponder(webOn)
        if let rect = dragCheck["rect"] as? [String: Any],
           let left = rect["left"] as? Double,
           let top = rect["top"] as? Double,
           let width = rect["width"] as? Double,
           let height = rect["height"] as? Double {
            let cy = top + height / 2.0
            let startPt = windowPoint(in: webOn, cssX: left + width * 0.85, cssY: cy)
            let endPt = windowPoint(in: webOn, cssX: left + width * 0.25, cssY: cy)
            let hitView = window.contentView?.hitTest(startPt)
            fputs("[QA_SHIELD DIAG] isFlipped=\(webOn.isFlipped) startPt=\(startPt) hit=\(String(describing: hitView.map { type(of: $0) }))\n", stderr)
            await sendMouseDrag(in: window, from: startPt, to: endPt, steps: 8)
            try? await Task.sleep(for: .milliseconds(120))
        }
        let dragAfter = await evalJSON(webOn, """
          const player = document.querySelector('.html5-video-player');
          const video = player.querySelector('video');
          // Allow bodyScanTimer (150ms) to attach playerObs, then test ad-showing -> ad-ended mute restore.
          await new Promise(r => setTimeout(r, 250));
          video.muted = false;
          player.classList.add('ad-showing');
          await new Promise(r => setTimeout(r, 450));
          const mutedDuringAd = video.muted;
          player.classList.remove('ad-showing');
          await new Promise(r => setTimeout(r, 250));
          const mutedAfterAd = video.muted;
          return {
            ...window.__qaSynthDragStats,
            finalVolume: Number(video.volume.toFixed(2)),
            mutedDuringAd,
            mutedAfterAd
          };
        """)
        fputs("[QA_SHIELD DIAG] synth_drag=\(dragCheck) after=\(dragAfter)\n", stderr)
        check((dragCheck["fixInstalled"] as? Bool) == true
              && (dragCheck["webkitUserDrag"] as? String) == "none"
              && (dragCheck["syntheticDragstartCancelled"] as? Bool) == true,
              "Synthetic slider: YouTubePlayerFix sets -webkit-user-drag:none and cancels dragstart")
        check((dragAfter["uncancelledDragstarts"] as? Int) == 0
              && (dragAfter["mousemoves"] as? Int ?? 0) >= 4
              && (dragAfter["finalVolume"] as? Double ?? 1.0) <= 0.40,
              "Synthetic slider: real AppKit NSEvent drag delivers continuous mousemove and moves volume")
        check((dragAfter["mutedDuringAd"] as? Bool) == true
              && (dragAfter["mutedAfterAd"] as? Bool) == false,
              "Synthetic shield: video muted during ad-showing and restored to unmuted after ad ends")
    }

    private func runRealYouTube() async {
        let args = CommandLine.arguments
        let targetURLString: String = {
            if let idx = args.firstIndex(of: "--qa-youtube-real"), args.count > idx + 1,
               !args[idx + 1].hasPrefix("-") {
                return args[idx + 1]
            }
            return "https://www.youtube.com/watch?v=aqz-KE-bpKQ"
        }()
        guard let url = URL(string: targetURLString) else {
            check(false, "Invalid real YouTube URL")
            return
        }

        let qaID = UUID()
        let qaRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vertical-webkit-qa-yt-real-\(qaID.uuidString)", isDirectory: true)
        guard let profile = try? BrowserProfile.isolatedTemporary(root: qaRoot, identifier: qaID),
              let isolatedRoot = profile.root else {
            check(false, "Real YouTube QA root failed isolation guard")
            return
        }
        try? FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedRoot) }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            OfflineContentRules.shared.prepare(fixture: nil, profile: profile) {
                cont.resume()
            }
        }
        guard let ruleList = OfflineContentRules.shared.list else {
            check(false, "ContentRules.json compiled cleanly for real YouTube QA")
            return
        }

        let offscreen = CommandLine.arguments.contains("--qa-offscreen")
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: NSSize(width: 1120, height: 740)),
            styleMask: offscreen ? [.borderless] : [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vertical Real YouTube QA"
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView
        if offscreen {
            window.alphaValue = 0.01
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
        }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        cfg.userContentController.add(ruleList)
        YouTubePlayerFix.install(in: cfg.userContentController)
        // Verify deduplicated installation for shared/supplied WKUserContentController configs (popups, window.open).
        let sharedUCC = WKUserContentController()
        YouTubePlayerFix.install(in: sharedUCC)
        YouTubePlayerFix.install(in: sharedUCC)
        check(sharedUCC.userScripts.count == 1,
              "YouTubePlayerFix.install deduplicates per WKUserContentController for supplied/popup configs")

        let web = VerticalWebView(frame: rootView.bounds, configuration: cfg)
        check(web.mouseDownCanMoveWindow == false,
              "VerticalWebView reports mouseDownCanMoveWindow == false")
        rootView.addSubview(web)
        VerticalShieldEngine.syncUserScripts(for: url, enabled: true, in: web)
        web.load(URLRequest(url: url))

        // Keep video playing continuously (do NOT pause) so volume drag is exercised under active playback & autohide.
        window.acceptsMouseMovedEvents = true
        window.makeFirstResponder(web)
        for _ in 0..<50 where web.isLoading { try? await Task.sleep(for: .milliseconds(200)) }
        _ = await evalJSON(web, """
          const player = document.querySelector('#movie_player');
          const video = document.querySelector('video');
          if (player && typeof player.playVideo === 'function') player.playVideo();
          if (video) { try { await video.play(); } catch (_) {} }
          return { paused: video ? video.paused : null };
        """)
        for _ in 0..<18 {
            let st = await evalJSON(web, """
              const p = document.querySelector('#movie_player');
              return { autohide: !!(p && p.classList.contains('ytp-autohide')) };
            """)
            if (st["autohide"] as? Bool) == true { break }
            try? await Task.sleep(for: .milliseconds(250))
        }

        var readyRect: [String: Any] = [:]
        for _ in 0..<40 {
            let muteRect = await evalJSON(web, """
              const area = document.querySelector('.ytp-volume-area');
              if (area) area.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
              const muteBtn = document.querySelector('.ytp-mute-button');
              if (muteBtn) muteBtn.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
              const r = muteBtn ? muteBtn.getBoundingClientRect() : null;
              return { ok: !!(r && r.width > 10), x: r ? r.left + r.width / 2 : 0, y: r ? r.top + r.height / 2 : 0 };
            """)
            if (muteRect["ok"] as? Bool) == true,
               let mx = muteRect["x"] as? Double,
               let my = muteRect["y"] as? Double {
                sendMouseMove(in: window, to: windowPoint(in: web, cssX: mx, cssY: my))
                try? await Task.sleep(for: .milliseconds(250))
            }
            readyRect = await evalJSON(web, """
              const video = document.querySelector('video');
              const slider = document.querySelector('.ytp-volume-slider');
              const area = document.querySelector('.ytp-volume-area');
              if (area) area.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
              const muteBtn = document.querySelector('.ytp-mute-button');
              if (muteBtn) muteBtn.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
              const r = slider ? slider.getBoundingClientRect() : null;
              return {
                ready: !!(video && slider && r && r.width > 20 && video.readyState >= 1 && !video.paused),
                paused: video ? video.paused : null,
                currentTime: video ? Number(video.currentTime.toFixed(2)) : null,
                rect: r ? { left: r.left, top: r.top, width: r.width, height: r.height } : null,
                volume: video ? video.volume : null,
                muted: video ? video.muted : null,
                webkitUserDrag: slider ? (getComputedStyle(slider).webkitUserDrag || getComputedStyle(slider).getPropertyValue('-webkit-user-drag')) : null,
                fixInstalled: !!window.__verticalYTPlayerFixInstalled,
                shieldInstalled: !!window.__verticalYTShieldInstalled
              };
            """)
            if (readyRect["ready"] as? Bool) == true { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        fputs("[QA_YT_REAL DIAG] init=\(readyRect)\n", stderr)
        check((readyRect["fixInstalled"] as? Bool) == true
              && (readyRect["shieldInstalled"] as? Bool) == true
              && (readyRect["webkitUserDrag"] as? String) == "none"
              && (readyRect["paused"] as? Bool) == false,
              "Real YouTube: YouTubePlayerFix + Shield active while playing and .ytp-volume-slider has -webkit-user-drag:none")

        // Ensure unmuted and install passive telemetry before dragging volume slider while playing
        _ = await evalJSON(web, """
          const player = document.querySelector('#movie_player');
          const video = document.querySelector('video');
          if (player && typeof player.unMute === 'function') player.unMute();
          if (player && typeof player.setVolume === 'function') player.setVolume(25);
          window.__qaYTDrag = { moves: 0, volEvents: 0, uncancelledDragstart: 0, handleX: [], panelWidths: [], dragClassDuringMove: false };
          const s = window.__qaYTDrag;
          const panel = document.querySelector('.ytp-volume-panel');
          document.addEventListener('dragstart', e => {
            if (!e.defaultPrevented) s.uncancelledDragstart++;
          }, false);
          document.addEventListener('mousemove', () => {
            s.moves++;
            if (document.documentElement.classList.contains('vertical-yt-volume-dragging')) {
              s.dragClassDuringMove = true;
            }
            if (panel) s.panelWidths.push(Math.round(panel.getBoundingClientRect().width));
          }, true);
          if (video) {
            video.addEventListener('volumechange', () => {
              s.volEvents++;
              const h = document.querySelector('.ytp-volume-slider-handle');
              if (h) s.handleX.push(h.style.left);
            });
          }
          return { ok: true, preTime: video ? Number(video.currentTime.toFixed(2)) : 0 };
        """)
        let prePlayTime = readyRect["currentTime"] as? Double ?? 0.0

        if let rect = readyRect["rect"] as? [String: Any],
           let left = rect["left"] as? Double,
           let top = rect["top"] as? Double,
           let width = rect["width"] as? Double,
           let height = rect["height"] as? Double {
            let cy = top + height / 2.0
            // 1) Drag starting directly on .ytp-volume-slider track (top + 6, away from handle) 25% -> 85%
            let trackStart = windowPoint(in: web, cssX: left + width * 0.25, cssY: top + 6.0)
            let trackEnd = windowPoint(in: web, cssX: left + width * 0.85, cssY: top + 6.0)
            await sendMouseDrag(in: window, from: trackStart, to: trackEnd, steps: 8)
            try? await Task.sleep(for: .milliseconds(200))
            let afterTrack = await evalJSON(web, """
              const video = document.querySelector('video');
              return {
                volume: video ? Number(video.volume.toFixed(3)) : null,
                paused: video ? video.paused : null,
                volEvents: window.__qaYTDrag.volEvents,
                uncancelledDragstart: window.__qaYTDrag.uncancelledDragstart,
                dragClassDuringMove: window.__qaYTDrag.dragClassDuringMove,
                dragClassAfterUp: document.documentElement.classList.contains('vertical-yt-volume-dragging')
              };
            """)
            fputs("[QA_YT_REAL DIAG] after_track_drag=\(afterTrack)\n", stderr)
            check((afterTrack["uncancelledDragstart"] as? Int) == 0
                  && (afterTrack["volEvents"] as? Int ?? 0) >= 3
                  && (afterTrack["volume"] as? Double ?? 0.0) >= 0.70
                  && (afterTrack["paused"] as? Bool) == false
                  && (afterTrack["dragClassDuringMove"] as? Bool) == true
                  && (afterTrack["dragClassAfterUp"] as? Bool) == false,
                  "Real YouTube: dragging directly on .ytp-volume-slider track while playing raises volume cleanly and clears drag-lock on mouseup")

            // 2) Reset to 85% and drag back to 28% while drifting outside .ytp-volume-area mid-drag without pausing playback
            _ = await evalJSON(web, """
              const player = document.querySelector('#movie_player');
              if (player && typeof player.setVolume === 'function') player.setVolume(85);
              window.__qaYTDrag.moves = 0;
              window.__qaYTDrag.volEvents = 0;
              window.__qaYTDrag.handleX = [];
              window.__qaYTDrag.panelWidths = [];
              window.__qaYTDrag.dragClassDuringMove = false;
              return { ok: true };
            """)
            let startPt = windowPoint(in: web, cssX: left + width * 0.80, cssY: cy)
            let midDriftPt = windowPoint(in: web, cssX: left + width * 0.54, cssY: cy - 34.0)
            let endPt = windowPoint(in: web, cssX: left + width * 0.28, cssY: cy)
            let hit = window.contentView?.hitTest(startPt)
            sendMouseMove(in: window, to: startPt, targetHit: hit)
            try? await Task.sleep(for: .milliseconds(40))
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown, location: startPt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 9201, clickCount: 1, pressure: 1.0
            ) {
                dispatchMouse(down, in: window, targetHit: hit)
            }
            try? await Task.sleep(for: .milliseconds(25))
            let totalSteps = 12
            for step in 1...totalSteps {
                let pt: NSPoint
                if step <= totalSteps / 2 {
                    let t = CGFloat(step) / CGFloat(totalSteps / 2)
                    pt = NSPoint(
                        x: startPt.x + (midDriftPt.x - startPt.x) * t,
                        y: startPt.y + (midDriftPt.y - startPt.y) * t
                    )
                } else {
                    let t = CGFloat(step - totalSteps / 2) / CGFloat(totalSteps - totalSteps / 2)
                    pt = NSPoint(
                        x: midDriftPt.x + (endPt.x - midDriftPt.x) * t,
                        y: midDriftPt.y + (endPt.y - midDriftPt.y) * t
                    )
                }
                if let drag = NSEvent.mouseEvent(
                    with: .leftMouseDragged, location: pt, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 9201 + step, clickCount: 1, pressure: 1.0
                ) {
                    dispatchMouse(drag, in: window, targetHit: hit)
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if let up = NSEvent.mouseEvent(
                with: .leftMouseUp, location: endPt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 9300, clickCount: 1, pressure: 0.0
            ) {
                dispatchMouse(up, in: window, targetHit: hit)
            }
            try? await Task.sleep(for: .milliseconds(350))
        }

        let afterDrag = await evalJSON(web, """
          const video = document.querySelector('video');
          let rawLS = null;
          try { rawLS = localStorage.getItem('yt-player-volume'); } catch (_) {}
          return {
            ...window.__qaYTDrag,
            paused: video ? video.paused : null,
            currentTime: video ? Number(video.currentTime.toFixed(2)) : null,
            volume: video ? Number(video.volume.toFixed(3)) : null,
            muted: video ? video.muted : null,
            storedVolume: rawLS
          };
        """)
        fputs("[QA_YT_REAL DIAG] after_drag=\(afterDrag)\n", stderr)
        let draggedVol = afterDrag["volume"] as? Double ?? 1.0
        let panelWidths = afterDrag["panelWidths"] as? [Int] ?? []
        let currentPlayTime = afterDrag["currentTime"] as? Double ?? 0.0
        check((afterDrag["uncancelledDragstart"] as? Int) == 0
              && (afterDrag["volEvents"] as? Int ?? 0) >= 3
              && draggedVol < 0.55 && (afterDrag["muted"] as? Bool) == false
              && (afterDrag["paused"] as? Bool) == false
              && currentPlayTime > prePlayTime
              && !panelWidths.isEmpty && panelWidths.allSatisfy { $0 >= 48 },
              "Real YouTube: continuous volume drag while playing updates volume without dragstart hijack or panel collapse")
        let storedVolObj = (afterDrag["storedVolume"] as? String)
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let innerPayload = (storedVolObj?["data"] as? String)
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check((innerPayload?["muted"] as? Bool) == false && (innerPayload?["volume"] as? Int ?? 100) < 55,
              "Real YouTube: drag writes unmuted yt-player-volume entry to localStorage")

        // Reload and verify volume persistence across reload in isolated nonPersistent store
        web.reload()
        for _ in 0..<50 where web.isLoading { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .seconds(2))
        let afterReload = await evalJSON(web, """
          const video = document.querySelector('video');
          const player = document.querySelector('#movie_player');
          return {
            volume: video ? Number(video.volume.toFixed(3)) : null,
            playerVolume: player && typeof player.getVolume === 'function' ? player.getVolume() : null,
            muted: video ? video.muted : null,
            storedVolume: localStorage.getItem('yt-player-volume')
          };
        """)
        fputs("[QA_YT_REAL DIAG] after_reload=\(afterReload)\n", stderr)
        let reloadedVol = afterReload["volume"] as? Double ?? 1.0
        check(abs(reloadedVol - draggedVol) <= 0.10 && (afterReload["muted"] as? Bool) == false,
              "Real YouTube: dragged volume persists across reload without reverting to 100% or muted")

        // Verify seek lifecycle + presented video frame progression via requestVideoFrameCallback
        let seekResult = await evalJSON(web, """
          const player = document.querySelector('#movie_player');
          const video = document.querySelector('video');
          if (!video) return { ok: false, reason: 'no_video' };
          if (player && typeof player.playVideo === 'function') player.playVideo();
          try { await video.play(); } catch (_) {}
          await new Promise(r => setTimeout(r, 400));
          const preTime = video.currentTime;
          let seekingSeen = false;
          let seekedSeen = false;
          let rVFCBefore = null;
          let rVFCAfter = null;
          if (typeof video.requestVideoFrameCallback === 'function') {
            await new Promise(resolve => {
              let done = false;
              setTimeout(() => { if (!done) { done = true; resolve(); } }, 2000);
              video.requestVideoFrameCallback((_now, meta) => {
                if (!done) { done = true; rVFCBefore = meta.mediaTime; resolve(); }
              });
            });
          }
          const seekPromise = new Promise(resolve => {
            const onSeeking = () => { seekingSeen = true; };
            const onSeeked = () => { seekedSeen = true; cleanup(); resolve(true); };
            const timer = setTimeout(() => { cleanup(); resolve(false); }, 6000);
            function cleanup() {
              clearTimeout(timer);
              video.removeEventListener('seeking', onSeeking);
              video.removeEventListener('seeked', onSeeked);
            }
            video.addEventListener('seeking', onSeeking);
            video.addEventListener('seeked', onSeeked);
          });
          const targetSeek = Math.min(isFinite(video.duration) && video.duration > 60 ? 120 : 25, (video.duration || 30) * 0.5);
          video.currentTime = targetSeek;
          await seekPromise;
          if (typeof video.requestVideoFrameCallback === 'function') {
            await new Promise(resolve => {
              let done = false;
              setTimeout(() => { if (!done) { done = true; resolve(); } }, 3000);
              video.requestVideoFrameCallback((_now, meta) => {
                if (!done) { done = true; rVFCAfter = meta.mediaTime; resolve(); }
              });
            });
          }
          return {
            ok: true,
            preTime: Number(preTime.toFixed(2)),
            targetSeek: Number(targetSeek.toFixed(2)),
            currentTime: Number(video.currentTime.toFixed(2)),
            seekingSeen,
            seekedSeen,
            readyState: video.readyState,
            rVFCBefore,
            rVFCAfter
          };
        """)
        fputs("[QA_YT_REAL DIAG] seek=\(seekResult)\n", stderr)
        check((seekResult["seekedSeen"] as? Bool) == true
              && (seekResult["readyState"] as? Int ?? 0) >= 2
              && (seekResult["currentTime"] as? Double ?? 0) >= 15.0,
              "Real YouTube: video seek completes seeked transition with readyState >= 2")
    }

    private func runRustShieldQA() async {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--qa-shield-rust"), args.count > idx + 1,
              let fixtureURL = URL(string: args[idx + 1]) else {
            check(false, "Usage: --qa-shield-rust <fixtureURL>")
            return
        }

        let qaID = UUID()
        let qaRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vertical-webkit-qa-rust-shield-\(qaID.uuidString)", isDirectory: true)
        guard let profile = try? BrowserProfile.isolatedTemporary(root: qaRoot, identifier: qaID),
              let isolatedRoot = profile.root else {
            check(false, "QA root failed isolation guard")
            return
        }
        try? FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedRoot) }

        // 1. Verify bundled adblock-rust lists compile into <=150k-rule WKContentRuleList chunks
        let prepareStart = ProcessInfo.processInfo.systemUptime
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var resumed = false
            VerticalShieldEngine.prepare(profile: profile) {
                guard !resumed else { return }
                resumed = true
                cont.resume()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 45.0) {
                guard !resumed else { return }
                resumed = true
                cont.resume()
            }
        }
        let prepareMs = Int((ProcessInfo.processInfo.systemUptime - prepareStart) * 1_000)
        fputs("[QA_SHIELD_RUST] prepare_ms=\(prepareMs) lists=\(VerticalShieldEngine.rustRuleLists.count) total_rules=\(VerticalShieldEngine.rustTotalRules)\n", stderr)
        check(VerticalShieldEngine.isRustReady && VerticalShieldEngine.rustRuleLists.count >= 2 && VerticalShieldEngine.rustTotalRules > 140_000,
              "adblock-rust prepared \(VerticalShieldEngine.rustRuleLists.count) WKContentRuleList chunks (\(VerticalShieldEngine.rustTotalRules) rules)")

        // 2. Verify custom ShieldRustEngine cosmetic, style, scriptlet, and chunking FFI directly
        let sampleList = [
            "||blocked-ads.test^",
            "127.0.0.1##.custom-rust-ad",
            "127.0.0.1##.custom-style-box:style(opacity: 0.25 !important;)",
            "127.0.0.1##+js(set, __vsRustScriptletActive, true)"
        ].joined(separator: "\n")
        let customEngine = ShieldRustEngine(lists: [ShieldFilterListPayload(text: sampleList, hosts: false)])
        let customCosmetic = customEngine?.cosmeticResources(for: fixtureURL)
        check(customCosmetic?.hideSelectors.contains(".custom-rust-ad") == true
              && customCosmetic?.styleRules.contains(where: { $0.selector == ".custom-style-box" }) == true
              && customCosmetic?.injectedScript.contains("verticalScriptletSetConstant") == true,
              "ShieldRustEngine returns cosmetic selectors, :style() rules, and scriptlet JS")

        // 3. Verify live WKWebView blocks network ad pattern + applies generic cosmetic CSS without degrading load
        let offscreen = CommandLine.arguments.contains("--qa-offscreen")
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: NSSize(width: 960, height: 680)),
            styleMask: offscreen ? [.borderless] : [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView
        if offscreen {
            window.alphaValue = 0.01
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
        }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.addScriptMessageHandler(
            VerticalShieldCosmeticHandler.shared,
            contentWorld: .defaultClient,
            name: VerticalShieldCosmeticHandler.messageName
        )
        let web = WKWebView(frame: rootView.bounds, configuration: cfg)
        rootView.addSubview(web)

        let loadStart = ProcessInfo.processInfo.systemUptime
        VerticalShieldEngine.syncWebView(for: fixtureURL, shieldEnabled: true, rustShieldEnabled: true, in: web)
        web.load(URLRequest(url: fixtureURL))
        for _ in 0..<50 where web.isLoading { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(450))
        let loadMs = Int((ProcessInfo.processInfo.systemUptime - loadStart) * 1_000)

        let res = await evalJSON(web, """
          const adEl = document.getElementById('ad_banner');
          const legitEl = document.getElementById('legit_content');
          return {
            adDisplay: adEl ? getComputedStyle(adEl).display : 'missing',
            legitDisplay: legitEl ? getComputedStyle(legitEl).display : 'missing',
            adScriptBlocked: window.__rustAdScriptLoaded === false,
            legitScriptLoaded: window.__legitScriptLoaded === true,
            cosmeticStylePresent: !!document.getElementById('__vertical_shield_generic_css') || !!document.getElementById('__vertical_shield_css')
          };
        """)
        fputs("[QA_SHIELD_RUST] load_ms=\(loadMs) result=\(res)\n", stderr)
        check(res["adScriptBlocked"] as? Bool == true && res["legitScriptLoaded"] as? Bool == true,
              "adblock-rust WKContentRuleList blocks ad script while allowing first-party script")
        check(res["adDisplay"] as? String == "none" && res["legitDisplay"] as? String == "block",
              "adblock-rust cosmetic filtering hides .ad-banner (#ad_banner) while preserving legit content")
        check(loadMs < 3000, "Fixture page load with adblock-rust active completed in \(loadMs) ms (< 3000 ms)")
        VerticalShieldEngine.unregister(web)
    }
}
#endif
