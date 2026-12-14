import AppKit
import Foundation

@MainActor
protocol MigrationTargetStore: AnyObject {
    var isPrivateBrowsing: Bool { get }
    func hasSpace(id: String) -> Bool
    func findFolder(name: String, spaceId: String, parentId: String?) -> String?
    func createMigrationFolder(name: String, spaceId: String, parentId: String?) -> String?
    func hasBookmarkTab(normalizedKey: String, spaceId: String, groupId: String?) -> Bool
    func createMigrationBookmarkTab(url: String, title: String, spaceId: String, groupId: String?) -> String?
    func hasFavorite(normalizedKey: String) -> Bool
    func createMigrationFavorite(url: String, title: String) -> String?
    func mergeMigrationHistory(_ entries: [NormalizedHistoryEntry]) -> (imported: Int, duplicated: Int, added: [(url: String, visitedAt: Double)])
    func undoMigrationBatch(_ record: MigrationBatchUndoRecord)
    func commitMigrationChanges()
}

@MainActor
public final class VerticalMigrationService {
    public private(set) var lastUndoRecord: MigrationBatchUndoRecord?

    public var canUndo: Bool {
        guard let rec = lastUndoRecord else { return false }
        return !rec.isEmpty
    }

    public init() {}

    public func discoverProfiles(for source: MigrationBrowserSource) -> [MigrationDetectedProfile] {
        switch source {
        case .bookmarksHTML, .historyCSV:
            return []
        case .chromiumFamily:
            return ChromiumMigrationAdapter.discoverReadableProfiles()
        case .firefoxFamily:
            return FirefoxMigrationAdapter.discoverReadableProfiles()
        case .safari:
            // Safari's ~/Library/Safari is protected by macOS TCC; do not probe or request Full Disk Access.
            return []
        case .search:
            return SearchMigrationAdapter.discoverReadableProfiles()
        }
    }

    public func discoverInstalledBrowsers() -> [DiscoveredBrowserEntry] {
        struct KnownApp {
            let name: String
            let bundleIDs: [String]
            let appNames: [String]
            let profileBrowserKey: String?
            let manualReason: String
        }

        let catalog: [KnownApp] = [
            KnownApp(name: "Arc", bundleIDs: ["company.thebrowser.Browser"], appNames: ["Arc"], profileBrowserKey: "Arc",
                     manualReason: tr("Export bookmarks as HTML from Arc or select a profile.")),
            KnownApp(name: "Dia", bundleIDs: ["company.thebrowser.dia"], appNames: ["Dia"], profileBrowserKey: "Dia",
                     manualReason: tr("Direct profile format not supported; export Bookmarks HTML or Passwords CSV from Dia.")),
            KnownApp(name: "Ardia", bundleIDs: ["com.ardia.browser"], appNames: ["Ardia"], profileBrowserKey: "Ardia",
                     manualReason: tr("Direct profile format not supported; export Bookmarks HTML or Passwords CSV from Ardia.")),
            KnownApp(name: "Search", bundleIDs: ["com.officecommun.search"], appNames: ["Search"], profileBrowserKey: "Search",
                     manualReason: tr("No readable Search bookmarks or history found. You can import Bookmarks HTML.")),
            KnownApp(name: "Helium", bundleIDs: ["net.imput.helium"], appNames: ["Helium"], profileBrowserKey: "Helium",
                     manualReason: tr("No bookmarks or history found yet in Helium profile.")),
            KnownApp(name: "Brave", bundleIDs: ["com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly"], appNames: ["Brave Browser", "Brave Browser Beta"], profileBrowserKey: "Brave",
                     manualReason: tr("No bookmarks or history found yet in Brave profile; you can also import HTML/CSV.")),
            KnownApp(name: "Vivaldi", bundleIDs: ["com.vivaldi.Vivaldi"], appNames: ["Vivaldi"], profileBrowserKey: "Vivaldi",
                     manualReason: tr("No bookmarks or history found yet in Vivaldi profile; you can also import HTML/CSV.")),
            KnownApp(name: "Zen", bundleIDs: ["app.zen-browser.zen", "org.mozilla.zen"], appNames: ["Zen", "Zen Browser"], profileBrowserKey: "Zen",
                     manualReason: tr("No bookmarks or history found yet in Zen profile.")),
            KnownApp(name: "Google Chrome", bundleIDs: ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary"], appNames: ["Google Chrome", "Google Chrome Beta"], profileBrowserKey: "Google Chrome",
                     manualReason: tr("No readable Chrome profile found; you can import Bookmarks HTML or Passwords CSV.")),
            KnownApp(name: "Chromium", bundleIDs: ["org.chromium.Chromium"], appNames: ["Chromium"], profileBrowserKey: "Chromium",
                     manualReason: tr("No readable Chromium profile found.")),
            KnownApp(name: "Microsoft Edge", bundleIDs: ["com.microsoft.edgemac", "com.microsoft.edgemac.Beta"], appNames: ["Microsoft Edge"], profileBrowserKey: "Microsoft Edge",
                     manualReason: tr("No readable Edge profile found.")),
            KnownApp(name: "Firefox", bundleIDs: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"], appNames: ["Firefox", "Firefox Developer Edition"], profileBrowserKey: "Firefox",
                     manualReason: tr("No readable Firefox profile found.")),
            KnownApp(name: "Opera", bundleIDs: ["com.operasoftware.Opera"], appNames: ["Opera"], profileBrowserKey: "Opera",
                     manualReason: tr("No readable Opera profile found.")),
            KnownApp(name: "Safari", bundleIDs: ["com.apple.Safari"], appNames: ["Safari"], profileBrowserKey: nil,
                     manualReason: tr("macOS protects Safari data; choose Bookmarks.plist, History.db, or Bookmarks HTML manually.")),
            KnownApp(name: "Orion", bundleIDs: ["com.kagi.kagimacOS"], appNames: ["Orion"], profileBrowserKey: nil,
                     manualReason: tr("Direct profile format not supported; export Bookmarks HTML or Passwords CSV from Orion."))
        ]

        let allProfiles = ChromiumMigrationAdapter.discoverReadableProfiles()
            + FirefoxMigrationAdapter.discoverReadableProfiles()
            + SearchMigrationAdapter.discoverReadableProfiles()
        let profilesByBrowser = Dictionary(grouping: allProfiles, by: \.browserName)

        let fm = FileManager.default
        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        var bundleByLowerName: [String: (url: URL, bundleID: String?)] = [:]
        for dir in appDirs {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for item in items where item.pathExtension.lowercased() == "app" {
                let baseName = item.deletingPathExtension().lastPathComponent.lowercased()
                let bid = Bundle(url: item)?.bundleIdentifier
                if bundleByLowerName[baseName] == nil {
                    bundleByLowerName[baseName] = (item, bid)
                }
            }
        }

        var entries: [DiscoveredBrowserEntry] = []
        var seenIDs = Set<String>()
        for spec in catalog {
            var resolvedURL: URL?
            var resolvedBID: String?
            for bid in spec.bundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    resolvedURL = url
                    resolvedBID = bid
                    break
                }
            }
            if resolvedURL == nil {
                for appName in spec.appNames {
                    if let found = bundleByLowerName[appName.lowercased()] {
                        resolvedURL = found.url
                        resolvedBID = found.bundleID
                        break
                    }
                }
            }

