#if VERTICAL_ISOLATED_BUILD
import AppKit
import Foundation
import WebKit

/// Isolated synthetic Bitwarden E2E QA runner (zero real user credentials, zero habitual profile access).
/// Exercises:
/// 1. BroadcastChannel security negative checks (embedded iframe / spoofed sender rejection)
/// 2. Full synthetic Bitwarden E2E against a local 127.0.0.1 mock Bitwarden server:
///    self-hosted server config -> email -> password -> simulated OTP -> real crypto unlock ->
///    worker fullSyncFinished -> vault item decrypted -> synthetic autofill (inline menu + popup fill + dynamic SPA) ->
///    popup close & reopen -> context reload/restart.
@available(macOS 15.4, *)
@MainActor
final class QASyntheticTab: NSObject, WKWebExtensionTab {
    let webView: WKWebView
    weak var ownerWindow: QASyntheticWindow?
    init(webView: WKWebView, window: QASyntheticWindow) {
        self.webView = webView
        self.ownerWindow = window
    }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { ownerWindow }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { 0 }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
    func isPinned(for context: WKWebExtensionContext) -> Bool { false }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }
}

@available(macOS 15.4, *)
@MainActor
final class QASyntheticWindow: NSObject, WKWebExtensionWindow {
    var qaTabs: [QASyntheticTab] = []
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { qaTabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { qaTabs.first }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isUsingPrivateBrowsing(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { CGRect(x: 120, y: 120, width: 900, height: 700) }
}

@available(macOS 15.4, *)
@MainActor
final class BitwardenSyntheticE2EQA: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var qaExtWindow: QASyntheticWindow?
    private var qaExtTab: QASyntheticTab?
    private var passed = 0
    private var failed = 0

    nonisolated override init() {
        super.init()
    }

    private func check(_ cond: Bool, _ label: String) {
        if cond {
            passed += 1
            fputs("[QA_BW_E2E PASS] \(label)\n", stderr)
        } else {
            failed += 1
            fputs("[QA_BW_E2E FAIL] \(label)\n", stderr)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await runAll()
            fputs("[QA_BW_E2E_SUMMARY] passed=\(passed) failed=\(failed)\n", stderr)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) {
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
        guard let crxIdx = args.firstIndex(of: "--qa-bw-synthetic-e2e"),
              args.count > crxIdx + 2 else {
            check(false, "Usage: --qa-bw-synthetic-e2e <bitwarden.crx> <mockServerBaseURL>")
            return
        }
        let crxURL = URL(fileURLWithPath: args[crxIdx + 1])
        let mockBase = args[crxIdx + 2]
        let qaID = UUID()
        let qaRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vertical-webkit-qa-bwe2e-\(qaID.uuidString)", isDirectory: true)
        guard let profile = try? BrowserProfile.isolatedTemporary(
            root: qaRoot,
            identifier: qaID,
            persistentSession: true,
            websiteStoreID: qaID
        ), let isolatedRoot = profile.root else {
            check(false, "QA root failed isolation guard")
            return
        }
        try? FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
        let dataStore = profile.makeWebsiteStore(privateBrowsing: false)
        WebExtensionHelper.shared.setup(profile: profile, dataStore: dataStore)

        window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 900, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vertical Synthetic Bitwarden E2E QA"
        let rootView = NSView(frame: window.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]
        window.contentView = rootView
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        let bwId = BitwardenPopupDiagnostics.extensionID
        do {
            let ticket = try await WebExtensionHelper.shared.stageExtensionFromCRX(fileURL: crxURL, expectedId: bwId)
            let meta = try await WebExtensionHelper.shared.confirmInstallExtension(ticket)
            check((meta["adaptationVersion"] as? Int) == ExtensionAdaptationLayer.adaptationVersion,
                  "Bitwarden installed with ExtensionAdaptationLayer v\(ExtensionAdaptationLayer.adaptationVersion)")
            // QA-ONLY loopback fetch redirector so Bitwarden's https:// check passes against our local 127.0.0.1 mock server
            // without modifying system Keychain trust or touching production code.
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
                // Reload extension so the service worker picks up the QA-only loopback redirector
                try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: false)
                try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: true)
            }
        } catch {
            check(false, "Bitwarden CRX install failed: \(error.localizedDescription)")
            return
        }

        guard WebExtensionHelper.shared.context(forExtensionID: bwId) != nil else {
            check(false, "Bitwarden WKWebExtensionContext available")
            return
        }

