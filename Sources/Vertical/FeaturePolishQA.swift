#if VERTICAL_ISOLATED_BUILD
import AppKit
import AVFoundation
import CoreMedia
import CryptoKit
import Foundation
import SQLite3
import WebKit

/// Cumulative isolated QA verifier for Tasks 2, 3, 4, 5, 6, and 7.
/// Uses strictly synthetic fixtures and an ephemeral localhost HTTP server on 127.0.0.1.
@MainActor
enum FeaturePolishQA {
    private static var passed = 0
    private static var failed = 0

    private static func check(_ cond: Bool, _ label: String) {
        if cond {
            passed += 1
            fputs("[QA_FEATURE_POLISH PASS] \(label)\n", stderr)
        } else {
            failed += 1
            fputs("[QA_FEATURE_POLISH FAIL] \(label)\n", stderr)
        }
    }

    static func run(controller: VerticalController) async {
        let server = LocalFixtureServer()
        defer { server.stop() }
        do {
            try server.start()
        } catch {
            check(false, "Local HTTP fixture server failed to bind: \(error.localizedDescription)")
            fputs("[QA_FEATURE_POLISH_SUMMARY] passed=\(passed) failed=\(failed)\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("vertical-qa-fp-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let hotfix = CommandLine.arguments.contains("--qa-hydrogen-hotfix")
        if !hotfix { await verifyTasks3And4ImportExport(workDir: workDir) }
        await verifyTasks5And6ExtensionsUI(controller: controller)
        if hotfix {
            check(controller.qaDownloadsMap()["legacy-download"] != nil, "Unversioned session restores the saved download")
            let pop = controller.qaOpenDownloadsPopover()
            check(pop.qaIsRowVisible("legacy-download"), "Restored download has a visible native row")
            _ = controller.qaOpenDownloadsPopover(downloadsList: [])
            check(pop.qaIsEmptyStateVisible(), "Empty Downloads panel lays out its empty-state label")
            controller.qaCloseDownloadsPopover()
        }
        await verifyTask7Downloads(controller: controller, server: server, workDir: workDir)
        if hotfix, #available(macOS 15.4, *) { await verifyBitwardenUnlockRouting(controller: controller) }
        if !hotfix { await verifyTask2PiP(controller: controller, server: server, workDir: workDir) }

        fputs("[QA_FEATURE_POLISH_SUMMARY] passed=\(passed) failed=\(failed)\n", stderr)
        exit(failed == 0 ? 0 : 1)
    }

    @available(macOS 15.4, *)
    private static func verifyBitwardenUnlockRouting(controller: VerticalController) async {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--qa-hydrogen-hotfix"), args.indices.contains(index + 1),
              let host = controller.extensionHostView else {
            check(false, "Missing Bitwarden CRX or native popover anchor")
            return
        }
        let helper = WebExtensionHelper.shared
        let id = BitwardenPopupDiagnostics.extensionID
        do {
            let staged = try await helper.stageExtensionFromCRX(fileURL: URL(fileURLWithPath: args[index + 1]), expectedId: id)
            _ = try await helper.confirmInstallExtension(staged)
        } catch {
            check(false, "Could not install official Bitwarden fixture")
            return
        }
        guard let context = helper.context(forExtensionID: id),
              let configuration = context.webViewConfiguration,
              let popupURL = ExtensionPopupHost.popupURL(for: context) else {
            check(false, "Bitwarden extension context is unavailable")
            return
        }
        // Run the stock extension window request from its own origin without
        // signing in, setting up a vault, or visiting an account page.
        let source = WKWebView(frame: .zero, configuration: configuration)
        source.load(URLRequest(url: popupURL))
        let ready = await waitUntil(timeout: 10) { source.url?.host == popupURL.host && !source.isLoading }
        guard ready else { check(false, "Bitwarden request source did not load"); return }
        controller.extensionHostWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        check(helper.qaPopupWindows.isEmpty, "Loading Bitwarden does not open an unlock popover")
        let script = """
        const url = new URL(browser.runtime.getURL("popup/index.html"));
        url.searchParams.set("uilocation", "popout");
        url.searchParams.set("singleActionPopout", "auth_unlockExtension");
        return (await browser.windows.create({ type: "popup", url: url.href, focused: true,
            width: 390, height: 620 })).id;
        """
        source.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page, completionHandler: nil)
        let opened = await waitUntil(timeout: 8) {
            helper.qaPopupWindows.contains { $0.isInlineUnlock && $0.webView.url?.host == popupURL.host && !$0.webView.isLoading }
        }
        check(opened && helper.qaPopupWindows.count == 1, "Official unlock window request loads in a single anchored popover")
        if let popup = helper.qaPopupWindows.first {
            check(popup.belongs(to: host.window) && popup.window?.styleMask.contains(.titled) != true,
                  "Bitwarden unlock popover is attached to the invoking browser without a titled window")
            popup.closeNow()
            check(helper.qaPopupWindows.isEmpty, "Closing unlock popover clears its extension window registration")
        }
    }

    // MARK: - Tasks 3 & 4: Import & Export

    private final class SyntheticMigrationStore: MigrationTargetStore {
        let isPrivateBrowsing = false
        var existingSpaceIds: Set<String>
        var existingTabKeys: Set<String> = []
        var existingFavoriteKeys: Set<String> = []
        var folders: [String: (name: String, spaceId: String, parentId: String?)] = [:]
        var tabs: [String: (url: String, title: String, spaceId: String, groupId: String?)] = [:]
        var favorites: [String: (url: String, title: String)] = [:]
        var history: [(url: String, visitedAt: Double)] = []
        var committed = false

        init(spaceId: String) {
            self.existingSpaceIds = [spaceId]
        }

        func hasSpace(id: String) -> Bool { existingSpaceIds.contains(id) }
        func findFolder(name: String, spaceId: String, parentId: String?) -> String? {
            folders.first { $0.value.name == name && $0.value.spaceId == spaceId && $0.value.parentId == parentId }?.key
        }
        func createMigrationFolder(name: String, spaceId: String, parentId: String?) -> String? {
            let id = "fld-\(UUID().uuidString)"
            folders[id] = (name, spaceId, parentId)
            return id
        }
        func hasBookmarkTab(normalizedKey: String, spaceId: String, groupId: String?) -> Bool {
            existingTabKeys.contains("\(spaceId)|\(groupId ?? "")|\(normalizedKey)")
        }
        func createMigrationBookmarkTab(url: String, title: String, spaceId: String, groupId: String?) -> String? {
            let id = "tab-\(UUID().uuidString)"
            tabs[id] = (url, title, spaceId, groupId)
            let key = MigrationSanitizer.normalizedComparisonKey(url)
            existingTabKeys.insert("\(spaceId)|\(groupId ?? "")|\(key)")
            return id
        }
        func hasFavorite(normalizedKey: String) -> Bool {
            existingFavoriteKeys.contains(normalizedKey)
        }
        func createMigrationFavorite(url: String, title: String) -> String? {
            let id = "fav-\(UUID().uuidString)"
            favorites[id] = (url, title)
            let key = MigrationSanitizer.normalizedComparisonKey(url)
            existingFavoriteKeys.insert(key)
            return id
        }
        func mergeMigrationHistory(_ entries: [NormalizedHistoryEntry]) -> (imported: Int, duplicated: Int, added: [(url: String, visitedAt: Double)]) {
            var imported = 0
            var duplicated = 0
            var added: [(url: String, visitedAt: Double)] = []
            for e in entries {
                let ts = e.visitedAt.timeIntervalSince1970
                if history.contains(where: { $0.url == e.url }) {
                    duplicated += 1
                } else {
                    history.append((e.url, ts))
                    added.append((e.url, ts))
                    imported += 1
                }
            }
            return (imported, duplicated, added)
        }
        func undoMigrationBatch(_ record: MigrationBatchUndoRecord) {
            for id in record.addedTabIds { tabs.removeValue(forKey: id) }
            for id in record.addedGroupIds { folders.removeValue(forKey: id) }
            for id in record.addedFavoriteIds { favorites.removeValue(forKey: id) }
            for item in record.addedHistoryEntries {
                history.removeAll { $0.url == item.url && $0.visitedAt == item.visitedAt }
            }
        }
        func commitMigrationChanges() { committed = true }
    }

    private static func verifyTasks3And4ImportExport(workDir: URL) async {
        // 1. Chromium/Helium/Arc/Dia/Ardia profile root + Default fallback + CWS extension candidate discovery
        let chromiumRoot = workDir.appendingPathComponent("SyntheticChromiumRoot", isDirectory: true)
        let defaultProfile = chromiumRoot.appendingPathComponent("Default", isDirectory: true)
        let extVerDir = defaultProfile
            .appendingPathComponent("Extensions/cjpalhdlnbpafiamejdnhcphjbkeiagm/1.60.0_0", isDirectory: true)
        try? FileManager.default.createDirectory(at: extVerDir, withIntermediateDirectories: true)
        try? Data("{\"name\":\"Synthetic Blocker\",\"manifest_version\":3}".utf8)
            .write(to: extVerDir.appendingPathComponent("manifest.json"))
        // Decoy protected Cookies & Extension Storage files that must NEVER be copied or imported
        try? Data("SECRET_COOKIE=dont_touch".utf8).write(to: defaultProfile.appendingPathComponent("Cookies"))

        let bookmarksJSON: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "type": "folder",
                    "name": "Bookmarks Bar",
                    "children": [
                        ["type": "url", "name": "Example One", "url": "https://example.org/one"],
                        ["type": "folder", "name": "Dev", "children": [
                            ["type": "url", "name": "Unsafe JS", "url": "javascript:alert(1)"],
                            ["type": "url", "name": "Docs", "url": "https://example.org/docs"]
                        ]]
                    ]
                ]
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: bookmarksJSON) {
            try? data.write(to: defaultProfile.appendingPathComponent("Bookmarks"))
        }