            let matchingProfiles = spec.profileBrowserKey.flatMap { profilesByBrowser[$0] } ?? []
            guard resolvedURL != nil || !matchingProfiles.isEmpty else { continue }
            let dedupeKey = resolvedBID ?? spec.name
            guard seenIDs.insert(dedupeKey).inserted else { continue }

            let support: BrowserImportSupport = matchingProfiles.isEmpty
                ? .manualExportOnly(spec.manualReason)
                : .directProfiles
            entries.append(DiscoveredBrowserEntry(
                id: dedupeKey,
                browserName: spec.name,
                bundleIdentifier: resolvedBID,
                appURL: resolvedURL,
                profiles: matchingProfiles,
                support: support
            ))
        }
        return entries
    }

    nonisolated public func loadPayload(source: MigrationBrowserSource, url: URL, profileName: String? = nil) throws -> MigrationPayload {
        switch source {
        case .bookmarksHTML:
            return try HTMLBookmarksAdapter.parse(fileURL: url)
        case .historyCSV:
            return try HistoryCSVMigrationAdapter.load(from: url)
        case .chromiumFamily:
            return try ChromiumMigrationAdapter.load(from: url, profileName: profileName)
        case .firefoxFamily:
            return try FirefoxMigrationAdapter.load(from: url, profileName: profileName)
        case .safari:
            return try SafariMigrationAdapter.load(from: url)
        case .search:
            return try SearchMigrationAdapter.load(from: url, profileName: profileName)
        }
    }

    nonisolated public func buildPreview(from payload: MigrationPayload) -> MigrationPreview {
        var bookmarkCount = 0
        var folderCount = 0
        var topFolderNames: [String] = []

        func countNodes(_ nodes: [NormalizedBookmarkNode], isRoot: Bool) {
            for node in nodes {
                switch node {
                case .bookmark:
                    bookmarkCount += 1
                case .folder(let title, let children, _):
                    folderCount += 1
                    if isRoot && topFolderNames.count < 6 {
                        topFolderNames.append(title)
                    }
                    countNodes(children, isRoot: false)
                }
            }
        }
        countNodes(payload.rootNodes, isRoot: true)

        var categories = Set<MigrationCategory>()
        if bookmarkCount > 0 || folderCount > 0 { categories.insert(.bookmarks) }
        if !payload.history.isEmpty { categories.insert(.history) }

        return MigrationPreview(
            source: payload.source,
            sourceLabel: payload.source.displayName,
            profileName: payload.profileName,
            availableCategories: categories,
            bookmarkCount: bookmarkCount,
            folderCount: folderCount,
            historyCount: payload.history.count,
            extensionCandidates: payload.extensionCandidates,
            topFolderNames: topFolderNames,
            warnings: payload.warnings,
            skippedUnsafeCount: payload.skippedUnsafeCount
        )
    }

    func importPayload(_ payload: MigrationPayload, options: MigrationImportOptions, into store: MigrationTargetStore) throws -> MigrationImportResult {
        guard !store.isPrivateBrowsing else { throw MigrationError.privateModeBlocked }
        guard store.hasSpace(id: options.targetSpaceId) else { throw MigrationError.invalidTargetSpace }
        guard !options.categories.isEmpty else { throw MigrationError.emptySelection }

        let batchId = UUID()
        var result = MigrationImportResult(batchId: batchId)
        var undo = MigrationBatchUndoRecord(batchId: batchId)

        if options.categories.contains(.bookmarks) {
            func importNodes(_ nodes: [NormalizedBookmarkNode], parentId: String?) {
                for node in nodes {
                    switch node {
                    case .folder(let title, let children, _):
                        let folderId: String?
                        if let existingId = store.findFolder(name: title, spaceId: options.targetSpaceId, parentId: parentId) {
                            folderId = existingId
                            result.foldersReused += 1
                        } else if let createdId = store.createMigrationFolder(name: title, spaceId: options.targetSpaceId, parentId: parentId) {
                            folderId = createdId
                            undo.addedGroupIds.append(createdId)
                            result.foldersCreated += 1
                        } else {
                            folderId = nil
                            result.errors.append(tr("No se pudo crear la carpeta «%@».", title))
                        }
                        if let folderId {
                            importNodes(children, parentId: folderId)
                        }
                    case .bookmark(let title, let rawURL, _):
                        guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                            result.bookmarksSkipped += 1
                            continue
                        }
                        let key = MigrationSanitizer.normalizedComparisonKey(safeURL)
                        if let parentId {
                            if store.hasBookmarkTab(normalizedKey: key, spaceId: options.targetSpaceId, groupId: parentId) {
                                result.bookmarksDuplicated += 1
                            } else if let tabId = store.createMigrationBookmarkTab(url: safeURL, title: title, spaceId: options.targetSpaceId, groupId: parentId) {
                                undo.addedTabIds.append(tabId)
                                result.bookmarksImported += 1
                            } else {
                                result.bookmarksSkipped += 1
                            }
                        } else if options.importRootBookmarksToFavorites {
                            if store.hasFavorite(normalizedKey: key) {
                                result.bookmarksDuplicated += 1
                            } else if let favId = store.createMigrationFavorite(url: safeURL, title: title) {
                                undo.addedFavoriteIds.append(favId)
                                result.bookmarksImported += 1
                            } else {
                                result.bookmarksSkipped += 1
                            }
                        } else {
                            if store.hasBookmarkTab(normalizedKey: key, spaceId: options.targetSpaceId, groupId: nil) {
                                result.bookmarksDuplicated += 1
                            } else if let tabId = store.createMigrationBookmarkTab(url: safeURL, title: title, spaceId: options.targetSpaceId, groupId: nil) {
                                undo.addedTabIds.append(tabId)
                                result.bookmarksImported += 1
                            } else {
                                result.bookmarksSkipped += 1
                            }
                        }
                    }
                }
            }

            importNodes(payload.rootNodes, parentId: options.targetParentFolderId)
        }

        if options.categories.contains(.history) && !payload.history.isEmpty {
            let validHistory = payload.history.filter { MigrationSanitizer.sanitizeURL($0.url) != nil }
            result.historySkipped += (payload.history.count - validHistory.count)
            let merged = store.mergeMigrationHistory(validHistory)
            result.historyImported = merged.imported
            result.historyDuplicated = merged.duplicated
            result.historySkipped += validHistory.count - merged.imported - merged.duplicated
            undo.addedHistoryEntries = merged.added
        }

        if payload.source == .historyCSV {
            result.historySkipped += payload.skippedUnsafeCount
        } else if options.categories.contains(.bookmarks) {
            result.bookmarksSkipped += payload.skippedUnsafeCount
        }

        if !undo.isEmpty {
            lastUndoRecord = undo
            result.canUndo = true
            store.commitMigrationChanges()
        }

        return result
    }

    func undoLastBatch(in store: MigrationTargetStore) -> Bool {
        guard !store.isPrivateBrowsing, let record = lastUndoRecord, !record.isEmpty else { return false }
        store.undoMigrationBatch(record)
        store.commitMigrationChanges()
        lastUndoRecord = nil
        return true
    }
}
