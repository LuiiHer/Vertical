#if VERTICAL_ISOLATED_BUILD
import AppKit
import Foundation
import Sparkle
import WebKit

/// Isolated dynamic QA runner exercising real Sparkle 2.9.6 UX flows:
/// - Opt-in private local channel validation and separation from public feed
/// - Release notes rendering inside Sparkle's update alert (`SUUpdateAlert`)
/// - Defer ("Recordármelo" / "Remind Me Later") and Skip ("No instalar esta versión")
/// - Download, EdDSA signature verification, extraction, Ready-to-Install, and Install & Relaunch
/// - Automatic background download + Install on Quit (`willInstallUpdateOnQuit`)
/// - Error paths (bad XML, HTTP 404, invalid EdDSA signature, up-to-date)
@MainActor
final class SparkleUXQA: NSObject, NSApplicationDelegate {
    var status: Int32 = 1
    private var passed = 0
    private var failed = 0
    private let mode: String
    private let args: [String]

    init(mode: String, args: [String]) {
        self.mode = mode
        self.args = args
        super.init()
    }

    private func check(_ cond: Bool, _ label: String) {
        if cond {
            passed += 1
            fputs("[QA_SPARKLE PASS] \(label)\n", stderr)
        } else {
            failed += 1
            fputs("[QA_SPARKLE FAIL] \(label)\n", stderr)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await run()
            fputs("[QA_SPARKLE_SUMMARY] mode=\(mode) passed=\(passed) failed=\(failed)\n", stderr)
            status = failed == 0 ? 0 : 1
            if mode != "install-relaunch" || failed > 0 {
                NSApp.terminate(nil)
            }
        }
    }

    private func run() async {
        UpdateManager.shared.qaDebugLog = { msg in
            fputs("[QA_SPARKLE EVT] \(msg)\n", stderr)
        }
        switch mode {
        case "notes-defer-error":
            guard args.count >= 1 else {
                check(false, "notes-defer-error requires <baseURL>")
                return
            }
            await runNotesDeferError(baseURL: args[0])
        case "install-relaunch":
            guard args.count >= 1 else {
                check(false, "install-relaunch requires <feedURL>")
                return
            }
            await runInstallAndRelaunch(feedURL: args[0])
        case "install-on-quit":
            guard args.count >= 1 else {
                check(false, "install-on-quit requires <feedURL>")
                return
            }
            await runInstallOnQuit(feedURL: args[0])
        case "ready-dismiss":
            guard args.count >= 1 else {
                check(false, "ready-dismiss requires <feedURL>")
                return
            }
            await runReadyDismiss(feedURL: args[0])
        default:
            check(false, "Unknown Sparkle UX QA mode: \(mode)")
        }
    }

