#if VERTICAL_ISOLATED_BUILD
import AppKit
import Foundation
import WebKit

/// Isolated real-HTTPS-site Bitwarden autofill QA runner (Neon exclusive).
/// Uses 100% synthetic local Bitwarden mock server + dummy vault entries ONLY.
/// NEVER submits forms or logs into real services; NEVER reads real user profile/credentials.
@available(macOS 15.4, *)
@MainActor
final class BitwardenRealSiteQA: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var qaExtWindow: QASyntheticWindow?
    private var qaExtTab: QASyntheticTab?
    private var passed = 0
    private var failed = 0

    nonisolated override init() { super.init() }

    private func check(_ cond: Bool, _ label: String) {
        if cond {
            passed += 1
            fputs("[QA_REAL_AUTOFILL PASS] \(label)\n", stderr)
        } else {
            failed += 1
            fputs("[QA_REAL_AUTOFILL FAIL] \(label)\n", stderr)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await runAll()
            fputs("[QA_REAL_AUTOFILL_SUMMARY] passed=\(passed) failed=\(failed)\n", stderr)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) { finish(["__evalTimeout": true]) }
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
        guard let idx = args.firstIndex(of: "--qa-bw-real-sites"), args.count > idx + 2 else {
            check(false, "Usage: --qa-bw-real-sites <bitwarden.crx> <mockBaseURL>")
            return
        }
        let crxURL = URL(fileURLWithPath: args[idx + 1])
        let mockBase = args[idx + 2]
        let qaID = UUID()
        let qaRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vertical-webkit-qa-realsite-\(qaID.uuidString)", isDirectory: true)
        guard let profile = try? BrowserProfile.isolatedTemporary(root: qaRoot, identifier: qaID, persistentSession: true, websiteStoreID: qaID),
              let isolatedRoot = profile.root else {
            check(false, "QA root failed isolation guard")
            return
        }
        try? FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
        let dataStore = profile.makeWebsiteStore(privateBrowsing: false)
        WebExtensionHelper.shared.setup(profile: profile, dataStore: dataStore)

        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1100, height: 760),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vertical Neon Real-Site Bitwarden Autofill QA"
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView

        // Create and register the real WKWebView + WKWebExtensionWindow BEFORE installing Bitwarden
        // to reproduce a real user installing Bitwarden with a browser window open (onInstalled test!).
        let pageCfg = WKWebViewConfiguration()
        pageCfg.websiteDataStore = dataStore
        pageCfg.defaultWebpagePreferences.preferredContentMode = .desktop
        if let appName = GoogleSearchUserAgent.safariApplicationName {
            pageCfg.applicationNameForUserAgent = appName
        }
        pageCfg.webExtensionController = WebExtensionHelper.shared.controller
        // Attach CSP violation observer at document_start so we see any blocked webkit-extension:// iframes!
        let cspObserver = WKUserScript(source: """
            window.__qaCspViolations = [];
            document.addEventListener('securitypolicyviolation', (e) => {
              window.__qaCspViolations.push({
                directive: e.violatedDirective || e.effectiveDirective || '',
                blockedURI: (e.blockedURI || '').slice(0, 120)
              });
            }, true);
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
        pageCfg.userContentController.addUserScript(cspObserver)

        let siteWeb = WKWebView(frame: rootView.bounds, configuration: pageCfg)
        siteWeb.autoresizingMask = [.width, .height]
        rootView.addSubview(siteWeb)

        let extWin = QASyntheticWindow()
        let extTab = QASyntheticTab(webView: siteWeb, window: extWin)
        extWin.qaTabs = [extTab]
        self.qaExtWindow = extWin
        self.qaExtTab = extTab
        WebExtensionHelper.shared.qaWindowOverride = extWin
        WebExtensionHelper.shared.controller.didOpenWindow(extWin)
        WebExtensionHelper.shared.controller.didOpenTab(extTab)
        WebExtensionHelper.shared.controller.didFocusWindow(extWin)
        WebExtensionHelper.shared.controller.didActivateTab(extTab, previousActiveTab: nil)

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        let bwId = BitwardenPopupDiagnostics.extensionID
        let anchor = NSRect(x: 1020, y: 710, width: 28, height: 28)
        do {
            let ticket = try await WebExtensionHelper.shared.stageExtensionFromCRX(fileURL: crxURL, expectedId: bwId)
            let meta = try await WebExtensionHelper.shared.confirmInstallExtension(ticket)
            check((meta["adaptationVersion"] as? Int) == ExtensionAdaptationLayer.adaptationVersion,
                  "Bitwarden installed with ExtensionAdaptationLayer v\(ExtensionAdaptationLayer.adaptationVersion)")

            if let path = meta["path"] as? String {
                let dir = URL(fileURLWithPath: path, isDirectory: true)
                let httpsMock = mockBase.replacingOccurrences(of: "http://", with: "https://")
                let qaFetchHook = """
                \n;(function(r){if(!r||r.__qaLoopbackFetch)return;r.__qaLoopbackFetch=true;var of=r.fetch;if(typeof of!=='function')return;r.fetch=async function(input,init){try{if(typeof input==='string'&&input.indexOf('\(httpsMock)')===0){input='http://'+input.slice(8);}else if(input&&typeof input.url==='string'&&input.url.indexOf('\(httpsMock)')===0){var u='http://'+input.url.slice(8);var opts={method:input.method,headers:new Headers(input.headers),mode:'cors',credentials:'omit'};if(input.method!=='GET'&&input.method!=='HEAD'){opts.body=await input.clone().arrayBuffer();}return of.call(r,u,opts);}}catch(_){}return of.call(r,input,init);};})(typeof globalThis!=='undefined'?globalThis:self);\n
                """
                let compatURL = dir.appendingPathComponent(ExtensionAdaptationLayer.compatScriptFilename)
                if let existing = try? String(contentsOf: compatURL, encoding: .utf8) {
                    try? Data((existing + qaFetchHook).utf8).write(to: compatURL, options: .atomic)
                }
                let bgURL = dir.appendingPathComponent("background.js")
                if let existingBg = try? String(contentsOf: bgURL, encoding: .utf8) {
                    try? Data((qaFetchHook + existingBg).utf8).write(to: bgURL, options: .atomic)
                }
                try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: false)
                try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: true)
            }
        } catch {
            check(false, "Bitwarden CRX install failed: \(error.localizedDescription)")
            return
        }

        try? await Task.sleep(for: .seconds(2))

        // Open popup to sign in to synthetic mock vault
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .seconds(2))
        guard let pv = ExtensionPopupHost.shared.webView else { check(false, "Popup webView exists"); return }

        let nativeDefaults = await evalJSON(pv, """
          const all = await chrome.storage.local.get(null);
          return {
            inlineMenuVisibility: all.global_autofillSettingsLocal_inlineMenuVisibility ?? null,
            extensionInstalled: all.global_browserInitialInstall_extensionInstalled ?? null,
            keysCount: Object.keys(all).length
          };
        """)
        fputs("[QA_REAL_AUTOFILL DIAG] fresh_onInstalled_defaults=\(nativeDefaults)\n", stderr)

        let httpsBase = mockBase.replacingOccurrences(of: "http://", with: "https://")
        _ = await evalJSON(pv, """
          const base = "\(httpsBase)";
          await chrome.storage.local.set({
            global_environment_environment: {
              region: "Self-hosted",
              urls: { base: base, webVault: base, api: base + "/api", identity: base + "/identity", icons: base + "/icons", notifications: base + "/notifications", events: base + "/events", keyConnector: null }
            }
          });
          return { ok: true };
        """)

        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(500))
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .seconds(2))
        guard let pv2 = ExtensionPopupHost.shared.webView else { return }

        // Sign in to synthetic mock vault (email -> password -> synthetic OTP -> unlock -> sync)
        _ = await evalJSON(pv2, """
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          const setVal = (el, val) => {
            el.focus();
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, val);
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          };
          const introBtns = Array.from(document.querySelectorAll('app-intro-carousel button, bit-intro-carousel button'));
          if (introBtns.length) {
            (introBtns.find(b => /log\\s*in|iniciar|sign\\s*in/i.test(b.innerText || '')) || introBtns[introBtns.length - 1]).click();
            await sleep(800);
          }
          const emailEl = document.querySelector('input[type="email"], input[formcontrolname="email"], input[name="email"]');
          if (emailEl) { setVal(emailEl, "qa-synthetic@example.test"); await sleep(200); document.querySelector('button[type="submit"]')?.click(); await sleep(1200); }
          const passEl = document.querySelector('input[type="password"]');
          if (passEl) { setVal(passEl, "SyntheticTestPass#2026!"); await sleep(200); document.querySelector('button[type="submit"]')?.click(); await sleep(1800); }
          const otpEl = document.querySelector('input[formcontrolname="code"], input[name="code"], input[type="text"], input[inputmode="numeric"]');
          if (otpEl) { setVal(otpEl, "654321"); await sleep(200); document.querySelector('button[type="submit"]')?.click(); await sleep(2500); }
          return { hash: location.hash };
        """)

        // Verify native onInstalled initialized inlineMenuVisibility == 2 without host forcing it!
        let visCheck = await evalJSON(pv2, """
          const all = await chrome.storage.local.get(['global_autofillSettingsLocal_inlineMenuVisibility', '__vertical_onInstalled_dispatched']);
          const cur = all.global_autofillSettingsLocal_inlineMenuVisibility;
          const val = (cur && typeof cur === 'object' && '__json__' in cur) ? cur.value : cur;
          return { wasNative2: Number(val) === 2, curVal: val ?? null, dispatchedFlag: !!all.__vertical_onInstalled_dispatched, hash: location.hash };
        """)
        fputs("[QA_REAL_AUTOFILL DIAG] vault_ready=\(visCheck)\n", stderr)
        check((visCheck["wasNative2"] as? Bool) == true && (visCheck["dispatchedFlag"] as? Bool) == true,
              "Fresh install natively initialized inlineMenuVisibility=2 via onInstalled (one-shot flag set)")
        check((visCheck["hash"] as? String ?? "").contains("/tabs/"), "Synthetic Bitwarden vault unlocked before real-site tests")
        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(500))

        // Test 3 REAL PUBLIC HTTPS SITES (NEVER submitting forms!)
        let targets: [(name: String, url: String, inputSelector: String, expectedUser: String, expectPassword: Bool)] = [
            ("github", "https://github.com/login", "input#login_field", "dummy-github-qa@example.test", true),
            ("google", "https://accounts.google.com/", "input[type='email'], input#identifierId", "dummy-google-qa@example.test", false),
            ("spacemail", "https://www.spacemail.com/login/", "input[type='email'], input[name*='mail' i], input[name*='user' i], input[type='text']", "dummy-spacemail-qa@example.test", true),
        ]

        for target in targets {
            guard let u = URL(string: target.url) else { continue }
            siteWeb.load(URLRequest(url: u))
            for _ in 0..<50 where siteWeb.isLoading {
                try? await Task.sleep(for: .milliseconds(200))
            }
            WebExtensionHelper.shared.controller.didChangeTabProperties([.loading, WKWebExtension.TabChangedProperties(rawValue: 256), .title], for: extTab)
            try? await Task.sleep(for: .seconds(3))

            let pageInfo = await evalJSON(siteWeb, """
              const sel = \(String(data: try! JSONSerialization.data(withJSONObject: target.inputSelector, options: .fragmentsAllowed), encoding: .utf8)!);
              let inp = document.querySelector(sel);
              for (let i = 0; i < 20 && !inp; i++) {
                await new Promise(r => setTimeout(r, 300));
                inp = document.querySelector(sel);
              }
              const passInp = document.querySelector('input[type="password"]');
              const r = inp ? inp.getBoundingClientRect() : null;
              return {
                href: location.href,
                title: document.title,
                foundInput: !!inp,
                inputTag: inp ? (inp.tagName + '#' + (inp.id || '') + '[name=' + (inp.name || '') + ']') : null,
                foundPass: !!passInp,
                rect: r ? { x: Math.round(r.left + r.width/2), y: Math.round(r.top + r.height/2), w: Math.round(r.width), h: Math.round(r.height) } : null,
                vh: window.innerHeight,
                cspViolations: (window.__qaCspViolations || []).slice(0, 10)
              };
            """)
            fputs("[QA_REAL_AUTOFILL DIAG] site=\(target.name) loaded=\(pageInfo)\n", stderr)

            guard (pageInfo["foundInput"] as? Bool) == true,
                  let rect = pageInfo["rect"] as? [String: Any],
                  let rx = rect["x"] as? Int,
                  let ry = rect["y"] as? Int,
                  let rw = rect["w"] as? Int,
                  let rh = rect["h"] as? Int,
                  let vh = pageInfo["vh"] as? Int else {
                check(false, "[\(target.name)] Located real login input on public page")
                continue
            }

            // CRITICAL: Keep ZERO popup open and give the real page window key focus (document.hasFocus() === true),
            // just like a real user clicking the input field!
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(siteWeb)
            try? await Task.sleep(for: .milliseconds(300))

            // Focus the real input directly on the real page (no popup!) so Bitwarden's focus listener fires naturally
            // with document.hasFocus() === true.
            let focusRes = await evalJSON(siteWeb, """
              const inp = document.querySelector(\(String(data: try! JSONSerialization.data(withJSONObject: target.inputSelector, options: .fragmentsAllowed), encoding: .utf8)!));
              inp.focus();
              inp.click();
              return { hasFocus: document.hasFocus(), activeId: document.activeElement?.id || document.activeElement?.name || '' };
            """)
            // Also send a real AppKit mouseDown+mouseUp onto the input center so isTrusted focus/click fires
            let flipped = siteWeb.isFlipped
            let inpPt = siteWeb.convert(NSPoint(x: Double(rx), y: flipped ? Double(ry) : Double(vh - ry)), to: nil)
            if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 10, clickCount: 1, pressure: 1.0),
               let u = NSEvent.mouseEvent(with: .leftMouseUp, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 11, clickCount: 1, pressure: 0.0) {
                siteWeb.mouseDown(with: d)
                siteWeb.mouseUp(with: u)
            }
            try? await Task.sleep(for: .milliseconds(1600))

            // Capture real visual screenshot BEFORE clicking the dropdown item!
            let snapCfg = WKSnapshotConfiguration()
            snapCfg.rect = CGRect(x: 0, y: 0, width: 960, height: 640)
            if let img = try? await siteWeb.takeSnapshot(configuration: snapCfg),
               let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: isolatedRoot.appendingPathComponent("neon_real_\(target.name).png"))
            }

            // Click the inline dropdown suggestion directly below the input (rx, ry + rh/2 + 30) WITHOUT opening any popup!
            let dropY = Double(ry) + Double(rh) / 2.0 + 30.0
            let dropPt = siteWeb.convert(NSPoint(x: Double(rx), y: flipped ? dropY : Double(vh) - dropY), to: nil)
            if let d2 = NSEvent.mouseEvent(with: .leftMouseDown, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 12, clickCount: 1, pressure: 1.0),
               let u2 = NSEvent.mouseEvent(with: .leftMouseUp, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 13, clickCount: 1, pressure: 0.0) {
                siteWeb.mouseDown(with: d2)
                siteWeb.mouseUp(with: u2)
            }
            try? await Task.sleep(for: .milliseconds(1200))

            if let img2 = try? await siteWeb.takeSnapshot(configuration: snapCfg),
               let tiff2 = img2.tiffRepresentation,
               let rep2 = NSBitmapImageRep(data: tiff2),
               let png2 = rep2.representation(using: .png, properties: [:]) {
                try? png2.write(to: isolatedRoot.appendingPathComponent("neon_real_\(target.name)_after.png"))
            }

            let fillRes = await evalJSON(siteWeb, """
              const inp = document.querySelector(\(String(data: try! JSONSerialization.data(withJSONObject: target.inputSelector, options: .fragmentsAllowed), encoding: .utf8)!));
              const passInp = document.querySelector('input[type="password"]');
              return {
                emailVal: inp ? inp.value : '',
                passFilled: passInp ? (passInp.value.length > 0) : false,
                cspViolations: (window.__qaCspViolations || []).slice(0, 10)
              };
            """)
            fputs("[QA_REAL_AUTOFILL DIAG] site=\(target.name) focus=\(focusRes) afterInlineSelect=\(fillRes)\n", stderr)

            let emailFilledOk = (fillRes["emailVal"] as? String) == target.expectedUser
            let passFilledOk = !target.expectPassword || ((fillRes["passFilled"] as? Bool) == true)
            check(emailFilledOk && passFilledOk,
                  "[\(target.name)] Real inline dropdown click filled fields without popup (emailMatch=\(emailFilledOk), passFilled=\(fillRes["passFilled"] ?? false))")

            if target.name == "github" {
                // REPRODUCE USER REPORT: reload (Cmd+R) after inline autofill worked once!
                siteWeb.reload()
                for _ in 0..<50 where siteWeb.isLoading {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                WebExtensionHelper.shared.controller.didChangeTabProperties([.loading, WKWebExtension.TabChangedProperties(rawValue: 256), .title], for: extTab)
                try? await Task.sleep(for: .seconds(3))
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(siteWeb)
                try? await Task.sleep(for: .milliseconds(300))
                _ = await evalJSON(siteWeb, "const inp = document.querySelector('input#login_field'); if (inp) { inp.focus(); inp.click(); } return { ok: !!inp };")
                if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 40, clickCount: 1, pressure: 1.0),
                   let u = NSEvent.mouseEvent(with: .leftMouseUp, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 41, clickCount: 1, pressure: 0.0) {
                    siteWeb.mouseDown(with: d); siteWeb.mouseUp(with: u)
                }
                try? await Task.sleep(for: .milliseconds(1600))
                if let imgR = try? await siteWeb.takeSnapshot(configuration: snapCfg),
                   let tiffR = imgR.tiffRepresentation,
                   let repR = NSBitmapImageRep(data: tiffR),
                   let pngR = repR.representation(using: .png, properties: [:]) {
                    try? pngR.write(to: isolatedRoot.appendingPathComponent("neon_reload_github.png"))
                }
                if let d2 = NSEvent.mouseEvent(with: .leftMouseDown, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 42, clickCount: 1, pressure: 1.0),
                   let u2 = NSEvent.mouseEvent(with: .leftMouseUp, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 43, clickCount: 1, pressure: 0.0) {
                    siteWeb.mouseDown(with: d2); siteWeb.mouseUp(with: u2)
                }
                try? await Task.sleep(for: .milliseconds(1200))
                let reloadFill = await evalJSON(siteWeb, """
                  const inp = document.querySelector('input#login_field');
                  const passInp = document.querySelector('input[type="password"]');
                  return { emailVal: inp ? inp.value : '', passFilled: passInp ? (passInp.value.length > 0) : false };
                """)
                fputs("[QA_REAL_AUTOFILL DIAG] site=github-after-reload fill=\(reloadFill)\n", stderr)
                let reloadOk = (reloadFill["emailVal"] as? String) == target.expectedUser && (reloadFill["passFilled"] as? Bool) == true
                check(reloadOk, "[github-after-reload] Inline autofill still works after Cmd+R reload")
            }
        }

        // Test 4: Reproduce VerticalController's EXACT lazy-tab lifecycle with its own activeTab window:
        // didOpenTab(lazyTab) + didActivateTab(lazyTab) while webView == nil, THEN bind WKWebView and load Spacemail!
        @MainActor final class QALazyWindow: NSObject, WKWebExtensionWindow {
            var active: (any WKWebExtensionTab)?
            var allTabs: [any WKWebExtensionTab] = []
            func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { allTabs }
            func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { active }
            func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
            func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
            func isUsingPrivateBrowsing(for context: WKWebExtensionContext) -> Bool { false }
            func frame(for context: WKWebExtensionContext) -> CGRect { CGRect(x: 80, y: 80, width: 1100, height: 760) }
        }
        @MainActor final class QALazyTab: NSObject, WKWebExtensionTab {
            var webView: WKWebView?
            weak var ownerWindow: QALazyWindow?
            var fallbackURL: URL?
            func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
            func url(for context: WKWebExtensionContext) -> URL? { webView?.url ?? fallbackURL }
            func title(for context: WKWebExtensionContext) -> String? { webView?.title }
            func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { ownerWindow }
            func indexInWindow(for context: WKWebExtensionContext) -> Int { 0 }
            func isSelected(for context: WKWebExtensionContext) -> Bool { true }
            func isPinned(for context: WKWebExtensionContext) -> Bool { false }
            func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { webView?.isLoading == false }
        }
        let lazyWin = QALazyWindow()
        let lazyTab = QALazyTab()
        lazyTab.ownerWindow = lazyWin
        lazyTab.fallbackURL = URL(string: "https://www.spacemail.com/login/")
        lazyWin.allTabs = [lazyTab]
        lazyWin.active = lazyTab
        WebExtensionHelper.shared.controller.didCloseWindow(extWin)
        WebExtensionHelper.shared.qaWindowOverride = lazyWin
        WebExtensionHelper.shared.controller.didOpenWindow(lazyWin)
        // 1) Open & activate while webView == nil (EXACTLY like VerticalController.addTab -> activate -> loadIfNeeded!)
        WebExtensionHelper.shared.controller.didOpenTab(lazyTab)
        WebExtensionHelper.shared.controller.didFocusWindow(lazyWin)
        WebExtensionHelper.shared.controller.didActivateTab(lazyTab, previousActiveTab: nil)
        // 2) Now lazily create WKWebView, bind it, and re-register the tab with WKWebExtensionController!
        let lazyWeb = WKWebView(frame: rootView.bounds, configuration: pageCfg)
        lazyWeb.autoresizingMask = [.width, .height]
        siteWeb.removeFromSuperview()
        rootView.addSubview(lazyWeb)
        lazyTab.webView = lazyWeb
        WebExtensionHelper.shared.controller.didCloseTab(lazyTab, windowIsClosing: false)
        WebExtensionHelper.shared.controller.didOpenTab(lazyTab)
        WebExtensionHelper.shared.controller.didActivateTab(lazyTab, previousActiveTab: nil)
        lazyWeb.load(URLRequest(url: URL(string: "https://www.spacemail.com/login/")!))
        for _ in 0..<50 where lazyWeb.isLoading {
            try? await Task.sleep(for: .milliseconds(200))
        }
        WebExtensionHelper.shared.controller.didChangeTabProperties([.loading, WKWebExtension.TabChangedProperties(rawValue: 256), .title], for: lazyTab)
        try? await Task.sleep(for: .seconds(3))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(lazyWeb)
        try? await Task.sleep(for: .milliseconds(300))
        let lazyInfo = await evalJSON(lazyWeb, """
          const inp = document.querySelector("input[type='email'], input[name*='mail' i], input[name*='user' i], input[type='text']");
          if (inp) { inp.focus(); inp.click(); }
          const r = inp ? inp.getBoundingClientRect() : null;
          return {
            found: !!inp,
            rect: r ? { x: Math.round(r.left + r.width/2), y: Math.round(r.top + r.height/2), h: Math.round(r.height) } : null,
            vh: window.innerHeight
          };
        """)
        if let r = lazyInfo["rect"] as? [String: Any],
           let rx = r["x"] as? Int, let ry = r["y"] as? Int, let rh = r["h"] as? Int,
           let vh = lazyInfo["vh"] as? Int {
            let flipped = lazyWeb.isFlipped
            let inpPt = lazyWeb.convert(NSPoint(x: Double(rx), y: flipped ? Double(ry) : Double(vh - ry)), to: nil)
            if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 20, clickCount: 1, pressure: 1.0),
               let u = NSEvent.mouseEvent(with: .leftMouseUp, location: inpPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 21, clickCount: 1, pressure: 0.0) {
                lazyWeb.mouseDown(with: d); lazyWeb.mouseUp(with: u)
            }
            try? await Task.sleep(for: .milliseconds(1600))
            let dropY = Double(ry) + Double(rh) / 2.0 + 30.0
            let dropPt = lazyWeb.convert(NSPoint(x: Double(rx), y: flipped ? dropY : Double(vh) - dropY), to: nil)
            if let d2 = NSEvent.mouseEvent(with: .leftMouseDown, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 22, clickCount: 1, pressure: 1.0),
               let u2 = NSEvent.mouseEvent(with: .leftMouseUp, location: dropPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 23, clickCount: 1, pressure: 0.0) {
                lazyWeb.mouseDown(with: d2); lazyWeb.mouseUp(with: u2)
            }
            try? await Task.sleep(for: .milliseconds(1200))
            let lazyFill = await evalJSON(lazyWeb, """
              const inp = document.querySelector("input[type='email'], input[name*='mail' i], input[name*='user' i], input[type='text']");
              const pass = document.querySelector('input[type="password"]');
              return { emailVal: inp ? inp.value : '', passFilled: pass ? (pass.value.length > 0) : false };
            """)
            fputs("[QA_REAL_AUTOFILL DIAG] lazy_tab_spacemail=\(lazyFill)\n", stderr)
            let ok = (lazyFill["emailVal"] as? String) == "dummy-spacemail-qa@example.test" && (lazyFill["passFilled"] as? Bool) == true
            check(ok, "[spacemail-lazy-tab] Inline autofill works on lazily-bound WKWebView tab")
        } else {
            check(false, "[spacemail-lazy-tab] Located input on lazy tab")
        }

        // Test 5: Respect explicit user choice (disable inline menu = 0, reload extension, verify it stays 0!)
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: lazyTab, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .milliseconds(1500))
        if let pvOptOut = ExtensionPopupHost.shared.webView {
            _ = await evalJSON(pvOptOut, """
              await chrome.storage.local.set({ global_autofillSettingsLocal_inlineMenuVisibility: { __json__: true, value: 0 } });
              return { ok: true };
            """)
        }
        ExtensionPopupHost.shared.close()
        try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: false)
        try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: true)
        try? await Task.sleep(for: .milliseconds(1500))
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: lazyTab, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .milliseconds(1500))
        var preservedZero = false
        if let pvAfterReload = ExtensionPopupHost.shared.webView {
            let res = await evalJSON(pvAfterReload, """
              const cur = (await chrome.storage.local.get('global_autofillSettingsLocal_inlineMenuVisibility')).global_autofillSettingsLocal_inlineMenuVisibility;
              const val = (cur && typeof cur === 'object' && '__json__' in cur) ? cur.value : cur;
              return { val: Number(val) };
            """)
            preservedZero = (res["val"] as? Int) == 0
        }
        ExtensionPopupHost.shared.close()
        check(preservedZero, "Explicit user opt-out (inlineMenuVisibility=0) is preserved across reload")
    }
}
#endif