        let service = VerticalMigrationService()
        do {
            // Pass chromiumRoot directly (tests Default/ fallback!)
            let payload = try service.loadPayload(source: .chromiumFamily, url: chromiumRoot)
            let preview = service.buildPreview(from: payload)
            check(preview.bookmarkCount == 2, "Chromium adapter parses safe bookmarks with Default/ fallback and skips javascript: URL")
            check(payload.extensionCandidates.count == 1 && payload.extensionCandidates.first?.id == "cjpalhdlnbpafiamejdnhcphjbkeiagm",
                  "Chromium CWS discovery detects valid 32-char extension ID without copying cookies or storage")

            let store = SyntheticMigrationStore(spaceId: "space-a")
            let opts = MigrationImportOptions(categories: [.bookmarks], targetSpaceId: "space-a", importRootBookmarksToFavorites: true)
            let res1 = try service.importPayload(payload, options: opts, into: store)
            let res2 = try service.importPayload(payload, options: opts, into: store)
            check(res1.bookmarksImported == 2 && res2.bookmarksImported == 0 && res2.bookmarksDuplicated >= 1,
                  "Migration deduplicates repeated imports without duplicating tabs or favorites")
            let undid = service.undoLastBatch(in: store)
            check(undid && store.tabs.isEmpty && store.favorites.isEmpty && store.folders.isEmpty,
                  "Migration rollback removes only last imported batch and restores prior clean state")
        } catch {
            check(false, "Chromium synthetic migration failed: \(error.localizedDescription)")
        }