        // Open popup via ExtensionPopupHost
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let anchor = NSRect(x: 820, y: 650, width: 28, height: 28)
        let opened = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: nil, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        check(opened, "Bitwarden popup opens via ExtensionPopupHost")
        for _ in 0..<40 {
            if ExtensionPopupHost.shared.webView?.url?.scheme == "webkit-extension",
               ExtensionPopupHost.shared.webView?.isLoading == false {
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .milliseconds(800))

        guard let pv = ExtensionPopupHost.shared.webView else {
            check(false, "ExtensionPopupHost.shared.webView exists")
            return
        }

        // 1. Verify v2 compat shim active + test storage.onChanged & runtime.sendMessage worker->popup
        let initDiag = await evalJSON(pv, """
          const out = {
            compatVersion: window.__verticalExtCompatVersion || 0,
            href: location.href,
            hash: location.hash,
            bodyLen: (document.body?.innerText || '').length,
            hasAppRoot: !!document.querySelector('app-root'),
            appRootChildren: document.querySelector('app-root')?.children?.length || 0,
            storageOnChangedDelivered: false,
            broadcastChannelType: typeof BroadcastChannel,
          };
          try {
            const received = await new Promise((resolve) => {
              let done = false;
              const finish = (v) => { if (!done) { done = true; resolve(v); } };
              const fn = (changes, area) => {
                if (changes && changes.__qa_storage_probe) {
                  chrome.storage.onChanged.removeListener(fn);
                  finish(true);
                }
              };
              chrome.storage.onChanged.addListener(fn);
              setTimeout(() => { chrome.storage.onChanged.removeListener(fn); finish(false); }, 1200);
              chrome.storage.local.set({ __qa_storage_probe: Date.now() });
            });
            out.storageOnChangedDelivered = received;
            await chrome.storage.local.remove('__qa_storage_probe');
          } catch (e) {
            out.storageProbeErr = String(e);
          }
          return out;
        """)
        fputs("[QA_BW_E2E DIAG] init=\(initDiag)\n", stderr)
        check((initDiag["compatVersion"] as? Int) == ExtensionAdaptationLayer.adaptationVersion,
              "Popup has __verticalExtCompatVersion == \(ExtensionAdaptationLayer.adaptationVersion)")
        check((initDiag["storageOnChangedDelivered"] as? Bool) == true, "chrome.storage.onChanged delivered to ExtensionPopupHost WKWebView")

        // 1b. Security negative tests for BroadcastChannel relay:
        //     - Static un-tokenized channel names ("vertical-ext-storage", "vertical-ext-messages") must NOT deliver anything.
        //     - Spoofed messages without the per-extension channel token must be ignored.
        let secDiag = await evalJSON(pv, """
          let spoofedStorage = false;
          let spoofedMsg = false;
          const stFn = (ch) => { if (ch && ch.__spoofed_key) spoofedStorage = true; };
          const msgFn = (m) => { if (m && m.__spoofed_msg) spoofedMsg = true; };
          chrome.storage.onChanged.addListener(stFn);
          chrome.runtime.onMessage.addListener(msgFn);
          try {
            const c1 = new BroadcastChannel('vertical-ext-storage');
            c1.postMessage({ from: 'w', changes: { __spoofed_key: { newValue: 1 } }, area: 'local' });
            c1.close();
            const c2 = new BroadcastChannel('vertical-ext-messages');
            c2.postMessage({ from: 'w:evil', url: 'https://evil.example/x', relay: { __spoofed_msg: true } });
            c2.close();
          } catch (_) {}
          await new Promise(r => setTimeout(r, 200));
          chrome.storage.onChanged.removeListener(stFn);
          chrome.runtime.onMessage.removeListener(msgFn);
          return { spoofedStorage, spoofedMsg };
        """)
        check((secDiag["spoofedStorage"] as? Bool) == false && (secDiag["spoofedMsg"] as? Bool) == false,
              "Security negative: static BroadcastChannel spoofed storage/runtime messages rejected")

        // 2. Configure Bitwarden self-hosted environment -> local synthetic mock server (https:// URL rewritten in QA-only loopback hook)
        let httpsBase = mockBase.replacingOccurrences(of: "http://", with: "https://")
        let envRes = await evalJSON(pv, """
          const base = "\(httpsBase)";
          await chrome.storage.local.set({
            global_environment_environment: {
              region: "Self-hosted",
              urls: { base: base, webVault: base, api: base + "/api", identity: base + "/identity", icons: base + "/icons", notifications: base + "/notifications", events: base + "/events", keyConnector: null }
            }
          });
          return { setEnv: true, hash: location.hash };
        """)
        fputs("[QA_BW_E2E DIAG] env=\(envRes)\n", stderr)

        // Reopen popup so Bitwarden boots cleanly with self-hosted environment configured
        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(600))
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: nil, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .seconds(2))

        guard let pv2 = ExtensionPopupHost.shared.webView else {
            check(false, "Reopened popup webView exists")
            return
        }

        // Advance from intro (if shown) -> email -> continue -> password -> submit
        let step1 = await evalJSON(pv2, """
          window.__qaErrors = [];
          const origErr = console.error.bind(console);
          console.error = (...a) => { window.__qaErrors.push(a.map(x => String(x)).join(' ')); origErr(...a); };
          window.addEventListener('unhandledrejection', (e) => window.__qaErrors.push('unhandledrejection:' + String(e.reason)));

          const sleep = (ms) => new Promise(r => setTimeout(r, ms));
          const introBtns = Array.from(document.querySelectorAll('app-intro-carousel button, bit-intro-carousel button'));
          if (introBtns.length) {
            const loginBtn = introBtns.find(b => /log\\s*in|iniciar|sign\\s*in/i.test(b.innerText || '')) || introBtns[introBtns.length - 1];
            loginBtn.click();
            await sleep(900);
          }

          const setVal = (el, val) => {
            el.focus();
            const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
            setter.call(el, val);
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          };

          let emailEl = document.querySelector('input[type="email"], input[formcontrolname="email"], input[name="email"]');
          if (!emailEl) return { stage: "no_email", hash: location.hash, text: (document.body?.innerText || '').slice(0, 200), errs: window.__qaErrors };
          setVal(emailEl, "qa-synthetic@example.test");
          await sleep(300);

          const submitBtn = document.querySelector('button[type="submit"]');
          if (submitBtn) submitBtn.click();
          await sleep(1500);

          let passEl = document.querySelector('input[type="password"]');
          if (!passEl) return { stage: "no_password", hash: location.hash, text: (document.body?.innerText || '').slice(0, 250), errs: window.__qaErrors };
          setVal(passEl, "SyntheticTestPass#2026!");
          await sleep(300);

          const passSubmit = document.querySelector('button[type="submit"]');
          if (passSubmit) passSubmit.click();
          await sleep(2500);

          return {
            stage: "after_password",
            hash: location.hash,
            text: (document.body?.innerText || '').slice(0, 300),
            hasOtpInput: !!document.querySelector('input[formcontrolname="code"], input[name="code"], input[type="text"], input[inputmode="numeric"]'),
            errs: window.__qaErrors
          };
        """)
        fputs("[QA_BW_E2E DIAG] step1=\(step1)\n", stderr)
        let reachedOtp = (step1["hash"] as? String ?? "").contains("new-device-verification")
            || (step1["hasOtpInput"] as? Bool) == true
        check(reachedOtp, "Bitwarden reached New Device Verification (OTP) screen")

        if reachedOtp {
            let submitOtp = await evalJSON(pv2, """
              const setVal = (el, val) => {
                el.focus();
                const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
                setter.call(el, val);
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
              };
              const otpEl = document.querySelector('input[formcontrolname="code"], input[name="code"], input[type="text"], input[inputmode="numeric"]');
              if (!otpEl) return { stage: "no_otp_input", hash: location.hash };
              setVal(otpEl, "654321");
              await new Promise(r => setTimeout(r, 250));
              const btn = document.querySelector('button[type="submit"]');
              if (btn) btn.click();
              return { clicked: !!btn, hash: location.hash };
            """)
            fputs("[QA_BW_E2E DIAG] otpSubmit=\(submitOtp)\n", stderr)

            var reachedVault = false
            for sec in 1...8 {
                try? await Task.sleep(for: .seconds(1))
                guard let liveWeb = ExtensionPopupHost.shared.webView else {
                    fputs("[QA_BW_E2E DIAG] t=\(sec)s webView=nil\n", stderr)
                    break
                }
                let syncSnap = await evalJSON(liveWeb, """
                  return {
                    hash: location.hash,
                    spinning: !!document.querySelector('.bwi-spinner, [class*="spinner"], i.fa-spin'),
                    txt: (document.body?.innerText || '').slice(0, 180),
                    errs: (window.__qaErrors || []).slice(-5)
                  };
                """)
                let storSnap = await evalJSON(liveWeb, """
                  const race = (p, ms) => Promise.race([p, new Promise(r => setTimeout(() => r('__TIMEOUT__'), ms))]);
                  const loc = await race(chrome.storage.local.get(null), 1500);
                  const ses = chrome.storage.session ? await race(chrome.storage.session.get(null), 1500) : '__NONE__';
                  return {
                    localState: loc === '__TIMEOUT__' ? 'TIMEOUT' : ('keys:' + Object.keys(loc || {}).length + ',acct:' + !!(loc && loc.global_account_accounts) + ',active:' + !!(loc && loc.global_account_activeAccountId)),
                    sessionState: ses === '__TIMEOUT__' ? 'TIMEOUT' : (ses === '__NONE__' ? 'NONE' : ('keys:' + Object.keys(ses || {}).length))
                  };
                """)
                fputs("[QA_BW_E2E DIAG] t=\(sec)s sync=\(syncSnap) stor=\(storSnap)\n", stderr)
                let h = syncSnap["hash"] as? String ?? ""
                let txt = syncSnap["txt"] as? String ?? ""
                if h.contains("/tabs/") || h.contains("/vault") || txt.contains("Synthetic QA Vault Item") {
                    reachedVault = true
                    break
                }
            }
            check(reachedVault, "Bitwarden completed OTP + real crypto unlock + fullSync and reached Vault")
        }

        // 3. Close and REOPEN popup — THIS IS WHERE USER SAW BLANK SCREEN!
        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(800))
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: nil, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .seconds(4))

        if let pv3 = ExtensionPopupHost.shared.webView {
            let reopen = await evalJSON(pv3, """
              return {
                hash: location.hash,
                href: location.href,
                bodyLen: (document.body?.innerText || '').length,
                appRootChildren: document.querySelector('app-root')?.children?.length || 0,
                hasVaultItem: (document.body?.innerText || '').includes('Synthetic QA Vault Item'),
                text: (document.body?.innerText || '').slice(0, 300)
              };
            """)
            fputs("[QA_BW_E2E DIAG] reopen=\(reopen)\n", stderr)
            let reopenOk = ((reopen["bodyLen"] as? Int) ?? 0) > 10 && ((reopen["hash"] as? String) ?? "") != ""
            check(reopenOk, "Bitwarden popup after close+reopen is NOT blank (hash=\(reopen["hash"] ?? ""), bodyLen=\(reopen["bodyLen"] ?? 0))")
        } else {
            check(false, "Reopened popup webView after login exists")
        }

        // 3b. Synthetic Autofill Probe: open a real WKWebView tab registered with WKWebExtensionController
        //     on http://127.0.0.1:18777/login-form, enable Bitwarden's native inlineMenuVisibility=2 (OnFieldFocus)
        //     in QA storage (simulating user enabling it in Bitwarden Settings -> Autofill), reload page, focus #email,
        //     and test BOTH inline menu rendering + clicking suggestion AND popup fill!
        if let pvEnable = ExtensionPopupHost.shared.webView {
            let setInlineRes = await evalJSON(pvEnable, """
              await chrome.storage.local.set({ global_autofillSettingsLocal_inlineMenuVisibility: 2 });
              return { setInline: 2 };
            """)
            fputs("[QA_BW_E2E DIAG] set_inline_visibility=\(setInlineRes)\n", stderr)
        }
        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(400))
        let pageCfg = WKWebViewConfiguration()
        pageCfg.websiteDataStore = dataStore
        pageCfg.webExtensionController = WebExtensionHelper.shared.controller
        let loginWeb = WKWebView(frame: rootView.bounds, configuration: pageCfg)
        loginWeb.autoresizingMask = [.width, .height]
        rootView.addSubview(loginWeb)

        let extWin = QASyntheticWindow()
        let extTab = QASyntheticTab(webView: loginWeb, window: extWin)
        extWin.qaTabs = [extTab]
        self.qaExtWindow = extWin
        self.qaExtTab = extTab
        WebExtensionHelper.shared.qaWindowOverride = extWin
        WebExtensionHelper.shared.controller.didOpenWindow(extWin)
        WebExtensionHelper.shared.controller.didOpenTab(extTab)
        WebExtensionHelper.shared.controller.didFocusWindow(extWin)
        WebExtensionHelper.shared.controller.didActivateTab(extTab, previousActiveTab: nil)

        if let loginURL = URL(string: "\(mockBase)/login-form") {
            if let bwCtx = WebExtensionHelper.shared.context(forExtensionID: bwId) {
                fputs("[QA_BW_E2E DIAG] ctx_access: isLoaded=\(bwCtx.isLoaded) hasInjected=\(bwCtx.hasInjectedContent) hasAccess=\(bwCtx.hasAccess(to: loginURL)) patterns=\(bwCtx.grantedPermissionMatchPatterns.keys.map(\.string))\n", stderr)
            }
            loginWeb.load(URLRequest(url: loginURL))
            for _ in 0..<25 where loginWeb.isLoading {
                try? await Task.sleep(for: .milliseconds(150))
            }
            try? await Task.sleep(for: .seconds(2))

            // Inspect Bitwarden's own inline menu setting & test scripting.executeScript + tabs from popup
            _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
            ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
            try? await Task.sleep(for: .seconds(1))
            if let pvCheck = ExtensionPopupHost.shared.webView {
                let settingsDiag = await evalJSON(pvCheck, """
                  const allLocal = await chrome.storage.local.get(null);
                  const autofillKeys = Object.keys(allLocal).filter(k => /autofill|inline|overlay/i.test(k));
                  const autofillVals = {};
                  for (const k of autofillKeys) autofillVals[k] = allLocal[k];
                  const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
                  let execRes = null;
                  if (tabs[0] && tabs[0].id != null) {
                    try {
                      execRes = await chrome.scripting.executeScript({
                        target: { tabId: tabs[0].id },
                        func: () => ({
                          hasBwOverlay: typeof globalThis.bitwardenAutofillInit !== 'undefined',
                          scriptsRan: !!document.documentElement.dataset.bwTest,
                          shadowHosts: Array.from(document.querySelectorAll('*')).filter(e => e.shadowRoot).length,
                          overlayIframes: Array.from(document.querySelectorAll('iframe')).map(f => f.src),
                          inlineMenuButtons: document.querySelectorAll('autofill-inline-menu-button, [data-bw-inline-menu]').length
                        })
                      });
                    } catch (e) {
                      execRes = { err: String(e) };
                    }
                  }
                  return { autofillVals, activeTabId: tabs[0]?.id ?? null, activeTabUrl: tabs[0]?.url ?? null, execRes };
                """)
                fputs("[QA_BW_E2E DIAG] settings_and_script=\(settingsDiag)\n", stderr)
            }
            ExtensionPopupHost.shared.close()
            try? await Task.sleep(for: .milliseconds(500))

            let emailRect = await evalJSON(loginWeb, """
              const r = document.getElementById('email').getBoundingClientRect();
              return { x: r.left + r.width / 2, y: r.top + r.height / 2, w: r.width, h: r.height, vh: window.innerHeight };
            """)
            if let rx = emailRect["x"] as? Double, let ry = emailRect["y"] as? Double, let vh = emailRect["vh"] as? Double {
                // Send a real trusted AppKit mouseDown + mouseUp at the #email field center
                let flipped = loginWeb.isFlipped
                let viewPt = NSPoint(x: rx, y: flipped ? ry : vh - ry)
                let winPt = loginWeb.convert(viewPt, to: nil)
                let winNum = window.windowNumber
                if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: winNum, context: nil, eventNumber: 1, clickCount: 1, pressure: 1.0),
                   let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.05, windowNumber: winNum, context: nil, eventNumber: 2, clickCount: 1, pressure: 0.0) {
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(loginWeb)
                    loginWeb.mouseDown(with: down)
                    loginWeb.mouseUp(with: up)
                }
            }
            try? await Task.sleep(for: .seconds(2))

            // Inspect inside the extension's content-script world via chrome.scripting.executeScript!
            _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
            ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
            try? await Task.sleep(for: .milliseconds(800))
            if let pvPostClick = ExtensionPopupHost.shared.webView {
                let postClickDiag = await evalJSON(pvPostClick, """
                  const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
                  let execRes = null;
                  if (tabs[0] && tabs[0].id != null) {
                    execRes = await chrome.scripting.executeScript({
                      target: { tabId: tabs[0].id },
                      func: async () => {
                        const init = globalThis.bitwardenAutofillInit;
                        const overlay = init?.autofillOverlayContentService;
                        const inlineSvc = init?.autofillInlineMenuContentService;
                        const emailEl = document.getElementById('email');
                        let triggerErr = null;
                        let visResp = null;
                        let frameIdResp = null;
                        let appendErr = null;
                        try { visResp = await chrome.runtime.sendMessage({ command: "getAutofillInlineMenuVisibility" }); } catch (e) { visResp = String(e); }
                        try { frameIdResp = await chrome.runtime.sendMessage({ command: "getCurrentTabFrameId" }); } catch (e) { frameIdResp = String(e); }
                        if (emailEl && overlay && typeof overlay.triggerFormFieldFocusedAction === 'function') {
                          try {
                            emailEl.focus();
                            await overlay.triggerFormFieldFocusedAction(emailEl);
                            await new Promise(r => setTimeout(r, 800));
                          } catch (e) {
                            triggerErr = String(e && e.stack ? e.stack : e);
                          }
                        }
                        const customAfterTrigger = Array.from(document.querySelectorAll('*')).filter(e => e.tagName.includes('-') || e.shadowRoot).length;
                        let btnVis = null, listVis = null, menuPos = null;
                        try { btnVis = await chrome.runtime.sendMessage({ command: "checkIsAutofillInlineMenuButtonVisible" }); } catch (e) { btnVis = String(e); }
                        try { listVis = await chrome.runtime.sendMessage({ command: "checkIsAutofillInlineMenuListVisible" }); } catch (e) { listVis = String(e); }
                        try { menuPos = await chrome.runtime.sendMessage({ command: "getAutofillInlineMenuPosition" }); } catch (e) { menuPos = String(e); }
                        return {
                          visResp,
                          frameIdResp,
                          inlineMenuEnabled: inlineSvc?.inlineMenuEnabled ?? null,
                          formFieldsMapSize: overlay?.formFieldElements?.size ?? -1,
                          mostRecentTag: overlay?.mostRecentlyFocusedField?.id ?? null,
                          customAfterTrigger,
                          btnVis,
                          listVis,
                          menuPos,
                          triggerErr
                        };
                      }
                    });
                  }
                  return { execRes };
                """)
                fputs("[QA_BW_E2E DIAG] post_trusted_click=\(postClickDiag)\n", stderr)
                if let list = postClickDiag["execRes"] as? [[String: Any]],
                   let res = list.first?["result"] as? [String: Any],
                   let pos = res["menuPos"] as? [String: Any],
                   let listPos = pos["list"] as? [String: Any],
                   let listH = listPos["height"] as? Int,
                   let listL = listPos["left"] as? Int,
                   let listT = listPos["top"] as? Int,
                   let listW = listPos["width"] as? Int {
                    check(listH >= 40, "Bitwarden inline autofill menu list renders with real height (height=\(listH), width=\(listW))")
                    // Close popup without blurring page, blur input so fresh focus opens full 63px list, then click item!
                    ExtensionPopupHost.shared.close()
                    _ = await evalJSON(loginWeb, "document.getElementById('email')?.blur(); return { ok: true };")
                    try? await Task.sleep(for: .milliseconds(300))
                    // Re-focus email via trusted click so inline menu is open with zero popup
                    if let rx = emailRect["x"] as? Double, let ry = emailRect["y"] as? Double, let vh = emailRect["vh"] as? Double {
                        let flipped = loginWeb.isFlipped
                        let viewPt = NSPoint(x: rx, y: flipped ? ry : vh - ry)
                        let winPt = loginWeb.convert(viewPt, to: nil)
                        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1.0),
                           let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 4, clickCount: 1, pressure: 0.0) {
                            NSApp.activate(ignoringOtherApps: true)
                            window.makeKeyAndOrderFront(nil)
                            window.makeFirstResponder(loginWeb)
                            loginWeb.mouseDown(with: down)
                            loginWeb.mouseUp(with: up)
                        }
                        try? await Task.sleep(for: .milliseconds(800))
                        let snapCfg = WKSnapshotConfiguration()
                        snapCfg.rect = CGRect(x: 0, y: 0, width: 600, height: 220)
                        if let img = try? await loginWeb.takeSnapshot(configuration: snapCfg),
                           let tiff = img.tiffRepresentation,
                           let rep = NSBitmapImageRep(data: tiff),
                           let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: isolatedRoot.appendingPathComponent("qa_inline_menu.png"))
                        }
                        // Click the inline menu suggestion item!
                        let dropY = Double(listT + listH / 2)
                        let itemPt = NSPoint(x: Double(listL + listW / 2), y: flipped ? dropY : vh - dropY)
                        let itemWinPt = loginWeb.convert(itemPt, to: nil)
                        if let down2 = NSEvent.mouseEvent(with: .leftMouseDown, location: itemWinPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 5, clickCount: 1, pressure: 1.0),
                           let up2 = NSEvent.mouseEvent(with: .leftMouseUp, location: itemWinPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 6, clickCount: 1, pressure: 0.0) {
                            loginWeb.mouseDown(with: down2)
                            loginWeb.mouseUp(with: up2)
                        }
                        try? await Task.sleep(for: .milliseconds(900))
                        let inlineFillRes = await evalJSON(loginWeb, """
                          return {
                            emailVal: document.getElementById('email')?.value || '',
                            passVal: document.getElementById('password')?.value || ''
                          };
                        """)
                        fputs("[QA_BW_E2E DIAG] after_inline_click=\(inlineFillRes)\n", stderr)
                        check((inlineFillRes["emailVal"] as? String) == "synthetic-vault-user@example.test" &&
                              (inlineFillRes["passVal"] as? String) == "SyntheticVaultSecret#99",
                              "Bitwarden inline menu click fills email & password without opening popup")
                    }
                } else {
                    check(false, "Bitwarden inline autofill menu list renders with real height")
                }
            }
            ExtensionPopupHost.shared.close()
            try? await Task.sleep(for: .milliseconds(300))

            // Dynamic SPA form check: inject a brand-new login form dynamically (like Spacemail SPA)
            let spaRes = await evalJSON(loginWeb, """
              document.getElementById('email').value = '';
              document.getElementById('password').value = '';
              const dyn = document.createElement('form');
              dyn.id = 'spa-login';
              dyn.innerHTML = '<input id="mailbox" name="mailbox" type="email" autocomplete="username" placeholder="Mailbox" /><input id="spa-pass" name="password" type="password" autocomplete="current-password" />';
              document.body.appendChild(dyn);
              await new Promise(r => setTimeout(r, 800));
              const r = document.getElementById('mailbox').getBoundingClientRect();
              return { x: r.left + r.width / 2, y: r.top + r.height / 2, vh: window.innerHeight };
            """)
            if let sx = spaRes["x"] as? Double, let sy = spaRes["y"] as? Double, let vh = spaRes["vh"] as? Double {
                let pt = loginWeb.convert(NSPoint(x: sx, y: loginWeb.isFlipped ? sy : vh - sy), to: nil)
                if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 7, clickCount: 1, pressure: 1.0),
                   let u = NSEvent.mouseEvent(with: .leftMouseUp, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 8, clickCount: 1, pressure: 0.0) {
                    loginWeb.mouseDown(with: d)
                    loginWeb.mouseUp(with: u)
                }
                try? await Task.sleep(for: .milliseconds(900))
                _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
                ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
                try? await Task.sleep(for: .milliseconds(500))
                if let pvSpa = ExtensionPopupHost.shared.webView {
                    let spaDiag = await evalJSON(pvSpa, """
                      const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
                      if (!tabs[0]) return {};
                      const r = await chrome.scripting.executeScript({
                        target: { tabId: tabs[0].id },
                        func: async () => {
                          const ov = globalThis.bitwardenAutofillInit?.autofillOverlayContentService;
                          const mb = document.getElementById('mailbox');
                          if (mb && ov) { mb.focus(); await ov.triggerFormFieldFocusedAction(mb); await new Promise(x => setTimeout(x, 600)); }
                          const pos = await chrome.runtime.sendMessage({ command: "getAutofillInlineMenuPosition" });
                          return { formFieldsMapSize: ov?.formFieldElements?.size ?? 0, mostRecent: ov?.mostRecentlyFocusedField?.id ?? null, listHeight: pos?.list?.height ?? 0 };
                        }
                      });
                      return r[0]?.result || {};
                    """)
                    fputs("[QA_BW_E2E DIAG] spa_mailbox=\(spaDiag)\n", stderr)
                    let spaListH = spaDiag["listHeight"] as? Int ?? 0
                    let spaRecent = spaDiag["mostRecent"] as? String ?? ""
                    check(spaRecent == "mailbox" && spaListH >= 40,
                          "Dynamic SPA Mailbox field triggers Bitwarden inline menu (mostRecent=\(spaRecent), listHeight=\(spaListH))")
                }
                ExtensionPopupHost.shared.close()
            }

            let autofillDiag = await evalJSON(loginWeb, """
              const emailEl = document.getElementById('email');
              const passEl = document.getElementById('password');
              // Focus and click email field (like user focusing Mailbox in Spacemail)
              emailEl.focus();
              emailEl.dispatchEvent(new FocusEvent('focus', { bubbles: true }));
              emailEl.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
              emailEl.dispatchEvent(new MouseEvent('click', { bubbles: true }));
              await new Promise(r => setTimeout(r, 1500));

              const probe = document.createElement('span');
              probe.setAttribute('data-bwautofill', '');
              probe.className = 'com-bitwarden-browser-animated-fill';
              document.body.appendChild(probe);
              const autofillCssActive = getComputedStyle(probe).display === 'inline-block';
              probe.remove();

              // Detect any Bitwarden inline overlay / shadow hosts / iframes injected in DOM
              const allEls = Array.from(document.querySelectorAll('*'));
              const bwNodes = allEls.filter(el => {
                const tag = (el.tagName || '').toLowerCase();
                const id = (el.id || '').toLowerCase();
                const cls = typeof el.className === 'string' ? el.className.toLowerCase() : '';
                return tag.includes('bitwarden') || tag.includes('autofill') || id.includes('bitwarden') || cls.includes('bitwarden') || !!el.shadowRoot;
              }).map(el => ({
                tag: el.tagName,
                id: el.id || '',
                hasShadow: !!el.shadowRoot,
                shadowHTML: el.shadowRoot ? el.shadowRoot.innerHTML.slice(0, 300) : '',
                rect: (() => { const r = el.getBoundingClientRect(); return { w: Math.round(r.width), h: Math.round(r.height) }; })()
              }));
              const iframes = Array.from(document.querySelectorAll('iframe')).map(f => ({ src: f.src, w: Math.round(f.getBoundingClientRect().width), h: Math.round(f.getBoundingClientRect().height) }));

              return {
                url: location.href,
                autofillCssActive,
                emailVal: emailEl.value,
                passVal: passEl.value,
                bwNodesCount: bwNodes.length,
                bwNodes: bwNodes.slice(0, 6),
                iframes
              };
            """)
            fputs("[QA_BW_E2E DIAG] autofill_inline=\(autofillDiag)\n", stderr)

            // Also test Bitwarden popup -> active tab recognition & autofill button
            _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
            ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
            try? await Task.sleep(for: .seconds(2))
            if let pvFill = ExtensionPopupHost.shared.webView {
                let popupAutofill = await evalJSON(pvFill, """
                  const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
                  const fillBtns = Array.from(document.querySelectorAll('button')).filter(b => /autocompletar|autofill|fill/i.test(b.innerText || b.getAttribute('aria-label') || ''));
                  const itemBtn = fillBtns[0] || Array.from(document.querySelectorAll('button')).find(b => (b.innerText || '').includes('Synthetic QA Vault Item'));
                  let clicked = false;
                  if (itemBtn) { itemBtn.click(); clicked = true; }
                  await new Promise(r => setTimeout(r, 1200));
                  return {
                    tabsCount: tabs.length,
                    activeTabUrl: tabs[0] ? tabs[0].url : null,
                    fillBtnsCount: fillBtns.length,
                    clickedFill: clicked,
                    popupText: (document.body?.innerText || '').slice(0, 300)
                  };
                """)
                fputs("[QA_BW_E2E DIAG] popup_autofill=\(popupAutofill)\n", stderr)
                let afterFill = await evalJSON(loginWeb, """
                  return {
                    emailVal: document.getElementById('email')?.value || '',
                    passVal: document.getElementById('password')?.value || ''
                  };
                """)
                fputs("[QA_BW_E2E DIAG] after_popup_fill=\(afterFill)\n", stderr)
            }
            ExtensionPopupHost.shared.close()

            // 3c. Locked-vault inline icon click -> opens official Bitwarden popup for master password,
            //     unlocks cleanly, closes popup, and preserves unlocked inline autofill!
            if let bwCtx = WebExtensionHelper.shared.context(forExtensionID: bwId) {
                _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
                ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
                try? await Task.sleep(for: .milliseconds(900))
                if let pvLock = ExtensionPopupHost.shared.webView {
                    let lockState = await evalJSON(pvLock, """
                      const sleep = ms => new Promise(r => setTimeout(r, ms));
                      const settingsBtn = Array.from(document.querySelectorAll('a, button')).find(el => /settings|ajustes/i.test(el.innerText || el.getAttribute('aria-label') || ''));
                      if (settingsBtn) { settingsBtn.click(); await sleep(400); }
                      const lockBtn = Array.from(document.querySelectorAll('button, a')).find(el => /lock\\s*(vault|now)?|bloquear/i.test(el.innerText || el.getAttribute('aria-label') || ''));
                      if (lockBtn) { lockBtn.click(); await sleep(600); }
                      return { hash: location.hash, locked: location.hash.includes('/lock') };
                    """)
                    fputs("[QA_BW_E2E DIAG] manual_lock=\(lockState)\n", stderr)
                }
                ExtensionPopupHost.shared.close()
                try? await Task.sleep(for: .milliseconds(400))

                _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
                ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
                try? await Task.sleep(for: .milliseconds(600))
                if let pvCheckLock = ExtensionPopupHost.shared.webView {
                    let lockRes = await evalJSON(pvCheckLock, """
                      const sleep = ms => new Promise(r => setTimeout(r, ms));
                      if (!location.hash.includes('/lock')) {
                        try { await chrome.runtime.sendMessage({ command: "lockVault" }); } catch (_) {}
                        await sleep(700);
                      }
                      return { hash: location.hash, locked: location.hash.includes('/lock') };
                    """)
                    fputs("[QA_BW_E2E DIAG] verify_locked=\(lockRes)\n", stderr)
                    check((lockRes["locked"] as? Bool) == true, "Synthetic Bitwarden vault is locked before inline icon test")
                }
                ExtensionPopupHost.shared.close()
                try? await Task.sleep(for: .milliseconds(400))

                _ = await evalJSON(loginWeb, """
                  document.getElementById('email').value = '';
                  document.getElementById('password').value = '';
                  document.activeElement?.blur?.();
                  return { ok: true };
                """)
                try? await Task.sleep(for: .milliseconds(250))

                check(WebExtensionHelper.shared.qaPopupWindows.isEmpty, "No Bitwarden unlock popup window open before user gesture")

                if let rx = emailRect["x"] as? Double, let ry = emailRect["y"] as? Double, let vh = emailRect["vh"] as? Double {
                    let flipped = loginWeb.isFlipped
                    let viewPt = NSPoint(x: rx, y: flipped ? ry : vh - ry)
                    let winPt = loginWeb.convert(viewPt, to: nil)
                    if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 20, clickCount: 1, pressure: 1.0),
                       let u = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 21, clickCount: 1, pressure: 0.0) {
                        NSApp.activate(ignoringOtherApps: true)
                        window.makeKeyAndOrderFront(nil)
                        window.makeFirstResponder(loginWeb)
                        loginWeb.mouseDown(with: d)
                        loginWeb.mouseUp(with: u)
                    }
                }
                try? await Task.sleep(for: .milliseconds(900))
                check(WebExtensionHelper.shared.qaPopupWindows.isEmpty, "Focusing field with locked vault does NOT auto-open unlock popup without inline click")

                var btnRect: (l: Double, t: Double, w: Double, h: Double)?
                _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
                ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
                try? await Task.sleep(for: .milliseconds(500))
                if let pvMeasure = ExtensionPopupHost.shared.webView {
                    let posDiag = await evalJSON(pvMeasure, """
                      const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
                      if (!tabs[0]) return {};
                      const r = await chrome.scripting.executeScript({
                        target: { tabId: tabs[0].id },
                        func: async () => {
                          const pos = await chrome.runtime.sendMessage({ command: "getAutofillInlineMenuPosition" });
                          return { pos };
                        }
                      });
                      return r[0]?.result || {};
                    """)
                    fputs("[QA_BW_E2E DIAG] locked_inline_pos=\(posDiag)\n", stderr)
                    if let pos = posDiag["pos"] as? [String: Any],
                       let btn = pos["button"] as? [String: Any],
                       let l = (btn["left"] as? NSNumber)?.doubleValue,
                       let t = (btn["top"] as? NSNumber)?.doubleValue,
                       let w = (btn["width"] as? NSNumber)?.doubleValue,
                       let h = (btn["height"] as? NSNumber)?.doubleValue,
                       w > 0, h > 0 {
                        btnRect = (l, t, w, h)
                    }
                }
                ExtensionPopupHost.shared.close()
                try? await Task.sleep(for: .milliseconds(300))

                if let btnRect, let vh = emailRect["vh"] as? Double {
                    if let rx = emailRect["x"] as? Double, let ry = emailRect["y"] as? Double {
                        let flipped = loginWeb.isFlipped
                        let viewPt = NSPoint(x: rx, y: flipped ? ry : vh - ry)
                        let winPt = loginWeb.convert(viewPt, to: nil)
                        if let d = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 22, clickCount: 1, pressure: 1.0),
                           let u = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 23, clickCount: 1, pressure: 0.0) {
                            NSApp.activate(ignoringOtherApps: true)
                            window.makeKeyAndOrderFront(nil)
                            window.makeFirstResponder(loginWeb)
                            loginWeb.mouseDown(with: d)
                            loginWeb.mouseUp(with: u)
                        }
                        try? await Task.sleep(for: .milliseconds(600))
                    }
                    let bx = btnRect.l + btnRect.w / 2.0
                    let by = btnRect.t + btnRect.h / 2.0
                    let bViewPt = NSPoint(x: bx, y: loginWeb.isFlipped ? by : vh - by)
                    let bWinPt = loginWeb.convert(bViewPt, to: nil)
                    if let bd = NSEvent.mouseEvent(with: .leftMouseDown, location: bWinPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 24, clickCount: 1, pressure: 1.0),
                       let bu = NSEvent.mouseEvent(with: .leftMouseUp, location: bWinPt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.04, windowNumber: window.windowNumber, context: nil, eventNumber: 25, clickCount: 1, pressure: 0.0) {
                        loginWeb.mouseDown(with: bd)
                        loginWeb.mouseUp(with: bu)
                    }

                    var openedWin: ExtensionPopupWindowController?
                    for _ in 0..<25 {
                        if let win = WebExtensionHelper.shared.qaPopupWindows.first {
                            openedWin = win
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                    check(openedWin != nil && openedWin?.windowType(for: bwCtx) == .popup,
                          "Clicking locked inline icon opens official Bitwarden popup window (.popup)")
                    if let openedWin {
                        for _ in 0..<25 {
                            if !openedWin.webView.isLoading, openedWin.webView.url?.scheme == "webkit-extension" {
                                break
                            }
                            try? await Task.sleep(for: .milliseconds(150))
                        }
                        try? await Task.sleep(for: .milliseconds(900))
                        let unlockDiag = await evalJSON(openedWin.webView, """
                          const sleep = ms => new Promise(r => setTimeout(r, ms));
                          const passEl = document.querySelector('input[type="password"]');
                          const hashBefore = location.hash;
                          let unlocked = false;
                          if (passEl) {
                            passEl.focus();
                            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(passEl, "SyntheticTestPass#2026!");
                            passEl.dispatchEvent(new Event('input', { bubbles: true }));
                            passEl.dispatchEvent(new Event('change', { bubbles: true }));
                            await sleep(200);
                            document.querySelector('button[type="submit"]')?.click();
                            unlocked = true;
                          }
                          return { hashBefore, hasPasswordPrompt: !!passEl, unlocked };
                        """)
                        fputs("[QA_BW_E2E DIAG] locked_inline_popup=\(unlockDiag)\n", stderr)
                        check((unlockDiag["hasPasswordPrompt"] as? Bool) == true &&
                              (unlockDiag["hashBefore"] as? String ?? "").contains("/lock"),
                              "Official Bitwarden popup presents master password unlock prompt")
                        for _ in 0..<30 {
                            if WebExtensionHelper.shared.qaPopupWindows.isEmpty { break }
                            try? await Task.sleep(for: .milliseconds(200))
                        }
                        check(WebExtensionHelper.shared.qaPopupWindows.isEmpty,
                              "Official Bitwarden popup closes cleanly after unlocking")
                        try? await Task.sleep(for: .milliseconds(900))
                        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: extTab, relativeTo: anchor, of: rootView)
                        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
                        try? await Task.sleep(for: .milliseconds(800))
                        if let pvUnlocked = ExtensionPopupHost.shared.webView {
                            let postUnlock = await evalJSON(pvUnlocked, """
                              return { hash: location.hash, hasItem: (document.body?.innerText || '').includes('Synthetic QA Vault Item') };
                            """)
                            fputs("[QA_BW_E2E DIAG] after_inline_unlock=\(postUnlock)\n", stderr)
                            check((postUnlock["hasItem"] as? Bool) == true, "Vault unlocked and items accessible after inline unlock")
                        }
                        ExtensionPopupHost.shared.close()
                    }
                } else {
                    check(false, "Bitwarden inline icon button coordinates measured while locked")
                }
            }
        }

        // 4. Simulated extension restart (disable -> enable -> reopen popup) preserving storage & unlocked/locked UI
        ExtensionPopupHost.shared.close()
        try? await Task.sleep(for: .milliseconds(400))
        try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: false)
        try? await Task.sleep(for: .milliseconds(400))
        try? WebExtensionHelper.shared.setExtensionEnabled(id: bwId, enabled: true)
        try? await Task.sleep(for: .seconds(1))
        _ = WebExtensionHelper.shared.presentPopup(forExtensionID: bwId, in: nil, relativeTo: anchor, of: rootView)
        ExtensionPopupHost.shared.popover?.behavior = .applicationDefined
        try? await Task.sleep(for: .seconds(3))
        if let pv4 = ExtensionPopupHost.shared.webView {
            let restart = await evalJSON(pv4, """
              return {
                hash: location.hash,
                bodyLen: (document.body?.innerText || '').length,
                hasVaultOrLock: location.hash.includes('/lock') || location.hash.includes('/tabs/') || location.hash.includes('/vault'),
                text: (document.body?.innerText || '').slice(0, 220)
              };
            """)
            fputs("[QA_BW_E2E DIAG] restart=\(restart)\n", stderr)
            let restartOk = ((restart["bodyLen"] as? Int) ?? 0) > 10 && ((restart["hasVaultOrLock"] as? Bool) == true)
            check(restartOk, "Bitwarden popup after restart is NOT blank and reaches vault/lock (hash=\(restart["hash"] ?? ""))")
        } else {
            check(false, "Popup webView after restart exists")
        }
    }
}
#endif