    private func waitUntil(timeout: TimeInterval = 15.0, interval: TimeInterval = 0.05, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        if condition() { return true }
        return await withCheckedContinuation { cont in
            let deadline = Date().addingTimeInterval(timeout)
            var finished = false
            let timer = Timer(timeInterval: interval, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard !finished else {
                        timer.invalidate()
                        return
                    }
                    if condition() {
                        finished = true
                        timer.invalidate()
                        cont.resume(returning: true)
                    } else if Date() >= deadline {
                        finished = true
                        timer.invalidate()
                        cont.resume(returning: false)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func scheduleModalAutoDismiss(matching titles: [String], timeout: TimeInterval = 12.0, onDismissed: @escaping @MainActor (String) -> Void) {
        let lowered = titles.map { $0.lowercased() }
        let deadline = Date().addingTimeInterval(timeout)
        let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                if Date() >= deadline {
                    timer.invalidate()
                    return
                }
                var candidates = NSApp.windows
                if let modal = NSApp.modalWindow, !candidates.contains(modal) {
                    candidates.insert(modal, at: 0)
                }
                for win in candidates {
                    guard (win.isVisible || win === NSApp.modalWindow), let content = win.contentView else { continue }
                    for btn in self.allButtons(in: content) {
                        let t = btn.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if lowered.contains(where: { t.contains($0) }) && btn.isEnabled {
                            let texts = self.allTextStrings(in: content).joined(separator: " | ")
                            timer.invalidate()
                            btn.performClick(nil)
                            onDismissed(texts)
                            return
                        }
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func allButtons(in view: NSView) -> [NSButton] {
        var result: [NSButton] = []
        if let btn = view as? NSButton { result.append(btn) }
        for sub in view.subviews {
            result.append(contentsOf: allButtons(in: sub))
        }
        return result
    }

    private func allWebViews(in view: NSView) -> [WKWebView] {
        var result: [WKWebView] = []
        if let web = view as? WKWebView { result.append(web) }
        for sub in view.subviews {
            result.append(contentsOf: allWebViews(in: sub))
        }
        return result
    }

    private func allTextStrings(in view: NSView) -> [String] {
        var result: [String] = []
        if let tf = view as? NSTextField, !tf.stringValue.isEmpty {
            result.append(tf.stringValue)
        }
        if let tv = view as? NSTextView, !tv.string.isEmpty {
            result.append(tv.string)
        }
        for sub in view.subviews {
            result.append(contentsOf: allTextStrings(in: sub))
        }
        return result
    }

    private func findWindowWithButton(matching titles: [String], timeout: TimeInterval = 12.0) async -> (NSWindow, NSButton)? {
        let lowered = titles.map { $0.lowercased() }
        var match: (NSWindow, NSButton)?
        let found = await waitUntil(timeout: timeout) {
            for win in NSApp.windows {
                guard win.isVisible, let content = win.contentView else { continue }
                for btn in self.allButtons(in: content) {
                    let t = btn.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if lowered.contains(where: { t.contains($0) }) && btn.isEnabled {
                        match = (win, btn)
                        return true
                    }
                }
            }
            return false
        }
        return found ? match : nil
    }

    private func describeViews(_ view: NSView, depth: Int = 0) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        var lines = ["\(indent)\(type(of: view)) frame=\(view.frame)"]
        for sub in view.subviews {
            lines.append(contentsOf: describeViews(sub, depth: depth + 1))
        }
        return lines
    }

    private func readWebViewText(_ web: WKWebView) async -> String {
        await withCheckedContinuation { cont in
            web.createWebArchiveData { result in
                switch result {
                case .success(let data):
                    if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                       let mainRes = plist["WebMainResource"] as? [String: Any],
                       let resData = mainRes["WebResourceData"] as? Data,
                       let html = String(data: resData, encoding: .utf8) {
                        cont.resume(returning: html)
                        return
                    }
                    cont.resume(returning: "")
                case .failure(let err):
                    fputs("[QA_SPARKLE INFO] WKWebView webArchive error=\(err.localizedDescription)\n", stderr)
                    cont.resume(returning: "")
                }
            }
        }
    }

    private func dumpWindows(_ tag: String) {
        let desc = NSApp.windows.map { win -> String in
            let btns = win.contentView.map { allButtons(in: $0).map { "\($0.title)(enabled=\($0.isEnabled))" } } ?? []
            let texts = win.contentView.map { allTextStrings(in: $0) } ?? []
            return "  win=\(type(of: win)) visible=\(win.isVisible) title='\(win.title)' btns=\(btns) texts=\(texts)"
        }.joined(separator: "\n")
        fputs("[QA_SPARKLE WINDOWS \(tag)]\n\(desc)\n", stderr)
    }

    private func runNotesDeferError(baseURL: String) async {
        let mgr = UpdateManager.shared
        check(mgr.hasValidPublicEDKey, "QA bundle has valid SUPublicEDKey")
        check(!mgr.privateChannelEnabled, "private channel is opt-in and defaults to false")
        check(!mgr.automaticChecksEnabled && !mgr.automaticDownloadsEnabled, "automatic checks/downloads default to false")
        check(mgr.activeChannel == .unconfigured && !mgr.isFeedConfigured, "unconfigured bundle has no active feed before opt-in")

        // Validate strict URL policy on private channel
        for badURL in [
            "http://example.com/appcast.xml",
            "http://192.168.1.25:8787/appcast.xml",
            "http://127.0.0.1/appcast.xml",
            "file:///tmp/appcast.xml",
            "https://user:pass@example.test/appcast.xml",
        ] {
            check(!mgr.setPrivateFeedURL(badURL), "rejects insecure/invalid private URL: \(badURL)")
        }

        // Enable opt-in private local channel
        let validFeed = "\(baseURL)/appcast-valid.xml"
        check(mgr.setPrivateFeedURL(validFeed), "accepts loopback private feed URL")
        mgr.privateChannelEnabled = true
        check(mgr.privateChannelEnabled && mgr.activeChannel == .privateLocal && mgr.isFeedConfigured,
              "opt-in activates privateLocal channel")

        // 1. Check for updates -> verify HTML release notes -> Defer ("Recordármelo" / "Remind Me Later")
        mgr.checkForUpdates()
        guard let (alertWin, deferBtn) = await findWindowWithButton(matching: ["recordármelo", "remind me later"]) else {
            check(false, "SUUpdateAlert appeared with defer button")
            return
        }
        let buttons = alertWin.contentView.map { allButtons(in: $0).map(\.title) } ?? []
        fputs("[QA_SPARKLE INFO] SUUpdateAlert buttons=\(buttons)\n", stderr)
        check(buttons.contains(where: { $0.lowercased().contains("instalar") || $0.lowercased().contains("install") }),
              "SUUpdateAlert shows install button")
        check(buttons.contains(where: { $0.lowercased().contains("no instalar") || $0.lowercased().contains("skip") }),
              "SUUpdateAlert shows skip button")

        // Inspect release notes inside WKWebView
        let webViews = alertWin.contentView.map { allWebViews(in: $0) } ?? []
        var notesBody = ""
        if let web = webViews.first {
            for _ in 0..<30 {
                notesBody = await readWebViewText(web)
                if notesBody.contains("Vertical B49 Notes") { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        } else if let content = alertWin.contentView {
            fputs("[QA_SPARKLE INFO] No WKWebView in SUUpdateAlert; hierarchy:\n\(describeViews(content).joined(separator: "\n"))\n", stderr)
            notesBody = allTextStrings(in: content).joined(separator: "\n")
        }
        fputs("[QA_SPARKLE INFO] webViews=\(webViews.count) Release notes text=\(notesBody.replacingOccurrences(of: "\n", with: " "))\n", stderr)
        check(notesBody.contains("Vertical B49 Notes") && notesBody.contains("Release notes rendered"),
              "Sparkle renders HTML release notes from appcast")

        deferBtn.performClick(nil)
        let deferredOK = await waitUntil(timeout: 5.0) {
            if case .deferred = mgr.phase { return true }
            return false
        }
        check(deferredOK, "clicking Remind Me Later sets phase to .deferred (status=\(mgr.statusMessage))")
        _ = await waitUntil(timeout: 5.0) { !alertWin.isVisible && !(mgr.qaUpdater()?.sessionInProgress ?? true) }

        // 2. Error: Malformed XML
        fputs("[QA_SPARKLE STEP] malformed XML\n", stderr)
        check(mgr.setPrivateFeedURL("\(baseURL)/appcast-bad-xml.xml"), "configure bad-xml feed")
        var badXMLAlert: String?
        scheduleModalAutoDismiss(matching: ["aceptar", "ok", "cancelar actualización", "cancel update"], timeout: 10.0) { badXMLAlert = $0 }
        mgr.checkForUpdates()
        _ = await waitUntil(timeout: 10.0) { badXMLAlert != nil }
        if badXMLAlert == nil { dumpWindows("bad-xml") }
        check(badXMLAlert != nil, "malformed XML triggers Sparkle error alert")
        let badXMLPhaseOK = await waitUntil(timeout: 4.0) {
            if case .error = mgr.phase { return true }
            return false
        }
        check(badXMLPhaseOK, "malformed XML sets .error phase (status=\(mgr.statusMessage))")
        _ = await waitUntil(timeout: 5.0) { !(mgr.qaUpdater()?.sessionInProgress ?? true) }

        // 3. Error: HTTP 404 feed
        fputs("[QA_SPARKLE STEP] HTTP 404\n", stderr)
        check(mgr.setPrivateFeedURL("\(baseURL)/missing-404.xml"), "configure 404 feed")
        var notFoundAlert: String?
        scheduleModalAutoDismiss(matching: ["aceptar", "ok", "cancelar actualización", "cancel update"], timeout: 10.0) { notFoundAlert = $0 }
        mgr.checkForUpdates()
        _ = await waitUntil(timeout: 10.0) { notFoundAlert != nil }
        if notFoundAlert == nil { dumpWindows("http-404") }
        check(notFoundAlert != nil, "HTTP 404 feed triggers Sparkle error alert")
        let notFoundPhaseOK = await waitUntil(timeout: 4.0) {
            if case .error = mgr.phase { return true }
            return false
        }
        check(notFoundPhaseOK, "HTTP 404 feed sets .error phase (status=\(mgr.statusMessage))")
        _ = await waitUntil(timeout: 5.0) { !(mgr.qaUpdater()?.sessionInProgress ?? true) }

        // 4. Error: Invalid EdDSA signature on update ZIP
        fputs("[QA_SPARKLE STEP] bad EdDSA signature\n", stderr)
        check(mgr.setPrivateFeedURL("\(baseURL)/appcast-bad-sig.xml"), "configure bad-sig feed")
        mgr.checkForUpdates()
        if let (_, installBtn) = await findWindowWithButton(matching: ["instalar actualización", "install update"]) {
            var sigErrorAlert: String?
            scheduleModalAutoDismiss(matching: ["aceptar", "ok", "cancelar actualización", "cancel update"], timeout: 15.0) { sigErrorAlert = $0 }
            installBtn.performClick(nil)
            _ = await waitUntil(timeout: 15.0) { sigErrorAlert != nil }
            fputs("[QA_SPARKLE INFO] bad-sig alert=\(sigErrorAlert ?? "nil")\n", stderr)
            check(sigErrorAlert != nil, "invalid EdDSA signature triggers Sparkle error alert")
            let sigPhaseOK = await waitUntil(timeout: 4.0) {
                if case .error = mgr.phase { return true }
                return false
            }
            check(sigPhaseOK, "invalid EdDSA signature sets .error phase (status=\(mgr.statusMessage))")
        } else {
            check(false, "SUUpdateAlert appeared for bad-sig test")
        }
        _ = await waitUntil(timeout: 5.0) { !(mgr.qaUpdater()?.sessionInProgress ?? true) }

        // 5. Up-to-date check (B48 vs B48)
        fputs("[QA_SPARKLE STEP] up-to-date\n", stderr)
        check(mgr.setPrivateFeedURL("\(baseURL)/appcast-uptodate.xml"), "configure up-to-date feed")
        var upToDateAlert: String?
        scheduleModalAutoDismiss(matching: ["aceptar", "ok", "cancelar actualización", "cancel update"], timeout: 10.0) { upToDateAlert = $0 }
        mgr.checkForUpdates()
        _ = await waitUntil(timeout: 10.0) { upToDateAlert != nil }
        check(upToDateAlert != nil, "up-to-date check shows Sparkle alert")
        let upToDatePhaseOK = await waitUntil(timeout: 4.0) { mgr.phase == .upToDate }
        check(upToDatePhaseOK && mgr.statusMessage == tr("Vertical está actualizado."),
              "up-to-date sets .upToDate without being overwritten by didAbortWithError (status=\(mgr.statusMessage))")
        _ = await waitUntil(timeout: 5.0) { !(mgr.qaUpdater()?.sessionInProgress ?? true) }

        // 6. Skip version ("No instalar esta versión" / "Skip This Version")
        check(mgr.setPrivateFeedURL(validFeed), "restore valid feed for Skip check")
        mgr.checkForUpdates()
        if let (skipWin, skipBtn) = await findWindowWithButton(matching: ["no instalar esta versión", "skip this version"]) {
            skipBtn.performClick(nil)
            let skippedOK = await waitUntil(timeout: 5.0) {
                if case .skipped = mgr.phase { return true }
                return false
            }
            check(skippedOK, "clicking Skip This Version sets phase to .skipped (status=\(mgr.statusMessage))")
            _ = await waitUntil(timeout: 5.0) { !skipWin.isVisible && !(mgr.qaUpdater()?.sessionInProgress ?? true) }
        } else {
            check(false, "SUUpdateAlert appeared for Skip check")
        }
        // Reset ephemeral QA UserDefaults domain so subsequent isolated QA phases start clean.
        if let bid = Bundle.main.bundleIdentifier, bid.hasPrefix("com.vertical.webkit.qa.") {
            UserDefaults.standard.removePersistentDomain(forName: bid)
            UserDefaults.standard.synchronize()
        }
    }

    private func runInstallAndRelaunch(feedURL: String) async {
        let mgr = UpdateManager.shared
        // Seed isolated session.json and verify onWillRelaunchForUpdate flushes cleanly
        var relaunchFlushed = false
        mgr.onWillRelaunchForUpdate = {
            if let sessionFile = BrowserProfile.current.sessionFile {
                let dir = sessionFile.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let payload = "{\"qaSparkleSession\":\"preserved-across-relaunch\",\"buildBefore\":\"\(mgr.buildVersion)\"}"
                try? Data(payload.utf8).write(to: sessionFile)
            }
            relaunchFlushed = true
        }

        check(mgr.setPrivateFeedURL(feedURL), "set private feed for install-relaunch")
        mgr.privateChannelEnabled = true
        mgr.checkForUpdates()

        guard let (_, installBtn) = await findWindowWithButton(matching: ["instalar actualización", "install update"]) else {
            check(false, "SUUpdateAlert appeared for install-relaunch")
            return
        }
        installBtn.performClick(nil)

        guard let (_, relaunchBtn) = await findWindowWithButton(matching: ["instalar y volver a abrir", "install and relaunch"], timeout: 25.0) else {
            check(false, "SUStatus showed Install and Relaunch button")
            return
        }
        check(mgr.phase == .readyToInstall(version: "0.1.0"), "phase reached .readyToInstall before clicking Install and Relaunch")
        fputs("[QA_SPARKLE INFO] Clicking Install and Relaunch now...\n", stderr)
        relaunchBtn.performClick(nil)

        let relaunchStarted = await waitUntil(timeout: 20.0) { relaunchFlushed }
        check(relaunchStarted, "updaterWillRelaunchApplication flushed isolated session before exit")
        // Keep runloop alive briefly so Sparkle's termination sequence completes naturally.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }

    private func runInstallOnQuit(feedURL: String) async {
        let mgr = UpdateManager.shared
        check(mgr.setPrivateFeedURL(feedURL), "set private feed for install-on-quit")
        mgr.privateChannelEnabled = true
        mgr.automaticChecksEnabled = true
        mgr.automaticDownloadsEnabled = true

        guard let updater = mgr.qaUpdater() else {
            check(false, "qaUpdater available")
            return
        }
        updater.checkForUpdatesInBackground()

        let staged = await waitUntil(timeout: 25.0) {
            mgr.pendingInstallOnQuitVersion == "0.1.0" && mgr.phase == .readyToInstallOnQuit(version: "0.1.0")
        }
        check(staged, "background update staged for install on quit (phase=\(mgr.phase), pending=\(mgr.pendingInstallOnQuitVersion ?? "nil"))")
        // Terminate normally; Sparkle Autoupdate installs the update after this process exits.
    }

    private func runReadyDismiss(feedURL: String) async {
        let mgr = UpdateManager.shared
        check(mgr.setPrivateFeedURL(feedURL), "set private feed for ready-dismiss")
        mgr.privateChannelEnabled = true
        mgr.checkForUpdates()

        guard let (_, installBtn) = await findWindowWithButton(matching: ["instalar actualización", "install update"]) else {
            check(false, "SUUpdateAlert appeared for ready-dismiss")
            return
        }
        installBtn.performClick(nil)

        guard let (statusWin, _) = await findWindowWithButton(matching: ["instalar y volver a abrir", "install and relaunch"], timeout: 25.0) else {
            check(false, "SUStatus appeared with Install and Relaunch")
            return
        }
        let statusButtons = statusWin.contentView.map { allButtons(in: $0).map(\.title) } ?? []
        fputs("[QA_SPARKLE INFO] SUStatus Ready-to-Install buttons=\(statusButtons)\n", stderr)
        // Close the SUStatus window to verify Sparkle keeps the extracted update staged to install on quit
        statusWin.close()
        let stagedAfterClose = await waitUntil(timeout: 5.0) {
            !statusWin.isVisible && mgr.pendingInstallOnQuitVersion == "0.1.0" && mgr.phase == .readyToInstall(version: "0.1.0")
        }
        fputs("[QA_SPARKLE INFO] After closing SUStatus: phase=\(mgr.phase) pendingOnQuit=\(mgr.pendingInstallOnQuitVersion ?? "nil") status=\(mgr.statusMessage)\n", stderr)
        check(stagedAfterClose, "closing Ready-to-Install window keeps update staged to install on quit")
        if let bid = Bundle.main.bundleIdentifier, bid.hasPrefix("com.vertical.webkit.qa.") {
            UserDefaults.standard.removePersistentDomain(forName: bid)
            UserDefaults.standard.synchronize()
        }
    }
}
#endif