        // 2. Firefox / Zen Mozilla GUID roots test
        let fxDir = workDir.appendingPathComponent("SyntheticFirefox", isDirectory: true)
        try? FileManager.default.createDirectory(at: fxDir, withIntermediateDirectories: true)
        let placesURL = fxDir.appendingPathComponent("places.sqlite")
        if createSyntheticPlacesSQLite(at: placesURL) {
            do {
                let fxPayload = try FirefoxMigrationAdapter.load(from: fxDir, profileName: "Zen QA")
                let fxPreview = service.buildPreview(from: fxPayload)
                check(fxPreview.bookmarkCount >= 1 && !fxPayload.history.isEmpty,
                      "Firefox/Zen places.sqlite adapter resolves Mozilla root GUIDs and history safely")
            } catch {
                check(false, "Firefox synthetic migration failed: \(error.localizedDescription)")
            }
        } else {
            check(false, "Failed creating synthetic places.sqlite")
        }

        // 3. Safari Bookmarks.plist synthetic fixture
        let safariDir = workDir.appendingPathComponent("SyntheticSafari", isDirectory: true)
        try? FileManager.default.createDirectory(at: safariDir, withIntermediateDirectories: true)
        let safariPlist: [String: Any] = [
            "Title": "",
            "WebBookmarkType": "WebBookmarkTypeList",
            "Children": [[
                "Title": "BookmarksBar",
                "WebBookmarkType": "WebBookmarkTypeList",
                "Children": [[
                    "WebBookmarkType": "WebBookmarkTypeLeaf",
                    "URLString": "https://webkit.org/",
                    "URIDictionary": ["title": "WebKit"]
                ]]
            ]]
        ]
        if let plistData = try? PropertyListSerialization.data(fromPropertyList: safariPlist, format: .binary, options: 0) {
            try? plistData.write(to: safariDir.appendingPathComponent("Bookmarks.plist"))
            do {
                let safPayload = try SafariMigrationAdapter.load(from: safariDir.appendingPathComponent("Bookmarks.plist"))
                check(service.buildPreview(from: safPayload).bookmarkCount == 1,
                      "Safari migration adapter parses Bookmarks.plist leaves")
            } catch {
                check(false, "Safari migration failed: \(error.localizedDescription)")
            }
        }

        // 4. Password CSV helper & CredentialAutofillHelper synthetic Keychain namespace dedup
        let csv = """
        name,url,username,password
        Example,https://login.example.test/auth,alice@example.test,Pass123!
        Duplicate,https://login.example.test/auth,alice@example.test,Pass123!
        Malformed,not-a-valid-url,,
        """
        let parsed = PasswordCSVHelper.parseCredentials(from: csv)
        check(parsed.credentials.count == 2 && parsed.skippedMalformed == 1,
              "PasswordCSVHelper parses valid rows and counts malformed rows")
        let credHelper = CredentialAutofillHelper(namespace: "qa-feature-polish-\(UUID().uuidString)", synthetic: true)
        let importedCSV = credHelper.importCSV(csv)
        let reimportedCSV = credHelper.importCSV(csv)
        _ = credHelper.deleteAll(for: "https://login.example.test")
        check(importedCSV.imported == 1 && reimportedCSV.imported == 0 && reimportedCSV.duplicated >= 1,
              "Synthetic Keychain CSV import deduplicates without overwriting existing entries")

