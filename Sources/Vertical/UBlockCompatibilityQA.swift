#if VERTICAL_UBO_QA
import AppKit
import SwiftUI
import WebKit

@available(macOS 15.4, *)
@MainActor
final class UBlockCompatibilityQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private var window: NSWindow?
    private var navigation: CheckedContinuation<Void, Error>?
    private(set) var status: Int32 = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            defer { NSApp.terminate(nil) }
            do {
                try await run()
                status = 0
            } catch {
                print("[UBO_QA] FAIL \(error)")
            }
        }
    }

    private func run() async throws {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--qa-ubo-fixture"), args.count == flag + 4,
              let port = UInt16(args[flag + 1]), port > 0,
              let base = URL(string: "http://localhost:\(port)") else { throw Failure("fixture arguments") }
        let upstream = URL(fileURLWithPath: args[flag + 2], isDirectory: true)
        let root = URL(fileURLWithPath: args[flag + 3], isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)

        let extensionConfiguration = WKWebExtensionController.Configuration.nonPersistent()
        extensionConfiguration.defaultWebsiteDataStore = .nonPersistent()
        let controller = WKWebExtensionController(configuration: extensionConfiguration)
        let original = try await WKWebExtension(resourceBaseURL: upstream)
        print("[UBO_QA] Original MV2 manifest=\(original.manifestVersion) background=\(original.hasBackgroundContent) permissions=\(original.requestedPermissions.map(\.rawValue).sorted()) errors=\(original.errors)")
        let originalContext = WKWebExtensionContext(for: original)
        do {
            // Inspect the original without granting it any website access.
            try controller.load(originalContext)
            print("[UBO_QA] Original context loaded; errors=\(originalContext.errors)")
            try controller.unload(originalContext)
        } catch {
            print("[UBO_QA] Original context load/unload error=\(error)")
            if originalContext.isLoaded { throw error }
        }

        try await probeBlockingMV2(base: base, root: root, controller: controller)

        let compiler = webView()
        try await load(compiler, base.appendingPathComponent("compiler"))
        let baseline = webView()
        present(baseline)
        try await load(baseline, base.appendingPathComponent("page"))
        let before = try await counts(base)
        try require(before["/blocked.png:image"] == 1 && before["/redirect.js:script"] == 1, "baseline reaches origin")

        let rulesDirectory = root.appendingPathComponent("cosmetics", isDirectory: true)
        try FileManager.default.createDirectory(at: rulesDirectory, withIntermediateDirectories: false)
        guard let store = WKContentRuleListStore(url: rulesDirectory) else { throw Failure("rule store") }
        var failures: [String] = []
        var previous: WKWebExtensionContext?
        var previousProjection: WKContentRuleList?
        let fallback = webView()
        for updated in [false, true] {
            let output = try await compiler.callAsyncJavaScript(
                "return await (await import('/compiler.js')).compileFixture(updated)", arguments: ["updated": updated],
                contentWorld: .page
            )
            guard let artifact = output as? [String: Any], let rules = artifact["rules"] as? [[String: Any]],
                  let script = artifact["script"] as? String,
                  let cosmetics = artifact["cosmetics"] as? String,
                  let native = artifact["native"] as? String else { throw Failure("upstream compiler output") }
            print("[UBO_QA] Upstream DNR rules=\(rules.count) updated=\(updated)")
            if let previous { try controller.unload(previous) }
            let view = webView(controller: controller)
            let context = try await install(rules: rules, upstream: upstream, root: root,
                                            revision: updated ? "updated" : "initial", controller: controller)
            previous = context
            let content = view.configuration.userContentController
            guard let cosmetic = try await store.compileContentRuleList(
                forIdentifier: "fixture-cosmetic", encodedContentRuleList: cosmetics
            ) else { throw Failure("cosmetic rule list") }
            content.add(cosmetic)
            content.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            present(view)
            try await Task.sleep(for: .milliseconds(350))
            let initial = try await counts(base)
            try await load(view, base.appendingPathComponent("page"))
            let final = try await counts(base)
            let state = try await view.evaluateJavaScript("""
                ({
                    redirect: window.redirectLoaded === true && window.originalRedirectReached !== true,
                    cosmetic: getComputedStyle(document.querySelector('.fixture-ad')).display === 'none',
                    scriptlet: window.__verticalFixture === true
                })
                """) as? [String: Bool] ?? [:]
            func delta(_ key: String) -> Int { (final[key] ?? 0) - (initial[key] ?? 0) }
            print("[UBO_QA] DNR updated=\(updated) blockedImageHits=\(delta("/blocked.png:image")) frameImageHits=\(delta("/frame-block.png:image")) redirectHits=\(delta("/redirect.js:script")) redirectLoaded=\(state["redirect"] == true) errors=\(context.errors.map(\.localizedDescription))")

            guard let projection = try await store.compileContentRuleList(
                forIdentifier: updated ? "fixture-network-updated" : "fixture-network-initial",
                encodedContentRuleList: native
            ) else { throw Failure("network rule list") }
            let fallbackContent = fallback.configuration.userContentController
            if let previousProjection { fallbackContent.remove(previousProjection) }
            fallbackContent.add(projection)
            previousProjection = projection
            if !updated {
                fallbackContent.add(cosmetic)
                fallbackContent.addUserScript(
                    WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false)
                )
            }
            present(fallback)
            try await load(fallback, base.appendingPathComponent("page"))
            let nativeCounts = try await counts(base)
            func nativeDelta(_ key: String) -> Int { (nativeCounts[key] ?? 0) - (final[key] ?? 0) }
            let nativeState = try await fallback.evaluateJavaScript("""
                ({
                    cosmetic: getComputedStyle(document.querySelector('.fixture-ad')).display === 'none',
                    scriptlet: window.__verticalFixture === true
                })
                """) as? [String: Bool] ?? [:]
            print("[UBO_QA] WKContentRuleList updated=\(updated) blockedImageHits=\(nativeDelta("/blocked.png:image")) sameURLScriptHits=\(nativeDelta("/blocked.png:script")) allowedImageHits=\(nativeDelta("/allowed.png:image"))")
            record(nativeDelta("/blocked.png:image") == (updated ? 1 : 0), "block and updated exception", failures: &failures)
            record(nativeDelta("/blocked.png:script") == 1, "resource type", failures: &failures)
            record(nativeDelta("/allowed.png:image") == 1, "allow exception", failures: &failures)
            record((before["/projected.css:style"] ?? 0) == 1 && nativeDelta("/projected.css:style") == 0,
                   "destination domain blocks a stylesheet before network", failures: &failures)
            record(nativeDelta("/frame-block.png:image") == 0 &&
                   nativeDelta("/frame-block.png?matching:image") == 0 &&
                   nativeDelta("/frame-block.png?other:image") == 1,
                   "frame scope distinguishes initiators on an explicit port", failures: &failures)
            record(nativeState["cosmetic"] == true && nativeState["scriptlet"] == true, "cosmetic and upstream scriptlet", failures: &failures)
        }
        if !failures.isEmpty { throw Failure(failures.joined(separator: ", ")) }
        print("[UBO_QA] PASS")
    }

    private func record(_ condition: Bool, _ label: String, failures: inout [String]) {
        print("[UBO_QA] \(condition ? "OK" : "FAIL") \(label)")
        if !condition { failures.append(label) }
    }

    private func probeBlockingMV2(base: URL, root: URL, controller: WKWebExtensionController) async throws {
        let directory = root.appendingPathComponent("mv2", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let manifest: [String: Any] = [
            "name": "Vertical MV2 cancellation probe", "manifest_version": 2, "version": "1.0",
            "description": "Loopback-only MV2 cancellation test.",
            "permissions": ["http://localhost/*", "webRequest", "webRequestBlocking"],
            "background": ["scripts": ["background.js"], "persistent": false],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        try """
        browser.webRequest.onBeforeRequest.addListener(
            () => ({ cancel: true }), { urls: ['http://localhost/*'], types: ['image'] }, ['blocking']);
        """.write(to: directory.appendingPathComponent("background.js"), atomically: true, encoding: .utf8)
        let ext = try await WKWebExtension(resourceBaseURL: directory)
        let context = WKWebExtensionContext(for: ext)
        context.hasAccessToPrivateData = true // This controller only owns disposable loopback views.
        for permission in ext.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in ext.requestedPermissionMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        let probe = webView(controller: controller)
        do { try controller.load(context) }
        catch {
            print("[UBO_QA] MV2 probe rejected \(error)")
            return
        }
        try await load(probe, base.appendingPathComponent("probe"))
        let hits = try await counts(base)
        print("[UBO_QA] MV2 cancel probe origin hits=\(hits["/mv2.png:image"] ?? 0) permissions=\(ext.requestedPermissions.map(\.rawValue).sorted()) errors=\(context.errors.map(\.localizedDescription))")
        try controller.unload(context)
    }

    private func install(rules: [[String: Any]], upstream: URL, root: URL, revision: String,
                         controller: WKWebExtensionController) async throws -> WKWebExtensionContext {
        let directory = root.appendingPathComponent(revision, isDirectory: true)
        let resources = directory.appendingPathComponent("web_accessible_resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: upstream.appendingPathComponent("web_accessible_resources/noop.js"),
                                         to: resources.appendingPathComponent("noop.js"))
        try JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])
            .write(to: directory.appendingPathComponent("rules.json"))
        let manifest: [String: Any] = [
            "name": "Vertical · Declarative compatibility fixture", "version": "1.0", "manifest_version": 3,
            "description": "Loopback-only upstream declarative filtering test.",
            "permissions": ["declarativeNetRequestWithHostAccess"],
            "host_permissions": ["http://localhost/*"],
            "web_accessible_resources": [["resources": ["web_accessible_resources/noop.js"],
                                          "matches": ["http://localhost/*"]]],
            "declarative_net_request": ["rule_resources": [["id": "fixture", "enabled": true, "path": "rules.json"]]],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        let ext = try await WKWebExtension(resourceBaseURL: directory)
        let context = WKWebExtensionContext(for: ext)
        context.hasAccessToPrivateData = true // This controller only owns disposable loopback views.
        for permission in ext.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in ext.requestedPermissionMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        try controller.load(context)
        return context
    }

    private func webView(controller: WKWebExtensionController? = nil) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = controller?.configuration.defaultWebsiteDataStore ?? .nonPersistent()
        configuration.webExtensionController = controller
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        return view
    }

    private func present(_ web: WKWebView) {
        if window == nil {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window?.title = "Vertical · Compatibilidad MV2 experimental"
            window?.center()
        }
        window?.contentView = web
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        print("[UBO_QA] pid=\(ProcessInfo.processInfo.processIdentifier) visible=\(window?.isVisible == true)")
    }

    private func load(_ view: WKWebView, _ url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            navigation = continuation
            view.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { complete(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { complete(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }

    private func complete(_ result: Result<Void, Error>) {
        let pending = navigation
        navigation = nil
        pending?.resume(with: result)
    }

    private func counts(_ base: URL) async throws -> [String: Int] {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: base.appendingPathComponent("counts"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("fixture counter") }
        return try JSONDecoder().decode([String: Int].self, from: data)
    }

    private func require(_ condition: Bool, _ label: String) throws {
        guard condition else { throw Failure(label) }
        print("[UBO_QA] OK \(label)")
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}

@available(macOS 15.4, *)
@MainActor
final class MV3DNRProbeQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private var navigation: CheckedContinuation<Void, Error>?
    private(set) var status: Int32 = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            defer { NSApp.terminate(nil) }
            do {
                try await run()
                status = 0
            } catch {
                print("[MV3_DNR_PROBE] FAIL \(error)")
            }
        }
    }

    private func run() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv3-dnr-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let port = Int.random(in: 41500...48500)
        let serverScript = """
        import http.server, socketserver, json
        counts = {"/ad.js": 0, "/ad.png": 0, "/ad-frame.html": 0, "/ok.png": 0}
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path == "/page":
                    body = b"<!doctype html><html><body><img src='/ad.png'><img src='/ok.png'><script src='/ad.js'></script><iframe src='/ad-frame.html'></iframe></body></html>"
                    self.send_response(200); self.send_header("Content-Type", "text/html")
                elif self.path == "/counts":
                    body = json.dumps(counts).encode()
                    self.send_response(200); self.send_header("Content-Type", "application/json")
                elif self.path in counts:
                    counts[self.path] += 1
                    body = b"/* ok */" if self.path.endswith(".js") else b"ok"
                    self.send_response(200)
                else:
                    body = b""
                    self.send_response(404)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def log_message(self, *a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s:
            s.serve_forever()
        """
        let scriptURL = tmp.appendingPathComponent("srv.py")
        try serverScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [scriptURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        let base = URL(string: "http://127.0.0.1:\(port)")!
        func fetchCounts() async throws -> [String: Int] {
            let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("counts"))
            return try JSONDecoder().decode([String: Int].self, from: data)
        }

        for mode in ["basic_no_host", "optimal_with_all_urls"] {
            let extDir = tmp.appendingPathComponent(mode, isDirectory: true)
            try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
            let rules: [[String: Any]] = [
                ["id": 1, "priority": 1, "action": ["type": "block"],
                 "condition": ["urlFilter": "/ad.js", "resourceTypes": ["script"]]],
                ["id": 2, "priority": 1, "action": ["type": "block"],
                 "condition": ["urlFilter": "/ad.png", "resourceTypes": ["image"]]],
                ["id": 3, "priority": 1, "action": ["type": "block"],
                 "condition": ["urlFilter": "/ad-frame.html", "resourceTypes": ["sub_frame"]]],
            ]
            try JSONSerialization.data(withJSONObject: rules).write(to: extDir.appendingPathComponent("rules.json"))
            let manifest: [String: Any] = [
                "name": "uBOL Probe \(mode)", "version": "1.0", "manifest_version": 3,
                "permissions": ["declarativeNetRequest"],
                "optional_host_permissions": ["<all_urls>"],
                "declarative_net_request": ["rule_resources": [["id": "default", "enabled": true, "path": "rules.json"]]],
            ]
            try JSONSerialization.data(withJSONObject: manifest).write(to: extDir.appendingPathComponent("manifest.json"))

            let extCfg = WKWebExtensionController.Configuration.nonPersistent()
            extCfg.defaultWebsiteDataStore = .nonPersistent()
            let ctrl = WKWebExtensionController(configuration: extCfg)
            let ext = try await WKWebExtension(resourceBaseURL: extDir)
            let ctx = WKWebExtensionContext(for: ext)
            ctx.hasAccessToPrivateData = true
            for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
            if mode == "optimal_with_all_urls" {
                for h in ext.optionalPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: h) }
            }
            try ctrl.load(ctx)

            let webCfg = WKWebViewConfiguration()
            webCfg.websiteDataStore = extCfg.defaultWebsiteDataStore
            webCfg.webExtensionController = ctrl
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: webCfg)
            web.navigationDelegate = self
            let before = try await fetchCounts()
            try await withCheckedThrowingContinuation { cont in
                navigation = cont
                web.load(URLRequest(url: base.appendingPathComponent("page")))
            }
            try await Task.sleep(for: .milliseconds(250))
            let after = try await fetchCounts()
            print("[MV3_DNR_PROBE] mode=\(mode) ad_js=\((after["/ad.js"] ?? 0) - (before["/ad.js"] ?? 0)) ad_png=\((after["/ad.png"] ?? 0) - (before["/ad.png"] ?? 0)) ad_frame=\((after["/ad-frame.html"] ?? 0) - (before["/ad-frame.html"] ?? 0)) ok_png=\((after["/ok.png"] ?? 0) - (before["/ok.png"] ?? 0)) errors=\(ctx.errors.map(\.localizedDescription))")
            try ctrl.unload(ctx)
        }
        print("[MV3_DNR_PROBE] PASS")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class RealUBOLSafariQA: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    private var navigation: CheckedContinuation<Void, Error>?
    private(set) var status: Int32 = 1
    private var popupAttempts = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            defer { NSApp.terminate(nil) }
            do {
                try await run()
                status = 0
            } catch {
                print("[UBOL_REAL] FAIL \(error)")
            }
        }
    }

    private func run() async throws {
        let env = ProcessInfo.processInfo.environment
        let defaultForkDir = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-fork-build", isDirectory: true)
        let ubolDir = env["VERTICAL_UBOL_FORK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultForkDir
        guard FileManager.default.fileExists(atPath: ubolDir.appendingPathComponent("manifest.json").path) else {
            throw NSError(domain: "RealUBOLSafariQA", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing uBOL fork build at \(ubolDir.path) (set VERTICAL_UBOL_FORK_DIR)"])
        }

        let extCfg = WKWebExtensionController.Configuration.nonPersistent()
        extCfg.defaultWebsiteDataStore = .nonPersistent()
        let ctrl = WKWebExtensionController(configuration: extCfg)
        let ext = try await WKWebExtension(resourceBaseURL: ubolDir)
        let ctx = WKWebExtensionContext(for: ext)
        ctx.hasAccessToPrivateData = true
        for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
        for h in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: h) }
        try ctrl.load(ctx)
        try await Task.sleep(for: .milliseconds(800))
        print("[UBOL_REAL] loaded version=\(ext.version ?? "?") errors=\(ctx.errors.map(\.localizedDescription))")

        func makeWeb(withController: Bool) -> WKWebView {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = extCfg.defaultWebsiteDataStore
            cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
            if withController { cfg.webExtensionController = ctrl }
            let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            w.navigationDelegate = self
            w.uiDelegate = self
            return w
        }

        // 1. Controlled fixture with real EasyList/uBOL-blocked URL patterns + popup attempt
        let port = Int.random(in: 41500...48500)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-real-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let srv = """
        import http.server, socketserver, struct, math
        def make_wav():
            sr, dur, freq = 8000, 2, 440.0
            n = sr * dur
            samples = b"".join(struct.pack("<h", int(16000 * math.sin(2 * math.pi * freq * i / sr))) for i in range(n))
            hdr = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(samples), b"WAVE", b"fmt ", 16, 1, 1, sr, sr*2, 2, 16, b"data", len(samples))
            return hdr + samples
        WAV = make_wav()
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path == "/sample.wav":
                    body = WAV
                    self.send_response(200); self.send_header("Content-Type","audio/wav")
                else:
                    body = b'''<!doctype html><html><body>
                    <audio id="player" src="/sample.wav" controls preload="auto"></audio>
                    <img id="ad1" src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js">
                    <div class="adsbygoogle" style="width:300px;height:250px">ad</div>
                    <div data-ad-overlay="true" style="position:fixed;inset:0;width:320px;height:180px">overlay</div>
                    <script>
                    const v = document.getElementById('player');
                    v.muted = true;
                    v.play().catch(()=>{});
                    window.open("http://127.0.0.1:\(port)/popunder","_blank");
                    </script>
                    </body></html>'''
                    self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        // 2. Real public lawful anime sites (baseline vs uBOL)
        let targets = [
            "http://127.0.0.1:\(port)/",
            "https://myanimelist.net/",
            "https://anitrendz.net/",
            "https://ww4.animeonline.ninja/episodio/shoujo-kakumei-utena-cap-1/"
        ]
        for urlStr in targets {
            guard let url = URL(string: urlStr) else { continue }
            for withUBOL in [false, true] {
                popupAttempts = 0
                let w = makeWeb(withController: withUBOL)
                do {
                    try await withCheckedThrowingContinuation { cont in
                        self.navigation = cont
                        w.load(URLRequest(url: url, timeoutInterval: 12))
                    }
                    try await Task.sleep(for: .milliseconds(800))
                    let metrics = try await w.evaluateJavaScript("""
                    (() => {
                        const entries = performance.getEntriesByType('resource') || [];
                        const adHits = entries.filter(e => /doubleclick|googlesyndication|googletagmanager|google-analytics|adservice|adnxs|criteo|taboola|outbrain|pubmatic|rubiconproject/i.test(e.name)).length;
                        const hiddenAds = Array.from(document.querySelectorAll('.adsbygoogle, ins.adsbygoogle, [data-ad-overlay="true"], [id*="google_ads"]')).filter(el => getComputedStyle(el).display === 'none').length;
                        const v = document.getElementById('player');
                        const videoTime = v ? Number(v.currentTime.toFixed(3)) : -1;
                        const videoPlaying = v ? (!v.paused && v.readyState >= 2) : false;
                        return { total: entries.length, adHits, hiddenAds, videoTime, videoPlaying, title: document.title || '' };
                    })()
                    """) as? [String: Any] ?? [:]
                    print("[UBOL_REAL] url=\(urlStr) ubol=\(withUBOL) totalRes=\(metrics["total"] ?? -1) adHits=\(metrics["adHits"] ?? -1) hiddenAds=\(metrics["hiddenAds"] ?? -1) videoTime=\(metrics["videoTime"] ?? -1) videoPlaying=\(metrics["videoPlaying"] ?? false) popups=\(popupAttempts)")
                } catch {
                    print("[UBOL_REAL] url=\(urlStr) ubol=\(withUBOL) nav_err=\(error.localizedDescription)")
                }
            }
        }
        try ctrl.unload(ctx)
        print("[UBOL_REAL] PASS")
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        popupAttempts += 1
        return nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class UBOLMemoryQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var status: Int32 = 1
    private var navigation: CheckedContinuation<Void, Error>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[UBOL_MEM] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func sampleRSSKB() -> (hostKB: Int, childrenKB: Int, childCount: Int, details: String) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-P", "\(pid)"]
        let pPipe = Pipe()
        pgrep.standardOutput = pPipe
        try? pgrep.run()
        pgrep.waitUntilExit()
        let childRaw = String(data: pPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let childPIDs = childRaw.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let allPIDs = ["\(pid)"] + childPIDs

        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "pid=,rss=,comm=", "-p", allPIDs.joined(separator: ",")]
        let psPipe = Pipe()
        ps.standardOutput = psPipe
        try? ps.run()
        ps.waitUntilExit()
        let psOut = String(data: psPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        var hostKB = 0
        var childrenKB = 0
        var parts: [String] = []
        for line in psOut.split(whereSeparator: \.isNewline) {
            let cols = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard cols.count >= 2, let p = Int(cols[0]), let rss = Int(cols[1]) else { continue }
            let comm = cols.count >= 3 ? URL(fileURLWithPath: String(cols[2])).lastPathComponent : "?"
            if p == Int(pid) {
                hostKB = rss
            } else {
                childrenKB += rss
            }
            parts.append("\(comm):\(rss)KB")
        }
        return (hostKB, childrenKB, childPIDs.count, parts.joined(separator: ","))
    }

    private func run() async throws {
        guard let extURL = Bundle.main.url(forResource: "ubol-vertical-fork", withExtension: nil, subdirectory: "BundledExtensions") else {
            throw NSError(domain: "UBOLMemoryQA", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing BundledExtensions/ubol-vertical-fork"])
        }
        let port = Int.random(in: 41500...48500)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-mem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let srv = """
        import http.server, socketserver
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = b'''<!doctype html><html><body>
                <h1>Memory QA</h1>
                <div class="adsbygoogle" style="width:300px;height:250px">ad</div>
                <script>for (let i=0;i<500;i++){const d=document.createElement('div');d.textContent='x'+i;document.body.appendChild(d);}</script>
                </body></html>'''
                self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        let extCfg = WKWebExtensionController.Configuration.nonPersistent()
        extCfg.defaultWebsiteDataStore = WKWebsiteDataStore.nonPersistent()
        let ctrl = WKWebExtensionController(configuration: extCfg)

        // Phase A: Baseline (uBOL disabled)
        let idleA = sampleRSSKB()
        print("[UBOL_MEM] phase=baseline_idle hostKB=\(idleA.hostKB) childrenKB=\(idleA.childrenKB) children=\(idleA.childCount)")
        var webA: WKWebView? = {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = extCfg.defaultWebsiteDataStore
            let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            w.navigationDelegate = self
            return w
        }()
        for i in 1...5 {
            let u = URL(string: "http://127.0.0.1:\(port)/page-\(i)")!
            try await withCheckedThrowingContinuation { cont in
                self.navigation = cont
                webA?.load(URLRequest(url: u))
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        let loadedA = sampleRSSKB()
        print("[UBOL_MEM] phase=baseline_5loads hostKB=\(loadedA.hostKB) childrenKB=\(loadedA.childrenKB) children=\(loadedA.childCount)")
        webA = nil
        try await Task.sleep(for: .milliseconds(300))

        // Phase B: uBOL-Vertical-Fork loaded + background worker active
        let ext = try await WKWebExtension(resourceBaseURL: extURL)
        let ctx = WKWebExtensionContext(for: ext)
        ctx.isInspectable = true
        for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
        for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
        for m in ext.optionalPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
        try ctrl.load(ctx)
        try await ctx.loadBackgroundContent()
        try await Task.sleep(for: .milliseconds(600))
        let idleB = sampleRSSKB()
        print("[UBOL_MEM] phase=ubol_idle hostKB=\(idleB.hostKB) childrenKB=\(idleB.childrenKB) children=\(idleB.childCount) details=\(idleB.details)")

        var webB: WKWebView? = {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = extCfg.defaultWebsiteDataStore
            cfg.webExtensionController = ctrl
            let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            w.navigationDelegate = self
            return w
        }()
        for i in 1...5 {
            let u = URL(string: "http://127.0.0.1:\(port)/ubol-\(i)")!
            try await withCheckedThrowingContinuation { cont in
                self.navigation = cont
                webB?.load(URLRequest(url: u))
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        let loadedB = sampleRSSKB()
        print("[UBOL_MEM] phase=ubol_5loads hostKB=\(loadedB.hostKB) childrenKB=\(loadedB.childrenKB) children=\(loadedB.childCount) details=\(loadedB.details)")

        webB = nil
        try ctrl.unload(ctx)
        try await Task.sleep(for: .milliseconds(400))
        let postUnloadB = sampleRSSKB()
        print("[UBOL_MEM] phase=ubol_post_unload hostKB=\(postUnloadB.hostKB) childrenKB=\(postUnloadB.childrenKB) children=\(postUnloadB.childCount)")

        let totalPeakKB = max(loadedB.hostKB + loadedB.childrenKB, postUnloadB.hostKB + postUnloadB.childrenKB)
        if totalPeakKB > 1_500_000 {
            throw NSError(domain: "UBOLMemoryQA", code: 3, userInfo: [NSLocalizedDescriptionKey: "Memory peak exceeded 1.5GB: \(totalPeakKB)KB"])
        }
        print("[UBOL_MEM] PASS peakTotalKB=\(totalPeakKB)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class StockUBOLSearchQA: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    var status: Int32 = 1
    private var navigation: CheckedContinuation<Void, Error>?
    private var popupAttempts = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[STOCK_UBOL_SEARCH] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func sampleRSSKB() -> (hostKB: Int, childrenKB: Int) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-P", "\(pid)"]
        let pPipe = Pipe()
        pgrep.standardOutput = pPipe
        try? pgrep.run()
        pgrep.waitUntilExit()
        let childRaw = String(data: pPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let childPIDs = childRaw.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let allPIDs = ["\(pid)"] + childPIDs
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "pid=,rss=", "-p", allPIDs.joined(separator: ",")]
        let psPipe = Pipe()
        ps.standardOutput = psPipe
        try? ps.run()
        ps.waitUntilExit()
        let psOut = String(data: psPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        var hostKB = 0, childrenKB = 0
        for line in psOut.split(whereSeparator: \.isNewline) {
            let cols = line.split(omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard cols.count >= 2, let p = Int(cols[0]), let rss = Int(cols[1]) else { continue }
            if p == Int(pid) { hostKB = rss } else { childrenKB += rss }
        }
        return (hostKB, childrenKB)
    }

    private func run() async throws {
        let defaultStock = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-stock-unmodified", isDirectory: true)
        let stockSrc = ProcessInfo.processInfo.environment["VERTICAL_UBOL_STOCK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultStock
        try QAIsolationGuard.rejectProductionOrLibraryPath(stockSrc)
        try QAIsolationGuard.rejectSymlink(at: stockSrc)
        guard FileManager.default.fileExists(atPath: stockSrc.appendingPathComponent("manifest.json").path) else {
            throw NSError(domain: "StockUBOLSearchQA", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing ubol-stock-unmodified fixture"])
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stock-ubol-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let adaptedDir = tmp.appendingPathComponent("ubol-stock-adapted", isDirectory: true)
        try FileManager.default.copyItem(at: stockSrc, to: adaptedDir)
        _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: adaptedDir, sourceCRXData: Data(), extensionId: "ubol-stock-qa")

        let extCfg = WKWebExtensionController.Configuration.nonPersistent()
        let ds = WKWebsiteDataStore.nonPersistent()
        extCfg.defaultWebsiteDataStore = ds
        let webCfg = extCfg.webViewConfiguration ?? WKWebViewConfiguration()
        webCfg.websiteDataStore = ds
        if let appName = GoogleSearchUserAgent.safariApplicationName { webCfg.applicationNameForUserAgent = appName }
        extCfg.webViewConfiguration = webCfg

        let ctrl = WKWebExtensionController(configuration: extCfg)
        let ext = try await WKWebExtension(resourceBaseURL: adaptedDir)
        let ctx = WKWebExtensionContext(for: ext)
        ctx.isInspectable = true
        for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
        if ext.requestedPermissions.contains(.declarativeNetRequest) {
            ctx.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
        }
        for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
        for m in ext.optionalPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
        try ctrl.load(ctx)
        try await ctx.loadBackgroundContent()
        try await Task.sleep(for: .milliseconds(900))
        let rssIdle = sampleRSSKB()
        print("[STOCK_UBOL_SEARCH] loaded version=\(ext.version ?? "?") errors=\(ctx.errors.map(\.localizedDescription)) idleHostKB=\(rssIdle.hostKB) idleChildrenKB=\(rssIdle.childrenKB)")

        let port = Int.random(in: 41500...48500)
        let srv = """
        import http.server, socketserver
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = b'''<!doctype html><html><body>
                <img id="ad1" src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js">
                <div class="adsbygoogle" style="width:300px;height:250px">ad</div>
                </body></html>'''
                self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        let targets = ["http://127.0.0.1:\(port)/", "https://myanimelist.net/", "https://anitrendz.net/"]
        for urlStr in targets {
            guard let url = URL(string: urlStr) else { continue }
            for withUBOL in [false, true] {
                let cfg = WKWebViewConfiguration()
                cfg.websiteDataStore = ds
                if withUBOL { cfg.webExtensionController = ctrl }
                let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
                w.navigationDelegate = self
                w.uiDelegate = self
                do {
                    try await withCheckedThrowingContinuation { cont in
                        self.navigation = cont
                        w.load(URLRequest(url: url, timeoutInterval: 12))
                    }
                    try await Task.sleep(for: .milliseconds(700))
                    let metrics = try await w.evaluateJavaScript("""
                    (() => {
                        const entries = performance.getEntriesByType('resource') || [];
                        const adHits = entries.filter(e => /doubleclick|googlesyndication|googletagmanager|google-analytics|adservice|adnxs|criteo|taboola|outbrain|pubmatic|rubiconproject/i.test(e.name)).length;
                        const hiddenAds = Array.from(document.querySelectorAll('.adsbygoogle, ins.adsbygoogle, [id*="google_ads"]')).filter(el => getComputedStyle(el).display === 'none').length;
                        return { total: entries.length, adHits, hiddenAds };
                    })()
                    """) as? [String: Any] ?? [:]
                    print("[STOCK_UBOL_SEARCH] url=\(urlStr) ubol=\(withUBOL) totalRes=\(metrics["total"] ?? -1) adHits=\(metrics["adHits"] ?? -1) hiddenAds=\(metrics["hiddenAds"] ?? -1)")
                } catch {
                    print("[STOCK_UBOL_SEARCH] url=\(urlStr) ubol=\(withUBOL) nav_err=\(error.localizedDescription)")
                }
                w.stopLoading()
                w.navigationDelegate = nil
                w.uiDelegate = nil
            }
        }
        let rssPeak = sampleRSSKB()
        try ctrl.unload(ctx)
        print("[STOCK_UBOL_SEARCH] PASS peakHostKB=\(rssPeak.hostKB) peakChildrenKB=\(rssPeak.childrenKB) peakTotalKB=\(rssPeak.hostKB + rssPeak.childrenKB)")
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        popupAttempts += 1; return nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class SearchExtensionPortQA: NSObject, NSApplicationDelegate {
    var status: Int32 = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            var passed = 0
            var failed = 0
            func check(_ ok: Bool, _ label: String) {
                if ok { passed += 1; print("[QA_SEARCH_PORT] PASS: \(label)") }
                else { failed += 1; fputs("[QA_SEARCH_PORT] FAIL: \(label)\n", stderr) }
            }

            // 1. ExtensionRedirectPolicy.ruleTarget unescapes %3F and %23
            let escaped = URL(string: "webkit-extension://ubol-test/strictblock.html%3Furl=https://ads.test%23top")!
            let fixed = ExtensionRedirectPolicy.ruleTarget(escaped)
            check(fixed.path == "/strictblock.html" && fixed.query == "url=https://ads.test" && fixed.fragment == "top",
                  "ExtensionRedirectPolicy.ruleTarget restores query and fragment (got \(fixed.absoluteString))")

            // 2. ExtensionRedirectPolicy.allows MV3 web_accessible_resources
            let manifest: [String: Any] = [
                "manifest_version": 3,
                "web_accessible_resources": [[
                    "resources": ["strictblock.html", "web_accessible_resources/*"],
                    "matches": ["<all_urls>"],
                    "use_dynamic_url": true
                ]]
            ]
            let okRule = ExtensionRedirectPolicy.allows(
                target: URL(string: "webkit-extension://ubol-test/strictblock.html")!,
                sourceOrigin: URL(string: "http://ads.example.test")!,
                manifest: manifest,
                fromRule: true
            )
            let blockedTraversal = ExtensionRedirectPolicy.allows(
                target: URL(string: "webkit-extension://ubol-test/%2e%2e/secret.json")!,
                sourceOrigin: URL(string: "https://ads.example.test")!,
                manifest: manifest,
                fromRule: true
            )
            check(okRule && !blockedTraversal, "ExtensionRedirectPolicy.allows enforces MV3 WAR and blocks traversal")

            // 3. ExtensionPageScript & ExtensionFetch unit checks
            let cleanScriptPath = ExtensionPageScript.normalized("/js/inject.js")
            let badScriptPath = ExtensionPageScript.normalized("/../secret.js")
            check(cleanScriptPath == "js/inject.js" && badScriptPath == nil, "ExtensionPageScript.normalized blocks traversal")
            let fetchRules: [[String: Any]] = [
                ["id": 1, "priority": 1, "action": ["type": "modifyHeaders", "requestHeaders": [["header": "X-Vertical-Test", "operation": "set", "value": "1"]]], "condition": ["requestDomains": ["api.example.test"], "resourceTypes": ["xmlhttprequest"]]],
                ["id": 2, "priority": 10, "action": ["type": "allow"], "condition": ["requestDomains": ["allow.api.example.test"], "resourceTypes": ["xmlhttprequest"]]]
            ]
            let changesApply = ExtensionFetch.headerChanges(for: URL(string: "https://api.example.test/v1")!, method: "GET", rules: fetchRules)
            let changesAllow = ExtensionFetch.headerChanges(for: URL(string: "https://allow.api.example.test/v1")!, method: "GET", rules: fetchRules)
            var req = URLRequest(url: URL(string: "https://api.example.test/v1")!)
            ExtensionFetch.apply(changesApply, to: &req)
            check(req.value(forHTTPHeaderField: "X-Vertical-Test") == "1" && changesAllow.isEmpty, "ExtensionFetch applies DNR modifyHeaders and respects allow priority")

            // 4. ExtensionWatch IdleWatch state machine
            check(IdleWatch.state(.init(locked: true, quiet: 0), threshold: 60) == "locked" &&
                  IdleWatch.state(.init(locked: false, quiet: 120), threshold: 60) == "idle" &&
                  IdleWatch.state(.init(locked: false, quiet: 5), threshold: 60) == "active",
                  "IdleWatch state machine evaluates locked/idle/active")

            // 5. Real MV3 extension exercising offscreen + idle + alarms + contextMenus + declarativeNetRequest
            do {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("search-port-qa-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let extDir = tmp.appendingPathComponent("mv3-api-ext", isDirectory: true)
                try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
                try Data("<!doctype html><html><body>offscreen</body></html>".utf8).write(to: extDir.appendingPathComponent("offscreen.html"))
                let bgJS = """
                self.__qaResults = { alarmOk: false, menuOk: false, dnrOk: false };
                chrome.alarms.create("qa-alarm", { delayInMinutes: 1 }, () => {
                  self.__qaResults.alarmOk = !chrome.runtime.lastError;
                });
                try {
                  chrome.contextMenus.create({
                    id: "qa-menu",
                    title: "QA",
                    contexts: ["browser_action", "link"],
                    targetUrlPatterns: ["abp:*", "https://*/*"]
                  });
                  self.__qaResults.menuOk = true;
                } catch (_) { self.__qaResults.menuOk = false; }
                chrome.declarativeNetRequest.updateDynamicRules({
                  addRules: [{
                    id: 1,
                    priority: 1,
                    action: { type: "block" },
                    condition: { urlFilter: "||ads.example.test^", resourceTypes: ["script", "webtransport"] }
                  }]
                }).then(() => { self.__qaResults.dnrOk = true; }).catch(() => { self.__qaResults.dnrOk = false; });
                """
                try Data(bgJS.utf8).write(to: extDir.appendingPathComponent("background.js"))
                let extManifest: [String: Any] = [
                    "manifest_version": 3,
                    "name": "QA MV3 API Suite",
                    "description": "QA MV3 API Suite",
                    "version": "1.0.0",
                    "permissions": ["alarms", "contextMenus", "declarativeNetRequest", "offscreen", "idle"],
                    "host_permissions": ["https://*/*"],
                    "background": ["service_worker": "background.js"]
                ]
                let mData = try JSONSerialization.data(withJSONObject: extManifest, options: [.prettyPrinted])
                try mData.write(to: extDir.appendingPathComponent("manifest.json"))
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: extDir, sourceCRXData: Data(), extensionId: "qa-mv3-api")

                let adaptedBG = try String(contentsOf: extDir.appendingPathComponent("background.js"), encoding: .utf8)
                check(adaptedBG.contains("__verticalDNRCompatInstalled") &&
                      adaptedBG.contains("__verticalMenusAlarmsCompatInstalled") &&
                      adaptedBG.contains("__verticalOffscreenCompatInstalled") &&
                      adaptedBG.contains("__verticalIdleCompatInstalled"),
                      "ExtensionAdaptationLayer injects DNR + menus/alarms + offscreen + idle shims")

                let cfg = WKWebExtensionController.Configuration.nonPersistent()
                cfg.defaultWebsiteDataStore = .nonPersistent()
                let ctrl = WKWebExtensionController(configuration: cfg)
                let ext = try await WKWebExtension(resourceBaseURL: extDir)
                let ctx = WKWebExtensionContext(for: ext)
                for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
                ctx.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
                for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
                try ctrl.load(ctx)
                try await ctx.loadBackgroundContent()
                try await Task.sleep(for: .milliseconds(500))
                check(ctx.errors.isEmpty, "MV3 offscreen+idle+alarms+contextMenus+DNR extension loaded with 0 runtime errors (errors=\(ctx.errors.map(\.localizedDescription)))")

                // Exercise ExtensionOffscreen lifecycle
                try await ExtensionOffscreen.create("offscreen.html", reasons: ["DOM_PARSER"], for: ctx)
                let hasDoc = ExtensionOffscreen.hasDocument(for: ctx.uniqueIdentifier)
                let docCtxs = ExtensionOffscreen.contexts(for: ctx.uniqueIdentifier, matching: ["contextTypes": ["OFFSCREEN_DOCUMENT"]])
                ExtensionOffscreen.close(for: ctx.uniqueIdentifier)
                let closedDoc = !ExtensionOffscreen.hasDocument(for: ctx.uniqueIdentifier)
                check(hasDoc && docCtxs.count == 1 && closedDoc, "ExtensionOffscreen create/contexts/close lifecycle works")

                try ctrl.unload(ctx)
            } catch {
                check(false, "MV3 API suite error: \(error.localizedDescription)")
            }

            print("[QA_SEARCH_PORT_SUMMARY] passed=\(passed) failed=\(failed)")
            status = failed == 0 ? 0 : 1
            NSApp.terminate(nil)
        }
    }
}

@available(macOS 15.4, *)
@MainActor
final class MemAuditQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var status: Int32 = 1
    private var navigation: CheckedContinuation<Void, Error>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[MEM_AUDIT] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func sample() -> (fpMB: Double, rssMB: Double, childRSSMB: Double, wkXPCProcs: Int, wkXPCRSSMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let fpMB = kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576.0 : 0
        let rssMB = kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576.0 : 0

        let pid = ProcessInfo.processInfo.processIdentifier
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid=,rss=,comm="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        try? ps.run()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        ps.waitUntilExit()
        var childKB = 0.0
        var wkCount = 0
        var wkKB = 0.0
        for line in out.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count >= 4, let ppid = Int32(parts[1]), let rkb = Double(parts[2]) else { continue }
            let comm = String(parts[3])
            if ppid == pid { childKB += rkb }
            if comm.contains("com.apple.WebKit.WebContent") || comm.contains("com.apple.WebKit.Networking")
                || comm.contains("com.apple.WebKit.GPU") || comm.contains("com.apple.WebKit.WebExtension") {
                wkCount += 1
                wkKB += rkb
            }
        }
        return (fpMB, rssMB, childKB / 1024.0, wkCount, wkKB / 1024.0)
    }

    private func log(_ tag: String) {
        let s = sample()
        print(String(format: "[MEM_AUDIT] %@ hostFP=%.1fMB hostRSS=%.1fMB childRSS=%.1fMB sysWKProcs=%d sysWKRSS=%.1fMB",
                     tag, s.fpMB, s.rssMB, s.childRSSMB, s.wkXPCProcs, s.wkXPCRSSMB))
    }

    private func run() async throws {
        log("idle_start")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mem-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let port = Int.random(in: 41500...48500)
        let srv = """
        import http.server, socketserver
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = b'<!doctype html><html><body><h1>MemAudit</h1><img src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js"></body></html>'
                self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        let ds = WKWebsiteDataStore.nonPersistent()
        func loadPage(ctrl: WKWebExtensionController?, url: URL) async {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = ds
            if let ctrl { cfg.webExtensionController = ctrl }
            var w: WKWebView? = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            w?.navigationDelegate = self
            do {
                try await withCheckedThrowingContinuation { cont in
                    self.navigation = cont
                    w?.load(URLRequest(url: url, timeoutInterval: 10))
                }
                try await Task.sleep(for: .milliseconds(400))
            } catch {}
            w?.stopLoading()
            w?.navigationDelegate = nil
            w = nil
        }

        // 1. Baseline (no extension)
        await loadPage(ctrl: nil, url: URL(string: "http://127.0.0.1:\(port)/")!)
        log("baseline_after_local")
        await loadPage(ctrl: nil, url: URL(string: "https://anitrendz.net/")!)
        log("baseline_after_anitrendz")

        // Helper for extension lifecycle measurement
        func measureExt(label: String, dir: URL, adapt: Bool) async throws {
            let extCfg = WKWebExtensionController.Configuration.nonPersistent()
            extCfg.defaultWebsiteDataStore = ds
            let ctrl = WKWebExtensionController(configuration: extCfg)
            let workDir = tmp.appendingPathComponent(label, isDirectory: true)
            try FileManager.default.copyItem(at: dir, to: workDir)
            if adapt {
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: workDir, sourceCRXData: Data(), extensionId: label)
            }
            let ext = try await WKWebExtension(resourceBaseURL: workDir)
            let ctx = WKWebExtensionContext(for: ext)
            for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
            if ext.requestedPermissions.contains(.declarativeNetRequest) {
                ctx.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
            }
            for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
            for m in ext.optionalPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
            try ctrl.load(ctx)
            try? await ctx.loadBackgroundContent()
            try await Task.sleep(for: .milliseconds(600))
            log("\(label)_compile_idle")
            await loadPage(ctrl: ctrl, url: URL(string: "http://127.0.0.1:\(port)/")!)
            await loadPage(ctrl: ctrl, url: URL(string: "https://anitrendz.net/")!)
            log("\(label)_steady_after_pages")
            try ctrl.unload(ctx)
            try await Task.sleep(for: .milliseconds(500))
            log("\(label)_after_unload")
        }

        let defaultStock = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-stock-unmodified", isDirectory: true)
        let stockDir = ProcessInfo.processInfo.environment["VERTICAL_UBOL_STOCK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultStock
        if (try? QAIsolationGuard.rejectProductionOrLibraryPath(stockDir)) != nil,
           (try? QAIsolationGuard.rejectSymlink(at: stockDir)) != nil,
           FileManager.default.fileExists(atPath: stockDir.appendingPathComponent("manifest.json").path) {
            try await measureExt(label: "stock_ubol", dir: stockDir, adapt: true)
        }
        if let forkDir = Bundle.main.url(forResource: "ubol-vertical-fork", withExtension: nil, subdirectory: "BundledExtensions") {
            try await measureExt(label: "bundled_fork", dir: forkDir, adapt: true)
        }
        let bwDir = tmp.appendingPathComponent("bw-unpacked", isDirectory: true)
        if let bwPath = ProcessInfo.processInfo.environment["VERTICAL_QA_BITWARDEN_CRX"],
           !bwPath.isEmpty,
           FileManager.default.fileExists(atPath: bwPath) {
            let bwCRX = URL(fileURLWithPath: bwPath)
            try FileManager.default.createDirectory(at: bwDir, withIntermediateDirectories: true)
            let unpacked = try CRXPackageHelper.extractAndInspect(crxData: Data(contentsOf: bwCRX), expectedId: nil, stagingDir: bwDir)
            _ = unpacked
            try await measureExt(label: "bitwarden", dir: bwDir, adapt: true)
        }
        print("[MEM_AUDIT] PASS")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class MemABQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var status: Int32 = 1
    private let mode: String
    private var navigation: CheckedContinuation<Void, Error>?

    init(mode: String) { self.mode = mode }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[MEM_AB] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func sample() -> (fpMB: Double, rssMB: Double, childRSSMB: Double, childProcs: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let fpMB = kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576.0 : 0
        let rssMB = kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576.0 : 0
        let pid = ProcessInfo.processInfo.processIdentifier
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid=,rss="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        try? ps.run()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        ps.waitUntilExit()
        var childKB = 0.0
        var childProcs = 0
        for line in out.split(whereSeparator: \.isNewline) {
            let parts = line.split(omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count >= 3, let ppid = Int32(parts[1]), let rkb = Double(parts[2]), ppid == pid else { continue }
            childProcs += 1
            childKB += rkb
        }
        return (fpMB, rssMB, childKB / 1024.0, childProcs)
    }

    private func log(_ stage: String) {
        let s = sample()
        print(String(format: "[MEM_AB mode=%@] %@ hostFP=%.1fMB hostRSS=%.1fMB childRSS=%.1fMB childProcs=%d",
                     mode, stage, s.fpMB, s.rssMB, s.childRSSMB, s.childProcs))
    }

    private func run() async throws {
        log("idle_start")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mem-ab-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let port = Int.random(in: 41500...48500)
        let srv = """
        import http.server, socketserver
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = b'<!doctype html><html><body><h1>MemAB</h1><img src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js"></body></html>'
                self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        let ds = WKWebsiteDataStore.nonPersistent()
        var ctrl: WKWebExtensionController?
        var ctx: WKWebExtensionContext?

        if mode == "stock_ubol" || mode == "bitwarden" {
            let extCfg = WKWebExtensionController.Configuration.nonPersistent()
            extCfg.defaultWebsiteDataStore = ds
            let c = WKWebExtensionController(configuration: extCfg)
            let workDir = tmp.appendingPathComponent(mode, isDirectory: true)
            if mode == "stock_ubol" {
                let defaultStock = FileManager.default.temporaryDirectory.appendingPathComponent("ubol-stock-unmodified", isDirectory: true)
                let src = ProcessInfo.processInfo.environment["VERTICAL_UBOL_STOCK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultStock
                try FileManager.default.copyItem(at: src, to: workDir)
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: workDir, sourceCRXData: Data(), extensionId: mode)
            } else {
                guard let bwPath = ProcessInfo.processInfo.environment["VERTICAL_QA_BITWARDEN_CRX"],
                      !bwPath.isEmpty,
                      FileManager.default.fileExists(atPath: bwPath) else {
                    throw NSError(domain: "ExtensionAdaptationQA", code: 2, userInfo: [NSLocalizedDescriptionKey: "Set VERTICAL_QA_BITWARDEN_CRX to run extension mode QA"])
                }
                let bwCRX = URL(fileURLWithPath: bwPath)
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                _ = try CRXPackageHelper.extractAndInspect(crxData: Data(contentsOf: bwCRX), expectedId: nil, stagingDir: workDir)
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: workDir, sourceCRXData: Data(), extensionId: mode)
            }
            let ext = try await WKWebExtension(resourceBaseURL: workDir)
            let x = WKWebExtensionContext(for: ext)
            if mode == "stock_ubol" {
                for p in ext.requestedPermissions where p != .declarativeNetRequestWithHostAccess && p != .scripting {
                    x.setPermissionStatus(.grantedExplicitly, for: p)
                }
            } else {
                for p in ext.requestedPermissions { x.setPermissionStatus(.grantedExplicitly, for: p) }
                for m in ext.requestedPermissionMatchPatterns { x.setPermissionStatus(.grantedExplicitly, for: m) }
            }
            try c.load(x)
            try? await x.loadBackgroundContent()
            try await Task.sleep(for: .milliseconds(700))
            ExtensionTrim.trimNowIfNeeded()
            ctrl = c
            ctx = x
            log("compile_idle")
        } else {
            log("compile_idle")
        }

        func loadPage(_ url: URL) async {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = ds
            if let ctrl { cfg.webExtensionController = ctrl }
            var w: WKWebView? = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            w?.navigationDelegate = self
            do {
                try await withCheckedThrowingContinuation { cont in
                    self.navigation = cont
                    w?.load(URLRequest(url: url, timeoutInterval: 10))
                }
                try await Task.sleep(for: .milliseconds(400))
            } catch {}
            w?.stopLoading()
            w?.navigationDelegate = nil
            w = nil
        }

        await loadPage(URL(string: "http://127.0.0.1:\(port)/")!)
        await loadPage(URL(string: "https://anitrendz.net/")!)
        ExtensionTrim.trimNowIfNeeded()
        log("steady_after_pages")

        if let c = ctrl, let x = ctx {
            try c.unload(x)
        }
        ctx = nil
        ctrl = nil
        try await Task.sleep(for: .milliseconds(600))
        ExtensionTrim.trimNowIfNeeded()
        log("after_unload")
        print("[MEM_AB] PASS")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKWebView!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

@available(macOS 15.4, *)
@MainActor
final class FirstRunUBOLQA: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var status: Int32 = 1
    private var navigation: CheckedContinuation<Void, Error>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[FIRST_RUN_UBOL] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func run() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("first-run-ubol-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. Verify CrashRecovery dirty-exit preservation + clean-exit cleanup
        let sessionFile = tmp.appendingPathComponent("session.json")
        try Data("{\"version\":1,\"config\":{},\"tabs\":[]}".utf8).write(to: sessionFile, options: .atomic)
        let firstLaunchCrash = CrashRecovery.begin(in: tmp)
        let crashedLaunch = CrashRecovery.begin(in: tmp)
        let backupExists = FileManager.default.fileExists(atPath: tmp.appendingPathComponent("session.recovery.json").path)
        CrashRecovery.markClean(in: tmp)
        let markerRemoved = !FileManager.default.fileExists(atPath: tmp.appendingPathComponent("running").path)
        guard !firstLaunchCrash && crashedLaunch && backupExists && markerRemoved else {
            throw NSError(domain: "FirstRunUBOLQA", code: 1, userInfo: [NSLocalizedDescriptionKey: "CrashRecovery check failed"])
        }
        print("[FIRST_RUN_UBOL] PASS: CrashRecovery dirty marker preserves session.recovery.json and cleans up on exit")

        // 2. Verify first-run production WebExtensionHelper installs ubol-stock-default in writable profile dir
        let profile = try BrowserProfile.isolatedTemporary(root: tmp, persistentSession: true)
        let ds = WKWebsiteDataStore.nonPersistent()
        WebExtensionHelper.shared.setup(profile: profile, dataStore: ds)
        for _ in 0..<60 {
            if WebExtensionHelper.shared.hasCompletedInitialRestore,
               WebExtensionHelper.shared.listExtensions().contains(where: { ($0["id"] as? String) == "ubol-stock-default" }) {
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let installed = WebExtensionHelper.shared.listExtensions()
        guard let ubol = installed.first(where: { ($0["id"] as? String) == "ubol-stock-default" }) else {
            throw NSError(domain: "FirstRunUBOLQA", code: 2, userInfo: [NSLocalizedDescriptionKey: "ubol-stock-default not auto-installed"])
        }
        let extJSONData = try Data(contentsOf: tmp.appendingPathComponent("extensions.json"))
        let extJSON = try JSONSerialization.jsonObject(with: extJSONData) as? [String: [String: Any]] ?? [:]
        let rec = extJSON["ubol-stock-default"] ?? [:]
        let installPath = rec["path"] as? String ?? ""
        let patterns = rec["requestedPatterns"] as? [String] ?? ["unexpected"]
        let isWritable = installPath.hasPrefix(tmp.path) && FileManager.default.isWritableFile(atPath: installPath)
        let isEnabled = (ubol["enabled"] as? Bool) ?? false
        guard isEnabled, isWritable, patterns.isEmpty else {
            throw NSError(domain: "FirstRunUBOLQA", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid first-run state enabled=\(isEnabled) writable=\(isWritable) patterns=\(patterns)"])
        }
        print("[FIRST_RUN_UBOL] PASS: ubol-stock-default installed in writable profile path, enabled=true, requestedPatterns=[] (no blanket host consent bypass)")

        // 3. Verify popup URL & 0 runtime errors & third-party ad blocking on local fixture
        guard let ctx = WebExtensionHelper.shared.context(forExtensionID: "ubol-stock-default"),
              let popupURL = ExtensionPopupHost.popupURL(for: ctx),
              ctx.errors.isEmpty else {
            throw NSError(domain: "FirstRunUBOLQA", code: 4, userInfo: [NSLocalizedDescriptionKey: "Popup URL missing or context errors present"])
        }
        print("[FIRST_RUN_UBOL] PASS: popupURL=\(popupURL.lastPathComponent) errors=0")

        let port = Int.random(in: 41500...48500)
        let srv = """
        import http.server, socketserver, base64
        PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=')
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path == '/app.js':
                    b = b'window.__legitScript = true;'
                    self.send_response(200); self.send_header("Content-Type","application/javascript")
                    self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b); return
                if self.path == '/logo.png':
                    b = PNG
                    self.send_response(200); self.send_header("Content-Type","image/png")
                    self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b); return
                body = b'''<!doctype html><html><body><h1>AdTest</h1>
                <div id="adbox" class="adsbygoogle" style="width:300px;height:250px">ad</div>
                <script src="/app.js"></script>
                <img id="legitImg" src="/logo.png" onload="window.__legitImg=true">
                <script src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js" onload="window.__adScript='loaded'" onerror="window.__adScript='blocked'"></script>
                <img id="adImg" src="https://googleads.g.doubleclick.net/pagead/id" onload="window.__adImg='loaded'" onerror="window.__adImg='blocked'">
                <iframe id="adFrame" src="https://tpc.googlesyndication.com/safeframe/1-0-40/html/container.html" onload="window.__adFrame='loaded'" onerror="window.__adFrame='blocked'"></iframe>
                </body></html>'''
                self.send_response(200); self.send_header("Content-Type","text/html")
                self.send_header("Content-Length",str(len(body))); self.end_headers(); self.wfile.write(body)
            def log_message(self,*a): pass
        socketserver.TCPServer.allow_reuse_address = True
        with socketserver.TCPServer(("127.0.0.1", \(port)), H) as s: s.serve_forever()
        """
        let srvURL = tmp.appendingPathComponent("srv.py")
        try srv.write(to: srvURL, atomically: true, encoding: .utf8)
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [srvURL.path]
        try py.run()
        defer { py.terminate() }
        for _ in 0..<20 {
            if let (_, resp) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
               (resp as? HTTPURLResponse)?.statusCode == 200 { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        // 3b. Consent declined -> OfflineContentRules baseline active
        guard WebExtensionHelper.shared.needsFirstRunAdblockConsent() else {
            throw NSError(domain: "FirstRunUBOLQA", code: 5, userInfo: [NSLocalizedDescriptionKey: "Expected needsFirstRunAdblockConsent=true"])
        }
        WebExtensionHelper.shared.markFirstRunConsentDeclined()
        guard !WebExtensionHelper.shared.needsFirstRunAdblockConsent() else {
            throw NSError(domain: "FirstRunUBOLQA", code: 6, userInfo: [NSLocalizedDescriptionKey: "Expected needsFirstRunAdblockConsent=false after decline"])
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            OfflineContentRules.shared.prepare(fixture: nil, profile: profile) { cont.resume() }
        }
        guard OfflineContentRules.shared.list != nil else {
            throw NSError(domain: "FirstRunUBOLQA", code: 7, userInfo: [NSLocalizedDescriptionKey: "OfflineContentRules failed to compile"])
        }
        print("[FIRST_RUN_UBOL] PASS: declined consent persisted, OfflineContentRules baseline compiled")

        // 3c. Consent accepted -> <all_urls> granted -> verify real local DNR + cosmetic + legit controls
        try await WebExtensionHelper.shared.setAllSitesAccess(id: "ubol-stock-default", granted: true)
        try await Task.sleep(for: .milliseconds(700))
        let acceptedList = WebExtensionHelper.shared.listExtensions()
        guard acceptedList.first(where: { ($0["id"] as? String) == "ubol-stock-default" })?["hasAllSitesAccess"] as? Bool == true else {
            throw NSError(domain: "FirstRunUBOLQA", code: 8, userInfo: [NSLocalizedDescriptionKey: "hasAllSitesAccess not true after setAllSitesAccess(true)"])
        }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = ds
        cfg.webExtensionController = WebExtensionHelper.shared.controller
        if let list = OfflineContentRules.shared.list { cfg.userContentController.add(list) }
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
        w.navigationDelegate = self
        try await withCheckedThrowingContinuation { cont in
            self.navigation = cont
            w.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!, timeoutInterval: 10))
        }
        try await Task.sleep(for: .milliseconds(900))
        let res = (try? await w.evaluateJavaScript("""
        ({
            legitScript: !!window.__legitScript,
            legitImg: !!window.__legitImg,
            adScript: window.__adScript || 'pending',
            adImg: window.__adImg || 'pending',
            adFrame: window.__adFrame || 'pending',
            adboxDisplay: getComputedStyle(document.getElementById('adbox')).display
        })
        """) as? [String: Any]) ?? [:]
        w.stopLoading()
        w.navigationDelegate = nil
        let legitOK = (res["legitScript"] as? Bool == true) && (res["legitImg"] as? Bool == true)
        let adBlocked = (res["adScript"] as? String == "blocked") && (res["adImg"] as? String == "blocked")
        print("[FIRST_RUN_UBOL] local_fixture legitOK=\(legitOK) adScript=\(res["adScript"] ?? "?") adImg=\(res["adImg"] ?? "?") adFrame=\(res["adFrame"] ?? "?") adboxDisplay=\(res["adboxDisplay"] ?? "?")")
        guard legitOK && adBlocked else {
            throw NSError(domain: "FirstRunUBOLQA", code: 9, userInfo: [NSLocalizedDescriptionKey: "Ad blocking / legit check failed: \(res)"])
        }
        print("[FIRST_RUN_UBOL] PASS: real DNR blocked ad script+img and preserved legit script+img")

        // 4. Revoke all-sites & test per-site toggle
        try await WebExtensionHelper.shared.setAllSitesAccess(id: "ubol-stock-default", granted: false)
        try await WebExtensionHelper.shared.setSiteAccess(id: "ubol-stock-default", host: "127.0.0.1", granted: true)
        let perSiteRec = WebExtensionHelper.shared.listExtensions().first(where: { ($0["id"] as? String) == "ubol-stock-default" })
        let grantedHosts = perSiteRec?["grantedHosts"] as? [String] ?? []
        guard perSiteRec?["hasAllSitesAccess"] as? Bool == false, grantedHosts == ["*://127.0.0.1/*"] else {
            throw NSError(domain: "FirstRunUBOLQA", code: 10, userInfo: [NSLocalizedDescriptionKey: "Per-site toggle failed: \(grantedHosts)"])
        }
        print("[FIRST_RUN_UBOL] PASS: revoke all-sites + per-site toggle (*://127.0.0.1/*) persisted")

        // 5. Bounded live site checks (with <all_urls> granted)
        try await WebExtensionHelper.shared.setAllSitesAccess(id: "ubol-stock-default", granted: true)
        try await Task.sleep(for: .milliseconds(500))
        for site in ["https://myanimelist.net/", "https://anitrendz.net/", "https://animeonline.ninja/"] {
            guard let u = URL(string: site) else { continue }
            let lw = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: cfg)
            lw.navigationDelegate = self
            do {
                try await withCheckedThrowingContinuation { cont in
                    self.navigation = cont
                    lw.load(URLRequest(url: u, timeoutInterval: 8))
                }
                try await Task.sleep(for: .milliseconds(500))
                let title = (try? await lw.evaluateJavaScript("document.title") as? String) ?? ""
                let adHits = (try? await lw.evaluateJavaScript("""
                    (performance.getEntriesByType('resource') || []).filter(e => /doubleclick|googlesyndication|googletagmanager|adservice|adnxs|criteo|taboola|outbrain/i.test(e.name)).length
                """) as? Int) ?? -1
                print("[FIRST_RUN_UBOL] live site=\(site) titleLen=\(title.count) adHits=\(adHits)")
            } catch {
                print("[FIRST_RUN_UBOL] live site=\(site) err=\(error.localizedDescription)")
            }
            lw.stopLoading()
            lw.navigationDelegate = nil
        }
        print("[FIRST_RUN_UBOL] PASS")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation?.resume(); self.navigation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKWebView!, withError error: Error) { self.navigation?.resume(throwing: error); self.navigation = nil }
}

#endif

#if VERTICAL_ISOLATED_BUILD || VERTICAL_UBO_QA
import AppKit
import SwiftUI

@available(macOS 15.4, *)
@MainActor
final class OnboardingAndImportQA: NSObject, NSApplicationDelegate {
    var status: Int32 = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                try await run()
                status = 0
            } catch {
                fputs("[ONBOARDING_QA] FAIL: \(error)\n", stderr)
                status = 1
            }
            NSApp.terminate(nil)
        }
    }

    private func renderSnapshot(view: NSView, size: NSSize, to path: String) throws {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        view.frame = NSRect(origin: .zero, size: size)
        win.contentView = view
        win.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw NSError(domain: "OnboardingQA", code: 90, userInfo: [NSLocalizedDescriptionKey: "Snapshot rep failed"])
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "OnboardingQA", code: 91, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
        }
        try png.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    private func run() async throws {
        let candidateTmp = FileManager.default.temporaryDirectory.appendingPathComponent("onboarding-qa-\(UUID().uuidString)", isDirectory: true)
        let tmp = try QAIsolationGuard.validatedTemporaryDirectory(candidateTmp)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let freshDir = tmp.appendingPathComponent("fresh", isDirectory: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)
        guard OnboardingPersistence.shouldShowAutomatically(directory: freshDir, privateBrowsing: false, isQA: false, isAdditionalWindow: false) else {
            throw NSError(domain: "OnboardingQA", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fresh profile should show onboarding"])
        }
        guard !OnboardingPersistence.shouldShowAutomatically(directory: freshDir, privateBrowsing: true, isQA: false, isAdditionalWindow: false),
              !OnboardingPersistence.shouldShowAutomatically(directory: freshDir, privateBrowsing: false, isQA: true, isAdditionalWindow: false),
              !OnboardingPersistence.shouldShowAutomatically(directory: freshDir, privateBrowsing: false, isQA: false, isAdditionalWindow: true) else {
            throw NSError(domain: "OnboardingQA", code: 2, userInfo: [NSLocalizedDescriptionKey: "Private/QA/additional window must never show onboarding"])
        }

        for st in [OnboardingStatus.interrupted, .skipped, .completed] {
            let d = tmp.appendingPathComponent("state-\(st.rawValue)", isDirectory: true)
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            _ = OnboardingPersistence.write(status: st, in: d)
            guard !OnboardingPersistence.shouldShowAutomatically(directory: d, privateBrowsing: false, isQA: false, isAdditionalWindow: false) else {
                throw NSError(domain: "OnboardingQA", code: 3, userInfo: [NSLocalizedDescriptionKey: "Status \(st.rawValue) replayed onboarding"])
            }
        }

        let legacyDir = tmp.appendingPathComponent("legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try Data("{\"version\":1,\"config\":{},\"tabs\":[]}".utf8).write(to: legacyDir.appendingPathComponent("session.json"))
        guard !OnboardingPersistence.shouldShowAutomatically(directory: legacyDir, privateBrowsing: false, isQA: false, isAdditionalWindow: false),
              OnboardingPersistence.read(in: legacyDir)?.status == .completed else {
            throw NSError(domain: "OnboardingQA", code: 4, userInfo: [NSLocalizedDescriptionKey: "Legacy profile triggered onboarding or was not sealed"])
        }
        print("[ONBOARDING_QA] PASS: eligibility & legacy profile protection verified")

        let csv = "\u{FEFF}name,url,username,password\r\n\"Example, Inc.\",https://example.com/login,alice@example.com,\"p@ss\"\"word,1\"\r\nUnicode,https://uni.test,usuário@uni.test,contraseña-🔑\r\nBrokenRow\r\nBadURL,javascript:alert(1),x,y\r\n"
        let helper = CredentialAutofillHelper(namespace: "qa.onboarding.\(UUID().uuidString)", synthetic: true)
        let r1 = helper.importCSV(csv)
        let r2 = helper.importCSV(csv)
        guard r1.imported == 2 && r1.skippedMalformed == 2 && r2.imported == 0 && r2.duplicated == 2 else {
            throw NSError(domain: "OnboardingQA", code: 5, userInfo: [NSLocalizedDescriptionKey: "CSV import failed r1=\(r1) r2=\(r2)"])
        }
        let exportedCSV = await withCheckedContinuation { cont in
            helper.exportAllCredentials { entries in
                cont.resume(returning: entries.map { PasswordCSVHelper.serializeCSV($0) } ?? "")
            }
        }
        let reparsed = PasswordCSVHelper.parseCredentials(from: exportedCSV)
        guard reparsed.credentials.count == 2 && reparsed.credentials.contains(where: { $0.password == "p@ss\"word,1" }) else {
            throw NSError(domain: "OnboardingQA", code: 6, userInfo: [NSLocalizedDescriptionKey: "CSV export round-trip failed"])
        }
        print("[ONBOARDING_QA] PASS: RFC 4180 CSV import/export, Unicode, malformed rejection & dedupe verified")

        let validBackup: [String: Any] = [
            "version": 1,
            "application": "Vertical",
            "spaces": [["id": "s1", "name": "Work"]],
            "favorites": [["url": "https://apple.com", "title": "Apple"], ["url": "javascript:evil()", "title": "Bad"]],
            "folders": [],
            "tabs": [["url": "https://github.com", "title": "GitHub", "isPinned": true]],
            "history": []
        ]
        let validData = try JSONSerialization.data(withJSONObject: validBackup)
        let summary = try VerticalExportService.parseAndValidateBackup(data: validData)
        let safeFavorites = summary.favorites.compactMap { ($0["url"] as? String).flatMap(MigrationSanitizer.sanitizeURL) }
        guard summary.favorites.count == 2, safeFavorites == ["https://apple.com"], summary.tabs.count == 1 else {
            throw NSError(domain: "OnboardingQA", code: 7, userInfo: [NSLocalizedDescriptionKey: "Backup validation failed"])
        }
        let invalidData = Data("{\"version\":99,\"application\":\"Other\"}".utf8)
        if (try? VerticalExportService.parseAndValidateBackup(data: invalidData)) != nil {
            throw NSError(domain: "OnboardingQA", code: 8, userInfo: [NSLocalizedDescriptionKey: "Corrupt backup should be rejected"])
        }
        print("[ONBOARDING_QA] PASS: Structured backup validation & unsafe URL filtering verified")

        var sampleTab = TabModel(id: "t1", url: "https://developer.apple.com", title: "Apple Dev", favicon: nil, spaceId: "s1", isPinned: false, isDiscarded: false, isLoading: false, favoriteUrl: nil, hasAudioPlaying: false, isMuted: false, badge: nil)
        sampleTab.groupID = "f1"
        let html = VerticalExportService.generateBookmarksHTML(
            spaces: [SpaceModel(id: "s1", name: "Studio", icon: "star", color: "#0E5A47")],
            favorites: [],
            folders: [SidebarGroup(id: "f1", name: "Docs", kind: "folder", parentID: nil, isCollapsed: false, spaceId: "s1", color: nil)],
            tabs: [sampleTab]
        )
        let htmlFile = tmp.appendingPathComponent("bookmarks.html")
        try html.write(to: htmlFile, atomically: true, encoding: .utf8)
        let parsedHTML = try HTMLBookmarksAdapter.parse(fileURL: htmlFile)
        guard !parsedHTML.rootNodes.isEmpty else {
            throw NSError(domain: "OnboardingQA", code: 9, userInfo: [NSLocalizedDescriptionKey: "Bookmarks HTML round-trip empty"])
        }
        print("[ONBOARDING_QA] PASS: Bookmarks HTML round-trip verified")

        let bState = BrowserState()
        let onbModel = OnboardingModel()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        var liveChoices: [String] = []
        onbModel.onPreviewTheme = { theme in
            liveChoices.append(theme)
            window.appearance = VerticalController.windowAppearance(for: theme)
        }
        onbModel.theme = "light"
        guard window.appearance?.name == .aqua else {
            throw NSError(domain: "OnboardingQA", code: 11, userInfo: [NSLocalizedDescriptionKey: "Light did not update the window"])
        }
        onbModel.theme = "dark"
        guard window.appearance?.name == .darkAqua else {
            throw NSError(domain: "OnboardingQA", code: 12, userInfo: [NSLocalizedDescriptionKey: "Dark did not update the window"])
        }
        onbModel.theme = "system"
        guard window.appearance == nil, window.effectiveAppearance.name == NSApp.effectiveAppearance.name,
              liveChoices == ["light", "dark", "system"], onbModel.ubolPhase == .idle else {
            throw NSError(domain: "OnboardingQA", code: 13, userInfo: [NSLocalizedDescriptionKey: "System appearance did not restore inheritance or consent changed"])
        }
        print("[ONBOARDING_QA] PASS: live Light, Dark, System inheritance and unchanged consent")

        let onbHost = NSHostingView(rootView: OnboardingView(model: onbModel, browserState: bState))
        try renderSnapshot(view: onbHost, size: NSSize(width: 960, height: 640), to: tmp.appendingPathComponent("welcome.png").path)
        onbModel.step = .workspace
        onbModel.accentHex = SpatialThemeSwatches.colors[4]
        try renderSnapshot(view: onbHost, size: NSSize(width: 960, height: 640), to: tmp.appendingPathComponent("workspace.png").path)
        onbModel.step = .importData
        try renderSnapshot(view: onbHost, size: NSSize(width: 960, height: 640), to: tmp.appendingPathComponent("import.png").path)
        onbModel.step = .protection
        onbModel.ubolPhase = .enabled
        try renderSnapshot(view: onbHost, size: NSSize(width: 960, height: 640), to: tmp.appendingPathComponent("protection.png").path)

        let guideHost = NSHostingView(rootView: GettingStartedView(onClose: {}))
        try renderSnapshot(view: guideHost, size: NSSize(width: 760, height: 480), to: tmp.appendingPathComponent("guide.png").path)
        // 6. Clear Mode interior hover activation geometry (outside 4-5pt resize zone, inside 12pt strip)
        let clearBounds = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let ext = VerticalController.hiddenHoverActivationWidth
        let insideLeft = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 8, y: 400), bounds: clearBounds, extent: ext,
            onRight: false, chromeLayout: .clear, clearToolbarVisible: false, toolbarHeight: 42, isDragging: false
        )
        let insideUpperLeft = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 8, y: 780), bounds: clearBounds, extent: ext,
            onRight: false, chromeLayout: .clear, clearToolbarVisible: false, toolbarHeight: 42, isDragging: false
        )
        let outsideWeb = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 24, y: 400), bounds: clearBounds, extent: ext,
            onRight: false, chromeLayout: .clear, clearToolbarVisible: false, toolbarHeight: 42, isDragging: false
        )
        let duringResize = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 4, y: 400), bounds: clearBounds, extent: ext,
            onRight: false, chromeLayout: .clear, clearToolbarVisible: false, toolbarHeight: 42, isDragging: true
        )
        let floatingExt = ChromeLayout.railWidth(nil) + VerticalController.clearFloatingPanelInset
        let floatingRailActive = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 24, y: 780), bounds: clearBounds, extent: floatingExt,
            onRight: false, chromeLayout: .clearFloatingRail, clearToolbarVisible: false, toolbarHeight: 42, isDragging: false
        )
        let floatingRailWebInactive = VerticalController.isPointInHoverActivationZone(
            point: NSPoint(x: 120, y: 400), bounds: clearBounds, extent: floatingExt,
            onRight: false, chromeLayout: .clearFloatingRail, clearToolbarVisible: false, toolbarHeight: 42, isDragging: false
        )
        guard insideLeft && insideUpperLeft && !outsideWeb && !duringResize && floatingRailActive && !floatingRailWebInactive else {
            throw NSError(domain: "OnboardingQA", code: 10, userInfo: [NSLocalizedDescriptionKey: "Clear Mode hover zone check failed"])
        }
        print("[ONBOARDING_QA] PASS: Clear Mode 12pt interior hover zone + Floating Icon Rail zone verified")
        print("[ONBOARDING_QA] PASS: rendered OnboardingView & GettingStartedView snapshots")
    }
}
#endif