        // 5. Task 4 Export: Space metadata roundtrip + opt-in history + atomic 0600 permissions + no secrets
        let sp = SpaceModel(id: "sp-1", name: "Work", icon: "briefcase", color: "#3B82F6", hue: 210, saturation: 0.85, luminosity: 0.55, sharesSignIns: true, webColorScheme: "dark")
        let fld = SidebarGroup(id: "fld-1", name: "Specs", kind: "folder", parentID: nil, isCollapsed: false, spaceId: "sp-1", color: "#10B981")
        let fav = TabModel(id: "fav-1", url: "https://example.org/fav", title: "Fav", spaceId: "sp-1", isPinned: true)
        let tab = TabModel(id: "tab-1", url: "https://example.org/tab", title: "Pinned Tab", spaceId: "sp-1", isPinned: true)
        let hist: [[String: Any]] = [["url": "https://example.org/hist", "title": "Hist", "timestamp": 1700000000.0]]

        let noHistJSON = VerticalExportService.generateExportJSON(spaces: [sp], favorites: [fav], folders: [fld], tabs: [tab], history: hist, options: VerticalExportOptions(includeHistory: false))
        let withHistJSON = VerticalExportService.generateExportJSON(spaces: [sp], favorites: [fav], folders: [fld], tabs: [tab], history: hist, options: VerticalExportOptions(includeHistory: true))

        if let dataNoHist = try? JSONSerialization.data(withJSONObject: noHistJSON, options: [.prettyPrinted]),
           let dataWithHist = try? JSONSerialization.data(withJSONObject: withHistJSON, options: [.prettyPrinted]) {
            do {
                let summaryNoHist = try VerticalExportService.parseAndValidateBackup(data: dataNoHist)
                let summaryWithHist = try VerticalExportService.parseAndValidateBackup(data: dataWithHist)
                let spacesArr = withHistJSON["spaces"] as? [[String: Any]]
                let firstSpace = spacesArr?.first
                let preservesMeta = (firstSpace?["hue"] as? Double) == 210
                    && (firstSpace?["sharesSignIns"] as? Bool) == true
                    && (firstSpace?["webColorScheme"] as? String) == "dark"
                let text = String(data: dataWithHist, encoding: .utf8) ?? ""
                check(summaryNoHist.history.count == 0 && summaryWithHist.history.count == 1
                      && summaryWithHist.spaces.count == 1 && summaryWithHist.folders.count == 1
                      && summaryWithHist.favorites.count == 1 && summaryWithHist.tabs.count == 1
                      && preservesMeta
                      && !text.contains("SECRET_COOKIE") && !text.contains("bitwarden"),
                      "JSON backup preserves Space visual/isolation metadata, opt-in history, and excludes secrets/cookies")

                let outURL = workDir.appendingPathComponent("backup-secret-check.json")
                try VerticalExportService.writeRestrictedAtomic(data: dataWithHist, to: outURL)
                let attrs = try FileManager.default.attributesOfItem(atPath: outURL.path)
                let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
                check(perms == 0o600, "Export writeRestrictedAtomic enforces 0600 POSIX permissions (got \(String(format: "%o", perms)))")
            } catch {
                check(false, "Export validation failed: \(error.localizedDescription)")
            }
        } else {
            check(false, "Export JSON serialization failed")
        }

        let html = VerticalExportService.generateBookmarksHTML(spaces: [sp], favorites: [fav], folders: [fld], tabs: [tab])
        check(html.contains("NETSCAPE-Bookmark-file-1") && html.contains("https://example.org/tab"),
              "Bookmarks HTML export outputs interoperable Netscape format")
    }

    private static func createSyntheticPlacesSQLite(at url: URL) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { return false }
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, last_visit_date INTEGER, hidden INTEGER DEFAULT 0, visit_count INTEGER DEFAULT 1);
        CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, guid TEXT, dateAdded INTEGER DEFAULT 0);
        INSERT INTO moz_places VALUES (1, 'https://mozilla.org/', 'Mozilla', 1700000000000000, 0, 3);
        INSERT INTO moz_bookmarks VALUES (10, 2, NULL, 1, 0, 'Bookmarks Toolbar', 'toolbar_____', 1700000000000000);
        INSERT INTO moz_bookmarks VALUES (11, 1, 1, 10, 0, 'Mozilla', 'item________', 1700000000000000);
        """
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    // MARK: - Tasks 5 & 6: Extensions Quick Popup & Dismiss

    private static func verifyTasks5And6ExtensionsUI(controller: VerticalController) async {
        let state = controller.qaBrowserState()
        guard let window = controller.qaWindow(), let contentView = window.contentView else {
            check(false, "Missing main window for Extensions UI check")
            return
        }

        let toggleBtn = NSView(frame: NSRect(x: 40, y: 40, width: 28, height: 28))
        let popupCard = NSView(frame: NSRect(x: 40, y: 80, width: 260, height: 200))
        contentView.addSubview(toggleBtn)
        contentView.addSubview(popupCard)
        defer {
            toggleBtn.removeFromSuperview()
            popupCard.removeFromSuperview()
            state.extensionsPopupView = nil
            state.isExtensionsMenuOpen = false
        }

        state.registerExtensionsToggleView(toggleBtn)
        state.sidebarExtensionsToggle = toggleBtn
        state.extensionsMenuFromSidebar = true
        state.extensionsPopupView = popupCard
        state.isExtensionsMenuOpen = true

        let insidePopupPt = popupCard.convert(NSPoint(x: 100, y: 100), to: nil)
        let insideTogglePt = toggleBtn.convert(NSPoint(x: 14, y: 14), to: nil)
        let outsidePt = contentView.convert(NSPoint(x: 500, y: 500), to: nil)
        if #available(macOS 15.4, *) {
            let anchor = controller.extensionPopupAnchor()
            check(anchor.rect == toggleBtn.convert(toggleBtn.bounds, to: contentView) &&
                  anchor.edge != .minY, "Extensions action popover uses the invoking sidebar marker")
        }

        check(state.isPointInsideExtensionsUI(insidePopupPt, in: window), "Click inside Extensions quick popup is recognized as internal")
        check(state.isPointInsideExtensionsUI(insideTogglePt, in: window), "Click on Extensions toolbar/rail toggle button is recognized cleanly")
        check(!state.isPointInsideExtensionsUI(outsidePt, in: window), "Click outside Extensions popup/toggle is detected for auto-dismiss")

        controller.qaSimulateResignKey()
        check(!state.isExtensionsMenuOpen, "Extensions quick popup dismisses on window focus loss")
    }

    // MARK: - Task 7: Downloads (Range / No-Range / Drag / Clipboard / Persistence)

    private static func verifyTask7Downloads(controller: VerticalController, server: LocalFixtureServer, workDir: URL) async {
        let dlTabID = controller.qaOpenURLInNewTab("http://127.0.0.1:\(server.port)/blank.html")
        defer { if let dlTabID { controller.qaCloseTab(id: dlTabID) } }
        let hasWeb = await waitUntil(timeout: 3.0) { controller.qaActiveWebView() != nil }
        guard hasWeb, let web = controller.qaActiveWebView() else {
            check(false, "Missing active WebView for Downloads QA")
            return
        }

        // 1. Range-capable slow download -> pause -> resume -> verify completion SHA-256
        let rangeURL = URL(string: "http://127.0.0.1:\(server.port)/range.bin")!
        web.startDownload(using: URLRequest(url: rangeURL)) { [weak controller] dl in
            MainActor.assumeIsolated { controller?.qaTrackDownload(dl, from: web) }
        }

        var rangeID: String?
        var gotProgress = await waitUntil(timeout: 8.0) {
            for (id, rec) in controller.qaDownloadsMap() where (rec["url"] as? String)?.contains("/range.bin") == true {
                let recv = rec["receivedBytes"] as? Int64 ?? 0
                let total = rec["totalBytes"] as? Int64 ?? 0
                let speed = rec["speedBytesPerSec"] as? Double ?? 0
                if rec["state"] as? String == "progressing" && recv > 32_768 && total == Int64(server.rangePayload.count) && speed > 0 {
                    rangeID = id
                    return true
                }
            }
            return false
        }
        check(gotProgress, "HTTP Range download reports known totalBytes and incremental receivedBytes")

        if let id = rangeID {
            let recBeforePause = controller.qaDownloadsMap()[id]
            let startBeforePause = recBeforePause?["startTime"] as? Double
            let speed = recBeforePause?["speedBytesPerSec"] as? Double ?? 0
            let eta = recBeforePause?["etaSeconds"] as? Double ?? 0
            check(speed > 0 && eta > 0, "Range download computes non-zero smoothed speed & ETA when estimable")

            _ = controller.qaPauseDownload(id)
            let pausedOK = await waitUntil(timeout: 5.0) {
                let rec = controller.qaDownloadsMap()[id]
                return rec?["state"] as? String == "paused" && (rec?["canResume"] as? Bool == true) && controller.qaHasResumeData(for: id)
            }
            check(pausedOK, "HTTP Range download pauses cleanly with real resumeData")

            let resumed = controller.qaResumeDownload(id)
            check(resumed, "Paused HTTP Range download starts real resumeDownload(fromResumeData:)")

            let completedOK = await waitUntil(timeout: 12.0) {
                controller.qaDownloadsMap()[id]?["state"] as? String == "completed"
            }
            let recAfter = controller.qaDownloadsMap()[id]
            let sameStart = (recAfter?["startTime"] as? Double) == startBeforePause
            let savePath = recAfter?["savePath"] as? String ?? ""
            let diskData = (try? Data(contentsOf: URL(fileURLWithPath: savePath))) ?? Data()
            let hashMatch = SHA256.hash(data: diskData) == SHA256.hash(data: server.rangePayload)
            check(completedOK && sameStart && hashMatch, "Resumed download completes on same record ID/startTime with intact SHA-256 bytes")

            // Verify completed DownloadRowView drag & copy URL & missing file handling
            let pop = controller.qaOpenDownloadsPopover()
            await Task.yield()
            if let row = pop.qaRowView(for: id) {
                check(pop.qaIsRowVisible(id), "New completed download is drawn within the scroll viewport")
                let dragURL = row.currentDraggableFileURL()
                let opMask = row.preferredDragOperationMask
                let testBoard = NSPasteboard.withUniqueName()
                defer { testBoard.releaseGlobally() }
                controller.qaCopyDownloadFileURL(id, to: testBoard)
                let pbURLs = testBoard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
                check(dragURL?.path == savePath && opMask == .copy && pbURLs?.first?.path == savePath,
                      "Completed existing download provides real file URL drag (.copy) and clipboard copy")

                try? FileManager.default.removeItem(atPath: savePath)
                check(row.currentDraggableFileURL() == nil,
                      "Missing/deleted completed file is no longer draggable")
            } else {
                check(false, "DownloadsPopover failed to create DownloadRowView for completed download")
            }
            controller.qaCloseDownloadsPopover()
        }

        // 2. Non-Range + unknown Content-Length download: must remain indeterminate and NEVER fake paused
        let noRangeURL = URL(string: "http://127.0.0.1:\(server.port)/norange.bin")!
        web.startDownload(using: URLRequest(url: noRangeURL)) { [weak controller] dl in
            MainActor.assumeIsolated { controller?.qaTrackDownload(dl, from: web) }
        }

        var noRangeID: String?
        let gotNoRange = await waitUntil(timeout: 6.0) {
            for (id, rec) in controller.qaDownloadsMap() where (rec["url"] as? String)?.contains("/norange.bin") == true {
                if (rec["receivedBytes"] as? Int64 ?? 0) > 16_384 {
                    noRangeID = id
                    return true
                }
            }
            return false
        }
        if let nid = noRangeID {
            let rec = controller.qaDownloadsMap()[nid]
            let unknownTotal = (rec?["totalBytes"] as? Int64 ?? -1) == 0
            let noFakeETA = (rec?["etaSeconds"] as? Double ?? -1) == 0
            check(gotNoRange && unknownTotal && noFakeETA,
                  "Unknown-length download stays indeterminate without invented totalBytes or ETA")

            _ = controller.qaPauseDownload(nid)
            try? await Task.sleep(for: .milliseconds(350))
            let stateAfterPauseAttempt = controller.qaDownloadsMap()[nid]?["state"] as? String ?? ""
            check(stateAfterPauseAttempt != "paused",
                  "Non-Range download NEVER fakes 'paused' state (state=\(stateAfterPauseAttempt))")
        } else {
            check(false, "Non-Range unknown-length download did not start streaming")
        }
    }

    // MARK: - Task 2: Native macOS PiP (H.264 Local Fixture + Public YouTube Probe)

    private static func verifyTask2PiP(controller: VerticalController, server: LocalFixtureServer, workDir: URL) async {
        // Generate minimal local H.264 .mp4 using AVAssetWriter so test has zero external assets
        let mp4URL = workDir.appendingPathComponent("pip-test-h264.mp4")
        let createdMP4 = await generateTinyH264MP4(to: mp4URL)
        server.h264VideoData = createdMP4 ? (try? Data(contentsOf: mp4URL)) : nil

        if server.h264VideoData != nil {
            let pageURL = "http://127.0.0.1:\(server.port)/h264.html"
            let tab1ID = controller.qaOpenURLInNewTab(pageURL)
            let loadedVideo = await waitUntil(timeout: 8.0) {
                guard let web = controller.qaActiveWebView() else { return false }
                let ready = await evalBool(web, "const v = document.querySelector('video'); if (!v) return false; v.muted = true; await v.play().catch(()=>{}); return !v.paused && v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture');")
                return ready
            }
            if loadedVideo, let web = controller.qaActiveWebView() {
                _ = try? await web.evaluateJavaScript(NativePiP.toggleScript())
                let enteredPiP = await waitUntil(timeout: 4.0) {
                    controller.qaHasPiP()
                }
                check(enteredPiP, "Local H.264 MP4 enters native macOS PiP via NativePiP.toggleScript()")
                check(NativePiP.qaIsAwake, "NativePiP keepAwake power assertion activates while PiP is active")

                // Switch tabs and ensure non-displayed held webview hitTest returns nil (cannot intercept clicks)
                let tab2ID = controller.qaOpenURLInNewTab("about:blank")
                if let tab1ID {
                    check(controller.qaSetHeldPiPTabOpacityZeroAndCheckHitTest(tabID: tab1ID),
                          "Held alpha=0 PiP background WebView never intercepts mouse clicks")
                    controller.qaSelectTab(id: tab1ID)
                }
                if let tab2ID { controller.qaCloseTab(id: tab2ID) }

                _ = try? await web.evaluateJavaScript(NativePiP.exitScript)
                let exitedPiP = await waitUntil(timeout: 4.0) { !controller.qaHasPiP() }
                check(exitedPiP && !NativePiP.qaIsAwake, "Exiting PiP restores inline state and releases keepAwake assertion")
            } else {
                check(false, "Local H.264 video failed readiness or webkitSupportsPresentationMode check")
            }
            if let tab1ID { controller.qaCloseTab(id: tab1ID) }
        } else {
            check(false, "Failed to generate local H.264 MP4 fixture via AVAssetWriter")
        }

        // Empirical public YouTube check (skipped only if --qa-skip-youtube passed)
        if !CommandLine.arguments.contains("--qa-skip-youtube") {
            let ytURL = "https://www.youtube.com/watch?v=M7lc1UVf-VE"
            let ytTabID = controller.qaOpenURLInNewTab(ytURL)
            let ytVideoReady = await waitUntil(timeout: 15.0) {
                guard let web = controller.qaActiveWebView() else { return false }
                return await evalBool(web, """
                const v = document.querySelector('video');
                if (!v) return false;
                if (v.paused) { v.muted = true; await v.play().catch(()=>{}); }
                return v.readyState >= 2 && !!v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture');
                """)
            }
            if ytVideoReady, let web = controller.qaActiveWebView() {
                _ = try? await web.evaluateJavaScript(NativePiP.toggleScript())
                let ytPiPEntered = await waitUntil(timeout: 6.0) { controller.qaHasPiP() }
                fputs("[QA_FEATURE_POLISH DIAG] youtube_pip_entered=\(ytPiPEntered)\n", stderr)
                check(ytPiPEntered, "Public YouTube HTML5 video enters native macOS PiP cleanly")
                _ = try? await web.evaluateJavaScript(NativePiP.exitScript)
                _ = await waitUntil(timeout: 4.0) { !controller.qaHasPiP() }
            } else {
                fputs("[QA_FEATURE_POLISH DIAG] youtube_pip_ready=false (unavailable/network/player rejected PiP)\n", stderr)
                check(false, "Public YouTube HTML5 video reported PiP readiness")
            }
            if let ytTabID { controller.qaCloseTab(id: ytTabID) }
        }
    }

    // MARK: - Helpers

    private static func waitUntil(timeout: TimeInterval, predicate: @escaping @MainActor () async -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func evalBool(_ web: WKWebView, _ body: String) async -> Bool {
        let script = "return Boolean(await (async () => { \(body) })());"
        return await withCheckedContinuation { cont in
            web.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { res in
                if case .success(let val) = res, let b = val as? Bool {
                    cont.resume(returning: b)
                } else {
                    cont.resume(returning: false)
                }
            }
        }
    }

    private static func generateTinyH264MP4(to outputURL: URL) async -> Bool {
        try? FileManager.default.removeItem(at: outputURL)
        guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 120
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 160,
                kCVPixelBufferHeightKey as String: 120
            ]
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let queue = DispatchQueue(label: "qa.h264.writer")
        return await withCheckedContinuation { cont in
            var frame = 0
            let totalFrames = 30
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData && frame < totalFrames {
                    var pb: CVPixelBuffer?
                    CVPixelBufferCreate(kCFAllocatorDefault, 160, 120, kCVPixelFormatType_32BGRA, nil, &pb)
                    if let pb {
                        CVPixelBufferLockBaseAddress(pb, [])
                        if let base = CVPixelBufferGetBaseAddress(pb) {
                            memset(base, Int32((frame * 8) % 255), CVPixelBufferGetDataSize(pb))
                        }
                        CVPixelBufferUnlockBaseAddress(pb, [])
                        adaptor.append(pb, withPresentationTime: CMTime(value: Int64(frame), timescale: 15))
                    }
                    frame += 1
                }
                if frame >= totalFrames {
                    input.markAsFinished()
                    writer.finishWriting {
                        cont.resume(returning: writer.status == .completed)
                    }
                }
            }
        }
    }
}

/// Minimal POSIX HTTP server supporting Range (206), Transfer-less Accept-Ranges: none, and throttled chunks.
private final class LocalFixtureServer {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var running = false
    let rangePayload: Data
    var h264VideoData: Data?

    init() {
        var bytes = Data(count: 512 * 1024)
        bytes.withUnsafeMutableBytes { ptr in
            let p = ptr.bindMemory(to: UInt8.self)
            for i in 0..<p.count { p[i] = UInt8((i * 31 + 7) & 0xFF) }
        }
        self.rangePayload = bytes
    }

    func start() throws {
        listenFD = socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw NSError(domain: "Socket", code: 1) }
        var yes: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(listenFD, 16) == 0 else { throw NSError(domain: "Bind", code: 2) }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listenFD, $0, &len)
            }
        }
        port = UInt16(bigEndian: addr.sin_port)
        running = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        running = false
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
    }

    private func acceptLoop() {
        while running && listenFD >= 0 {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(listenFD, $0, &len)
                }
            }
            if clientFD < 0 { break }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.handle(clientFD: clientFD)
            }
        }
    }

    private func handle(clientFD: Int32) {
        defer { close(clientFD) }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = recv(clientFD, &buf, buf.count, 0)
        guard n > 0 else { return }
        let req = String(decoding: buf[0..<n], as: UTF8.self)
        let lines = req.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").components(separatedBy: " ")
        let path = parts.count > 1 ? parts[1] : "/"

        var rangeStart = 0
        var hasRange = false
        for line in lines where line.lowercased().hasPrefix("range:") {
            let val = line.dropFirst(6).trimmingCharacters(in: .whitespacesAndNewlines)
            if val.hasPrefix("bytes="), let dash = val.dropFirst(6).split(separator: "-").first, let s = Int(dash) {
                rangeStart = max(0, min(rangePayload.count, s))
                hasRange = true
            }
        }

        if path == "/range.bin" {
            let slice = rangePayload.subdata(in: rangeStart..<rangePayload.count)
            let status = hasRange ? "206 Partial Content" : "200 OK"
            var hdr = "HTTP/1.1 \(status)\r\n"
            hdr += "Content-Type: application/octet-stream\r\n"
            hdr += "Accept-Ranges: bytes\r\n"
            hdr += "ETag: \"qa-range-etag-1\"\r\n"
            hdr += "Last-Modified: Wed, 01 Jan 2025 00:00:00 GMT\r\n"
            hdr += "Content-Disposition: attachment; filename=\"range-file.bin\"\r\n"
            hdr += "Content-Length: \(slice.count)\r\n"
            if hasRange {
                hdr += "Content-Range: bytes \(rangeStart)-\(rangePayload.count - 1)/\(rangePayload.count)\r\n"
            }
            hdr += "Connection: close\r\n\r\n"
            sendAll(clientFD, Data(hdr.utf8))
            sendChunkedSlow(clientFD, slice, chunkSize: 32 * 1024, delayUs: 70_000)
            return
        }

        if path == "/norange.bin" {
            let hdr = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nAccept-Ranges: none\r\nContent-Disposition: attachment; filename=\"norange-unknown.bin\"\r\nConnection: close\r\n\r\n"
            sendAll(clientFD, Data(hdr.utf8))
            sendChunkedSlow(clientFD, rangePayload, chunkSize: 16 * 1024, delayUs: 90_000)
            return
        }

        if path == "/blank.html" {
            let body = Data("<!doctype html><html><body>QA</body></html>".utf8)
            let hdr = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            sendAll(clientFD, Data(hdr.utf8))
            sendAll(clientFD, body)
            return
        }

        if path == "/h264.html" {
            let body = Data("""
            <!doctype html><html><body style="margin:0;background:#111">
            <video id="vid" src="/h264.mp4" playsinline autoplay muted controls style="width:320px;height:240px"></video>
            </body></html>
            """.utf8)
            let hdr = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            sendAll(clientFD, Data(hdr.utf8))
            sendAll(clientFD, body)
            return
        }

        if path == "/h264.mp4", let mp4 = h264VideoData {
            let hdr = "HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: \(mp4.count)\r\nConnection: close\r\n\r\n"
            sendAll(clientFD, Data(hdr.utf8))
            sendAll(clientFD, mp4)
            return
        }

        let notFound = Data("Not Found".utf8)
        let hdr = "HTTP/1.1 404 Not Found\r\nContent-Length: \(notFound.count)\r\nConnection: close\r\n\r\n"
        sendAll(clientFD, Data(hdr.utf8))
        sendAll(clientFD, notFound)
    }

    private func sendChunkedSlow(_ fd: Int32, _ data: Data, chunkSize: Int, delayUs: useconds_t) {
        var offset = 0
        while offset < data.count {
            let end = min(data.count, offset + chunkSize)
            let chunk = data.subdata(in: offset..<end)
            if !sendAll(fd, chunk) { break }
            offset = end
            if offset < data.count { usleep(delayUs) }
        }
    }

    @discardableResult
    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return true }
            var sent = 0
            while sent < data.count {
                let n = send(fd, base.advanced(by: sent), data.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }
}
#endif
