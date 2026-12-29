import CVerticalShieldEngine
import CryptoKit
import Foundation
import WebKit

enum ShieldEngineMode: String, CaseIterable {
    case auto
    case native
    case ubol
}

struct ShieldCosmeticStyleRule: Decodable {
    let selector: String
    let style: String
}

struct ShieldCosmeticResources: Decodable {
    let hideSelectors: [String]
    let styleRules: [ShieldCosmeticStyleRule]
    let proceduralActions: [String]
    let exceptions: [String]
    let injectedScript: String
    let generichide: Bool

    enum CodingKeys: String, CodingKey {
        case hideSelectors = "hide_selectors"
        case styleRules = "style_rules"
        case proceduralActions = "procedural_actions"
        case exceptions
        case injectedScript = "injected_script"
        case generichide
    }
}

struct ShieldContentBlockingChunksResult: Decodable {
    let chunks: [String]
    let totalRules: Int
    let convertedFilters: Int
    let chunkCount: Int

    enum CodingKeys: String, CodingKey {
        case chunks
        case totalRules = "total_rules"
        case convertedFilters = "converted_filters"
        case chunkCount = "chunk_count"
    }
}

struct ShieldFilterListPayload: Encodable {
    let text: String
    let hosts: Bool
}

/// Thread-safe Swift wrapper around the `adblock-rust` C ABI handle.
final class ShieldRustEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: OpaquePointer?

    init?(lists: [ShieldFilterListPayload], extraResourcesJSON: String? = nil) {
        guard let encodedLists = try? JSONEncoder().encode(lists),
              let listsJSON = String(data: encodedLists, encoding: .utf8) else {
            return nil
        }
        var errPtr: UnsafeMutablePointer<CChar>?
        let ptr = listsJSON.withCString { listsCStr in
            if let extraResourcesJSON {
                return extraResourcesJSON.withCString { extraCStr in
                    vs_engine_create(listsCStr, extraCStr, &errPtr)
                }
            }
            return vs_engine_create(listsCStr, nil, &errPtr)
        }
        if let errPtr {
            vs_string_free(errPtr)
        }
        guard let ptr else { return nil }
        self.handle = ptr
    }

    init?(serializedData: Data, extraResourcesJSON: String? = nil) {
        guard !serializedData.isEmpty else { return nil }
        var errPtr: UnsafeMutablePointer<CChar>?
        let ptr = serializedData.withUnsafeBytes { rawBuf -> OpaquePointer? in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            if let extraResourcesJSON {
                return extraResourcesJSON.withCString { extraCStr in
                    vs_engine_deserialize(base, serializedData.count, extraCStr, &errPtr)
                }
            }
            return vs_engine_deserialize(base, serializedData.count, nil, &errPtr)
        }
        if let errPtr {
            vs_string_free(errPtr)
        }
        guard let ptr else { return nil }
        self.handle = ptr
    }

    deinit {
        lock.lock()
        let ptr = handle
        handle = nil
        lock.unlock()
        if let ptr {
            vs_engine_destroy(ptr)
        }
    }

    func serialize() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return nil }
        var bytesPtr: UnsafeMutablePointer<UInt8>?
        var len: Int = 0
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = vs_engine_serialize(handle, &bytesPtr, &len, &errPtr)
        if let errPtr { vs_string_free(errPtr) }
        guard rc == 0, let bytesPtr, len > 0 else {
            if let bytesPtr { vs_bytes_free(bytesPtr, len) }
            return nil
        }
        let data = Data(bytes: bytesPtr, count: len)
        vs_bytes_free(bytesPtr, len)
        return data
    }

    func cosmeticResources(for url: URL) -> ShieldCosmeticResources? {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return nil }
        var outPtr: UnsafeMutablePointer<CChar>?
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = url.absoluteString.withCString { urlCStr in
            vs_engine_cosmetic_resources(handle, urlCStr, &outPtr, &errPtr)
        }
        if let errPtr { vs_string_free(errPtr) }
        guard rc == 0, let outPtr else {
            if let outPtr { vs_string_free(outPtr) }
            return nil
        }
        let json = String(cString: outPtr)
        vs_string_free(outPtr)
        return try? JSONDecoder().decode(ShieldCosmeticResources.self, from: Data(json.utf8))
    }

    func hiddenClassIDSelectors(classes: [String], ids: [String], exceptions: [String]) -> [String] {
        guard !classes.isEmpty || !ids.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let handle,
              let classesData = try? JSONEncoder().encode(classes),
              let idsData = try? JSONEncoder().encode(ids),
              let excData = try? JSONEncoder().encode(exceptions),
              let classesJSON = String(data: classesData, encoding: .utf8),
              let idsJSON = String(data: idsData, encoding: .utf8),
              let excJSON = String(data: excData, encoding: .utf8) else {
            return []
        }
        var outPtr: UnsafeMutablePointer<CChar>?
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = classesJSON.withCString { cPtr in
            idsJSON.withCString { iPtr in
                excJSON.withCString { ePtr in
                    vs_engine_hidden_class_id_selectors(handle, cPtr, iPtr, ePtr, &outPtr, &errPtr)
                }
            }
        }
        if let errPtr { vs_string_free(errPtr) }
        guard rc == 0, let outPtr else {
            if let outPtr { vs_string_free(outPtr) }
            return []
        }
        let json = String(cString: outPtr)
        vs_string_free(outPtr)
        return (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
    }

    static func compileContentBlockingChunks(
        lists: [ShieldFilterListPayload],
        maxRulesPerChunk: Int = 140_000
    ) -> ShieldContentBlockingChunksResult? {
        guard let encodedLists = try? JSONEncoder().encode(lists),
              let listsJSON = String(data: encodedLists, encoding: .utf8) else {
            return nil
        }
        var outPtr: UnsafeMutablePointer<CChar>?
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = listsJSON.withCString { listsCStr in
            vs_compile_content_blocking_chunks(listsCStr, maxRulesPerChunk, &outPtr, &errPtr)
        }
        if let errPtr { vs_string_free(errPtr) }
        guard rc == 0, let outPtr else {
            if let outPtr { vs_string_free(outPtr) }
            return nil
        }
        let json = String(cString: outPtr)
        vs_string_free(outPtr)
        return try? JSONDecoder().decode(ShieldContentBlockingChunksResult.self, from: Data(json.utf8))
    }
}

/// Validates and handles dynamic class/id generic cosmetic selector queries
/// coming exclusively from the isolated `.defaultClient` world.
@MainActor
final class VerticalShieldCosmeticHandler: NSObject, WKScriptMessageHandlerWithReply {
    static let messageName = "verticalShieldCosmetic"
    static let shared = VerticalShieldCosmeticHandler()

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.world == .defaultClient,
              let web = message.webView,
              let body = message.body as? [String: Any],
              let urlString = body["url"] as? String,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawClasses = body["classes"] as? [String],
              let rawIDs = body["ids"] as? [String] else {
            replyHandler([], nil)
            return
        }
        let state = VerticalShieldEngine.cosmeticState(for: web)
        guard state.active, !state.generichide else {
            replyHandler([], nil)
            return
        }
        let classes = Array(rawClasses.prefix(512).filter { !$0.isEmpty && $0.count <= 128 })
        let ids = Array(rawIDs.prefix(512).filter { !$0.isEmpty && $0.count <= 128 })
        let selectors = VerticalShieldEngine.hiddenClassIDSelectors(
            classes: classes,
            ids: ids,
            exceptions: state.exceptions
        )
        replyHandler(selectors, nil)
    }
}

/// Native Vertical Shield engine combining `brave/adblock-rust` (MPL-2.0) network/cosmetic
/// rules compiled into `WKContentRuleList` chunks + `WKUserScript` cosmetic/scriptlet injection
/// and a first-party YouTube ad-pruning scriptlet using 100% public WebKit APIs.
///
/// Strictly respects `shieldEnabled` and per-site `shieldExceptions`, never touches
/// login/OAuth domains or extension contexts, and never calls `removeAllUserScripts()`
/// on live `WKWebView`s so other user scripts (`TabHibernation`, `CWSInstallHelper`, etc.)
/// remain intact.
@MainActor
enum VerticalShieldEngine {
    struct WebCosmeticState {
        var active = false
        var generichide = false
        var exceptions: [String] = []
    }

    private struct ChunkManifest: Codable {
        let digest: String
        let identifiers: [String]
        let totalRules: Int
    }

    private nonisolated static let rustIdentifierPrefix = "vertical-shield-rust-"
    private nonisolated static let schemaVersion = "v1"
    private nonisolated static let listNames = [
        "ublock-filters",
        "easylist",
        "easyprivacy",
        "block-lan",
    ]

    private static var scriptInstalledViews: Set<ObjectIdentifier> = []
    private static var genericObserverViews: Set<ObjectIdentifier> = []
    private static var cosmeticHostsByView: [ObjectIdentifier: Set<String>] = [:]
    private static var installedRustRuleLists: [ObjectIdentifier: [WKContentRuleList]] = [:]
    private static var webCosmeticStates: [ObjectIdentifier: WebCosmeticState] = [:]

    private static var rustEngine: ShieldRustEngine?
    private(set) static var rustRuleLists: [WKContentRuleList] = []
    private(set) static var rustTotalRules: Int = 0
    private(set) static var isRustReady: Bool = false
    private(set) static var prepareInvocationCount: Int = 0
    private static var prepareInFlight = false
    private static var preparedStoreKey: String?

    /// Returns true when the heavy `adblock-rust` engine and WKContentRuleList chunks can be
    /// deferred because `uBOL` already covers all sites (or native filtering is not selected).
    static func shouldDeferPrepare(
        mode: ShieldEngineMode,
        shieldEnabled: Bool,
        privateBrowsing: Bool,
        hasActiveUbolAllSites: Bool,
        hasConfiguredUbolAllSites: Bool,
        initialRestoreCompleted: Bool
    ) -> Bool {
        guard !privateBrowsing, shieldEnabled else { return true }
        switch mode {
        case .native:
            return false
        case .ubol:
            return true
        case .auto:
            if hasActiveUbolAllSites { return true }
            if !initialRestoreCompleted && hasConfiguredUbolAllSites { return true }
            return false
        }
    }

    /// Hostnames where the YouTube first-party Shield scriptlet is permitted to attach.
    static func isYouTubeHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "youtube.com" || h.hasSuffix(".youtube.com")
            || h == "youtube-nocookie.com" || h.hasSuffix(".youtube-nocookie.com")
    }

    static func cosmeticState(for web: WKWebView) -> WebCosmeticState {
        webCosmeticStates[ObjectIdentifier(web)] ?? WebCosmeticState()
    }

    static func hiddenClassIDSelectors(classes: [String], ids: [String], exceptions: [String]) -> [String] {
        rustEngine?.hiddenClassIDSelectors(classes: classes, ids: ids, exceptions: exceptions) ?? []
    }

    static func cosmeticResources(for url: URL) -> ShieldCosmeticResources? {
        rustEngine?.cosmeticResources(for: url)
    }

    /// Loads bundled license-verified filter lists, prepares the serialized `adblock-rust`
    /// cosmetic engine, and compiles `WKContentRuleList` chunks on a background queue.
    static func prepare(profile: BrowserProfile, onReady: @escaping @MainActor () -> Void) {
        let store: WKContentRuleListStore?
        let cacheDirectory: URL?
        let storeKey: String

        if profile.isQA {
            guard let root = try? profile.requireIsolatedRoot() else { return }
            let rulesDir = root.appendingPathComponent("ContentRules", isDirectory: true)
            let engineDir = root.appendingPathComponent("ShieldEngineCache", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: rulesDir, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: engineDir, withIntermediateDirectories: true)
            } catch {
                return
            }
            store = WKContentRuleListStore(url: rulesDir)
            cacheDirectory = engineDir
            storeKey = rulesDir.path
        } else {
            store = .default()
            if let root = profile.root {
                let engineDir = root.appendingPathComponent("ShieldEngineCache", isDirectory: true)
                try? FileManager.default.createDirectory(at: engineDir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                cacheDirectory = engineDir
            } else {
                cacheDirectory = nil
            }
            storeKey = "default"
        }

        guard let store else { return }
        if isRustReady && preparedStoreKey == storeKey {
            onReady()
            return
        }
        guard !prepareInFlight else { return }
        prepareInFlight = true
        prepareInvocationCount += 1
        preparedStoreKey = storeKey

        let isQA = profile.isQA
        DispatchQueue.global(qos: .utility).async {
            let loadedLists = loadBundledFilterLists()
            guard !loadedLists.isEmpty else {
                DispatchQueue.main.async {
                    prepareInFlight = false
                }
                return
            }

            let digest = computeListsDigest(loadedLists)
            let datURL = cacheDirectory?.appendingPathComponent("engine-\(digest).dat")
            let manifestURL = cacheDirectory?.appendingPathComponent("chunks-\(digest).json")

            var engine: ShieldRustEngine?
            if let datURL,
               let cachedDat = try? Data(contentsOf: datURL),
               let deserialized = ShieldRustEngine(serializedData: cachedDat) {
                engine = deserialized
            } else if let created = ShieldRustEngine(lists: loadedLists) {
                engine = created
                if let datURL, let serialized = created.serialize() {
                    writeCacheFile(serialized, to: datURL, isQA: isQA)
                    cleanupStaleCacheFiles(in: cacheDirectory, keepingNames: [datURL.lastPathComponent, manifestURL?.lastPathComponent ?? ""])
                }
            }

            if let manifestURL,
               let manifestData = try? Data(contentsOf: manifestURL),
               let manifest = try? JSONDecoder().decode(ChunkManifest.self, from: manifestData),
               manifest.digest == digest,
               !manifest.identifiers.isEmpty {
                DispatchQueue.main.async {
                    self.lookupAllRuleLists(identifiers: manifest.identifiers, in: store) { cachedLists in
                        if let cachedLists, cachedLists.count == manifest.identifiers.count {
                            self.rustEngine = engine
                            self.rustRuleLists = cachedLists
                            self.rustTotalRules = manifest.totalRules
                            self.isRustReady = true
                            self.prepareInFlight = false
                            onReady()
                        } else {
                            DispatchQueue.global(qos: .utility).async {
                                self.compileAndStoreRuleLists(
                                    loadedLists: loadedLists,
                                    digest: digest,
                                    engine: engine,
                                    store: store,
                                    cacheDirectory: cacheDirectory,
                                    datURL: datURL,
                                    manifestURL: manifestURL,
                                    isQA: isQA,
                                    onReady: onReady
                                )
                            }
                        }
                    }
                }
                return
            }

            compileAndStoreRuleLists(
                loadedLists: loadedLists,
                digest: digest,
                engine: engine,
                store: store,
                cacheDirectory: cacheDirectory,
                datURL: datURL,
                manifestURL: manifestURL,
                isQA: isQA,
                onReady: onReady
            )
        }
    }

    private nonisolated static func compileAndStoreRuleLists(
        loadedLists: [ShieldFilterListPayload],
        digest: String,
        engine: ShieldRustEngine?,
        store: WKContentRuleListStore,
        cacheDirectory: URL?,
        datURL: URL?,
        manifestURL: URL?,
        isQA: Bool,
        onReady: @escaping @MainActor () -> Void
    ) {
        guard let compiled = ShieldRustEngine.compileContentBlockingChunks(lists: loadedLists),
              !compiled.chunks.isEmpty else {
            DispatchQueue.main.async {
                self.rustEngine = engine
                self.isRustReady = engine != nil
                self.prepareInFlight = false
                if self.isRustReady { onReady() }
            }
            return
        }

        let identifiers = compiled.chunks.indices.map { idx in
            "\(Self.rustIdentifierPrefix)\(digest)-\(compiled.chunks.count)-\(idx)"
        }

        DispatchQueue.main.async {
            self.compileChunksSerially(
                chunks: compiled.chunks,
                identifiers: identifiers,
                index: 0,
                accumulated: [],
                store: store
            ) { ruleLists in
                if let ruleLists, ruleLists.count == identifiers.count {
                    if let manifestURL,
                       let manifestData = try? JSONEncoder().encode(
                           ChunkManifest(digest: digest, identifiers: identifiers, totalRules: compiled.totalRules)
                       ) {
                        self.writeCacheFile(manifestData, to: manifestURL, isQA: isQA)
                        self.cleanupStaleCacheFiles(
                            in: cacheDirectory,
                            keepingNames: [datURL?.lastPathComponent ?? "", manifestURL.lastPathComponent]
                        )
                    }
                    self.cleanupObsoleteRuleLists(in: store, keeping: Set(identifiers))
                }
                self.rustEngine = engine
                if let ruleLists, ruleLists.count == identifiers.count {
                    self.rustRuleLists = ruleLists
                    self.rustTotalRules = compiled.totalRules
                }
                self.isRustReady = self.rustEngine != nil || !self.rustRuleLists.isEmpty
                self.prepareInFlight = false
                if self.isRustReady {
                    onReady()
                }
            }
        }
    }

    private static func lookupAllRuleLists(
        identifiers: [String],
        in store: WKContentRuleListStore,
        completion: @escaping @MainActor ([WKContentRuleList]?) -> Void
    ) {
        func step(_ index: Int, _ collected: [WKContentRuleList]) {
            if index >= identifiers.count {
                completion(collected)
                return
            }
            store.lookUpContentRuleList(forIdentifier: identifiers[index]) { list, _ in
                DispatchQueue.main.async {
                    guard let list else {
                        completion(nil)
                        return
                    }
                    var next = collected
                    next.append(list)
                    step(index + 1, next)
                }
            }
        }
        step(0, [])
    }

    private static func compileChunksSerially(
        chunks: [String],
        identifiers: [String],
        index: Int,
        accumulated: [WKContentRuleList],
        store: WKContentRuleListStore,
        completion: @escaping @MainActor ([WKContentRuleList]?) -> Void
    ) {
        if index >= chunks.count {
            completion(accumulated)
            return
        }
        let identifier = identifiers[index]
        store.lookUpContentRuleList(forIdentifier: identifier) { cached, _ in
            DispatchQueue.main.async {
                if let cached {
                    var next = accumulated
                    next.append(cached)
                    self.compileChunksSerially(
                        chunks: chunks,
                        identifiers: identifiers,
                        index: index + 1,
                        accumulated: next,
                        store: store,
                        completion: completion
                    )
                    return
                }
                store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: chunks[index]) { compiled, _ in
                    DispatchQueue.main.async {
                        guard let compiled else {
                            completion(nil)
                            return
                        }
                        var next = accumulated
                        next.append(compiled)
                        self.compileChunksSerially(
                            chunks: chunks,
                            identifiers: identifiers,
                            index: index + 1,
                            accumulated: next,
                            store: store,
                            completion: completion
                        )
                    }
                }
            }
        }
    }

    private static func cleanupObsoleteRuleLists(in store: WKContentRuleListStore, keeping active: Set<String>) {
        store.getAvailableContentRuleListIdentifiers { ids in
            guard let ids else { return }
            for candidate in ids where candidate.hasPrefix(Self.rustIdentifierPrefix) && !active.contains(candidate) {
                store.removeContentRuleList(forIdentifier: candidate) { _ in }
            }
        }
    }

    private nonisolated static func writeCacheFile(_ data: Data, to url: URL, isQA: Bool) {
        if isQA {
            try? QAIsolationGuard.writeRestrictedAtomic(data: data, to: url)
        } else {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private nonisolated static func cleanupStaleCacheFiles(in dir: URL?, keepingNames: [String]) {
        guard let dir, let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        let keep = Set(keepingNames.filter { !$0.isEmpty })
        for entry in entries where !keep.contains(entry.lastPathComponent) {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    private nonisolated static func decompressZlib(_ compressed: Data) -> Data? {
        if let direct = try? (compressed as NSData).decompressed(using: .zlib) as Data {
            return direct
        }
        // Standard RFC 1950 zlib streams start with CMF=0x78; Apple's .zlib expects raw deflate.
        if compressed.count > 6, compressed.first == 0x78 {
            return try? (compressed.dropFirst(2) as NSData).decompressed(using: .zlib) as Data
        }
        return nil
    }

    private nonisolated static func loadBundledFilterLists() -> [ShieldFilterListPayload] {
        var result: [ShieldFilterListPayload] = []
        for name in Self.listNames {
            if let zlibURL = Bundle.main.url(forResource: name, withExtension: "txt.zlib", subdirectory: "ShieldLists"),
               let compressed = try? Data(contentsOf: zlibURL),
               let decompressed = decompressZlib(compressed),
               let text = String(data: decompressed, encoding: .utf8),
               !text.isEmpty {
                result.append(ShieldFilterListPayload(text: text, hosts: false))
            } else if let txtURL = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "ShieldLists"),
                      let text = try? String(contentsOf: txtURL, encoding: .utf8),
                      !text.isEmpty {
                result.append(ShieldFilterListPayload(text: text, hosts: false))
            }
        }
        return result
    }

    private nonisolated static func computeListsDigest(_ lists: [ShieldFilterListPayload]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(Self.schemaVersion.utf8))
        for item in lists {
            hasher.update(data: Data(item.text.utf8))
            hasher.update(data: Data([item.hosts ? 1 : 0]))
        }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func syncWebView(for url: URL, shieldEnabled: Bool, rustShieldEnabled: Bool, in web: WKWebView) {
        let token = ObjectIdentifier(web)
        let ucc = web.configuration.userContentController

        // 1. Sync adblock-rust WKContentRuleLists
        if rustShieldEnabled && !rustRuleLists.isEmpty {
            let current = installedRustRuleLists[token] ?? []
            let currentIDs = current.map(\.identifier)
            let desiredIDs = rustRuleLists.map(\.identifier)
            if currentIDs != desiredIDs {
                for old in current {
                    ucc.remove(old)
                }
                for list in rustRuleLists {
                    ucc.add(list)
                }
                installedRustRuleLists[token] = rustRuleLists
            }
        } else if let current = installedRustRuleLists.removeValue(forKey: token) {
            for old in current {
                ucc.remove(old)
            }
        }

        // 2. Sync YouTube first-party Shield scriptlet
        syncUserScripts(for: url, enabled: shieldEnabled, in: web)

        // 3. Sync adblock-rust cosmetic CSS, procedural styles, and scriptlets
        let host = url.host?.lowercased() ?? ""
        let scheme = url.scheme?.lowercased() ?? ""
        let validHTTP = (scheme == "http" || scheme == "https") && !host.isEmpty

        if rustShieldEnabled && validHTTP, let cosmetic = cosmeticResources(for: url) {
            webCosmeticStates[token] = WebCosmeticState(
                active: true,
                generichide: cosmetic.generichide,
                exceptions: cosmetic.exceptions
            )
            if !cosmetic.generichide && genericObserverViews.insert(token).inserted {
                ucc.addUserScript(makeGenericCosmeticObserverScript())
            }
            var installedHosts = cosmeticHostsByView[token] ?? []
            if !installedHosts.contains(host) && installedHosts.count < 32 {
                if let hostScript = makeHostCosmeticAndScriptletUserScript(host: host, cosmetic: cosmetic) {
                    ucc.addUserScript(hostScript)
                    installedHosts.insert(host)
                    cosmeticHostsByView[token] = installedHosts
                }
            }
            web.evaluateJavaScript("window.__verticalShieldCosmeticActive = true;", in: nil, in: .page) { _ in }
            web.evaluateJavaScript("window.__verticalShieldCosmeticActive = true;", in: nil, in: .defaultClient) { _ in }
        } else {
            webCosmeticStates[token] = WebCosmeticState(active: false, generichide: true, exceptions: [])
            if cosmeticHostsByView[token] != nil || genericObserverViews.contains(token) {
                web.evaluateJavaScript("window.__verticalShieldCosmeticActive = false;", in: nil, in: .page) { _ in }
                web.evaluateJavaScript("window.__verticalShieldCosmeticActive = false;", in: nil, in: .defaultClient) { _ in }
            }
        }
    }

    static func syncUserScripts(for url: URL, enabled: Bool, in web: WKWebView, allowLoopbackFixture: Bool = false) {
        let host = url.host?.lowercased()
        let matchesYT = isYouTubeHost(host) || (allowLoopbackFixture && (host == "127.0.0.1" || host == "localhost"))
        let token = ObjectIdentifier(web)

        if enabled && matchesYT {
            if scriptInstalledViews.insert(token).inserted {
                web.configuration.userContentController.addUserScript(makeYouTubeShieldScript(allowLoopbackFixture: allowLoopbackFixture))
            }
            web.evaluateJavaScript("window.__verticalShieldActive = true;", in: nil, in: .page) { _ in }
        } else if scriptInstalledViews.contains(token) {
            web.evaluateJavaScript("window.__verticalShieldActive = false;", in: nil, in: .page) { _ in }
        }
    }

    static func unregister(_ web: WKWebView) {
        let token = ObjectIdentifier(web)
        scriptInstalledViews.remove(token)
        genericObserverViews.remove(token)
        cosmeticHostsByView.removeValue(forKey: token)
        installedRustRuleLists.removeValue(forKey: token)
        webCosmeticStates.removeValue(forKey: token)
    }

    private static func makeHostCosmeticAndScriptletUserScript(
        host: String,
        cosmetic: ShieldCosmeticResources
    ) -> WKUserScript? {
        var cssParts: [String] = []
        if !cosmetic.hideSelectors.isEmpty {
            // Chunk selectors in groups of 500 so one invalid selector in a list never drops all rules.
            let chunkSize = 500
            var idx = 0
            while idx < cosmetic.hideSelectors.count {
                let end = min(idx + chunkSize, cosmetic.hideSelectors.count)
                let slice = cosmetic.hideSelectors[idx..<end]
                cssParts.append(slice.joined(separator: ",") + "{display:none!important;}")
                idx = end
            }
        }
        for rule in cosmetic.styleRules {
            cssParts.append("\(rule.selector){\(rule.style)}")
        }

        let cssText = cssParts.joined(separator: "\n")
        let scriptlets = cosmetic.injectedScript
        guard !cssText.isEmpty || !scriptlets.isEmpty else { return nil }

        guard let hostJSONData = try? JSONEncoder().encode(host),
              let cssJSONData = try? JSONEncoder().encode(cssText),
              let hostJSON = String(data: hostJSONData, encoding: .utf8),
              let cssJSON = String(data: cssJSONData, encoding: .utf8) else {
            return nil
        }

        let source = """
        (function () {
          "use strict";
          var expectedHost = \(hostJSON);
          var currentHost = (location.hostname || "").toLowerCase();
          if (currentHost !== expectedHost) return;
          if (typeof window.__verticalShieldCosmeticActive === "undefined") {
            window.__verticalShieldCosmeticActive = true;
          }
          if (!window.__verticalShieldCosmeticActive) return;
          if (window.__verticalShieldAppliedHost === expectedHost) return;
          window.__verticalShieldAppliedHost = expectedHost;

          var cssText = \(cssJSON);
          if (cssText) {
            var injectStyle = function () {
              var parent = document.head || document.documentElement;
              if (!parent) return false;
              var existing = document.getElementById("__vertical_shield_css");
              if (!existing) {
                existing = document.createElement("style");
                existing.id = "__vertical_shield_css";
                parent.appendChild(existing);
              }
              existing.textContent = cssText;
              return true;
            };
            if (!injectStyle()) {
              document.addEventListener("DOMContentLoaded", injectStyle, { once: true });
            }
          }
          \(scriptlets.isEmpty ? "" : "(function(){\n\(scriptlets)\n})();")
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }

    private static func makeGenericCosmeticObserverScript() -> WKUserScript {
        let source = """
        (function () {
          "use strict";
          if (window.__verticalShieldGenericObserverInstalled) return;
          window.__verticalShieldGenericObserverInstalled = true;
          if (typeof window.__verticalShieldCosmeticActive === "undefined") {
            window.__verticalShieldCosmeticActive = true;
          }

          var seenClasses = new Set();
          var seenIds = new Set();
          var pendingClasses = [];
          var pendingIds = [];
          var flushTimer = null;
          var styleEl = null;
          var appliedSelectors = new Set();

          function ensureStyle() {
            var parent = document.head || document.documentElement;
            if (!parent) return null;
            if (styleEl && styleEl.isConnected) return styleEl;
            styleEl = document.getElementById("__vertical_shield_generic_css");
            if (!styleEl) {
              styleEl = document.createElement("style");
              styleEl.id = "__vertical_shield_generic_css";
              parent.appendChild(styleEl);
            }
            return styleEl;
          }

          function collectElement(el) {
            if (!el || el.nodeType !== 1) return;
            if (el.id && !seenIds.has(el.id) && pendingIds.length < 512) {
              seenIds.add(el.id);
              pendingIds.push(el.id);
            }
            var cl = el.classList;
            if (cl && cl.length) {
              for (var i = 0; i < cl.length; i++) {
                var name = cl[i];
                if (name && !seenClasses.has(name) && pendingClasses.length < 512) {
                  seenClasses.add(name);
                  pendingClasses.push(name);
                }
              }
            }
          }

          function flush() {
            flushTimer = null;
            if (!window.__verticalShieldCosmeticActive || document.hidden) return;
            if (pendingClasses.length === 0 && pendingIds.length === 0) return;
            var classes = pendingClasses.splice(0, 512);
            var ids = pendingIds.splice(0, 512);
            var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.verticalShieldCosmetic;
            if (!handler || typeof handler.postMessage !== "function") return;
            handler.postMessage({ url: location.href, classes: classes, ids: ids }).then(function (selectors) {
              if (!window.__verticalShieldCosmeticActive || !Array.isArray(selectors) || selectors.length === 0) return;
              var fresh = [];
              for (var i = 0; i < selectors.length; i++) {
                var s = selectors[i];
                if (typeof s === "string" && s && !appliedSelectors.has(s)) {
                  appliedSelectors.add(s);
                  fresh.push(s);
                }
              }
              if (fresh.length === 0) return;
              var el = ensureStyle();
              if (el) {
                el.appendChild(document.createTextNode(fresh.join(",") + "{display:none!important;}\\n"));
              }
            }).catch(function () {});
          }

          function scheduleFlush() {
            if (flushTimer !== null || !window.__verticalShieldCosmeticActive || document.hidden) return;
            flushTimer = setTimeout(flush, 80);
          }

          function scanRoot(root) {
            if (!root || !window.__verticalShieldCosmeticActive) return;
            if (root.nodeType === 1) collectElement(root);
            if (typeof root.querySelectorAll === "function") {
              var nodes = root.querySelectorAll("[class],[id]");
              for (var i = 0; i < nodes.length && i < 2500; i++) {
                collectElement(nodes[i]);
              }
            }
            scheduleFlush();
          }

          var start = function () {
            if (!document.body || !window.__verticalShieldCosmeticActive) return;
            scanRoot(document.body);
            if (typeof MutationObserver === "function" && !window.__verticalShieldGenericMO) {
              var obs = new MutationObserver(function (mutations) {
                if (!window.__verticalShieldCosmeticActive || document.hidden) return;
                for (var i = 0; i < mutations.length; i++) {
                  var m = mutations[i];
                  if (m.type === "attributes") {
                    collectElement(m.target);
                  } else if (m.addedNodes) {
                    for (var j = 0; j < m.addedNodes.length; j++) {
                      var n = m.addedNodes[j];
                      if (n.nodeType === 1) {
                        collectElement(n);
                        if (n.children && n.children.length > 0 && typeof n.querySelectorAll === "function") {
                          var sub = n.querySelectorAll("[class],[id]");
                          for (var k = 0; k < sub.length && k < 256; k++) collectElement(sub[k]);
                        }
                      }
                    }
                  }
                }
                scheduleFlush();
              });
              obs.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["class", "id"] });
              window.__verticalShieldGenericMO = obs;
            }
          };

          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", start, { once: true });
          } else {
            start();
          }
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)
    }

    static func makeYouTubeShieldScript(allowLoopbackFixture: Bool = false) -> WKUserScript {
        let hostCheck = allowLoopbackFixture
            ? "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com') || h === '127.0.0.1' || h === 'localhost')) return;"
            : "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com'))) return;"

        let source = """
        (function () {
          "use strict";
          \(hostCheck)
          if (window.__verticalYTShieldInstalled) return;
          Object.defineProperty(window, "__verticalYTShieldInstalled", { value: true, configurable: false });
          if (typeof window.__verticalShieldActive === "undefined") {
            window.__verticalShieldActive = true;
          }

          var AD_KEYS = ["adPlacements", "playerAds", "adSlots", "adBreakHeartbeatParams"];
          var AD_RENDERER_KEYS = {
            adSlotRenderer: true,
            promotedSparklesWebRenderer: true,
            promotedSparklesTextSearchRenderer: true,
            inFeedAdLayoutRenderer: true,
            displayAdRenderer: true,
            actionCompanionAdRenderer: true,
            companionSlotRenderer: true,
            bannerPromoRenderer: true,
            statementBannerRenderer: true,
            brandVideoSingletonRenderer: true,
            brandVideoShelfRenderer: true
          };

          function isAdEntry(item) {
            if (!item || typeof item !== "object") return false;
            var keys = Object.keys(item);
            for (var i = 0; i < keys.length; i++) {
              if (AD_RENDERER_KEYS[keys[i]]) return true;
            }
            if (item.richItemRenderer && item.richItemRenderer.content && isAdEntry(item.richItemRenderer.content)) {
              return true;
            }
            return false;
          }

          function prunePayload(obj, depth) {
            if (!window.__verticalShieldActive || !obj || typeof obj !== "object" || depth > 14) return obj;
            if (Array.isArray(obj)) {
              var write = 0;
              for (var i = 0; i < obj.length; i++) {
                var el = obj[i];
                if (isAdEntry(el)) continue;
                prunePayload(el, depth + 1);
                obj[write++] = el;
              }
              obj.length = write;
              return obj;
            }
            for (var k = 0; k < AD_KEYS.length; k++) {
              var ak = AD_KEYS[k];
              if (ak in obj) {
                if (Array.isArray(obj[ak])) obj[ak] = [];
                else delete obj[ak];
              }
            }
            var keys = Object.keys(obj);
            for (var j = 0; j < keys.length; j++) {
              var key = keys[j];
              if (AD_RENDERER_KEYS[key]) {
                delete obj[key];
                continue;
              }
              var val = obj[key];
              if (val && typeof val === "object") {
                prunePayload(val, depth + 1);
              }
            }
            return obj;
          }

          // 1. Intercept window.ytInitialPlayerResponse and window.ytInitialData before YouTube reads them.
          function trapGlobal(name) {
            try {
              var current = window[name];
              if (current && typeof current === "object") prunePayload(current, 0);
              Object.defineProperty(window, name, {
                configurable: true,
                enumerable: true,
                get: function () { return current; },
                set: function (val) {
                  if (val && typeof val === "object" && window.__verticalShieldActive) {
                    try { prunePayload(val, 0); } catch (_) {}
                  }
                  current = val;
                }
              });
            } catch (_) {}
          }
          trapGlobal("ytInitialPlayerResponse");
          trapGlobal("ytInitialData");

          // 2. Prune /youtubei/v1/{player,next,browse,search} JSON responses from fetch().
          var TARGET_PATH = /\\/youtubei\\/v1\\/(player|next|browse|search)(\\?|$)/;
          var origFetch = window.fetch;
          if (typeof origFetch === "function") {
            window.fetch = function (input, init) {
              var urlStr = typeof input === "string" ? input : (input && input.url ? input.url : "");
              var promise = origFetch.apply(this, arguments);
              if (!window.__verticalShieldActive || !TARGET_PATH.test(urlStr)) return promise;
              return promise.then(function (resp) {
                try {
                  var ct = resp.headers && resp.headers.get("content-type") || "";
                  if (ct.indexOf("application/json") === -1) return resp;
                  return resp.clone().text().then(function (txt) {
                    try {
                      var parsed = JSON.parse(txt);
                      prunePayload(parsed, 0);
                      var headers = new Headers(resp.headers);
                      headers.delete("content-length");
                      return new Response(JSON.stringify(parsed), {
                        status: resp.status,
                        statusText: resp.statusText,
                        headers: headers
                      });
                    } catch (_) {
                      return resp;
                    }
                  }, function () { return resp; });
                } catch (_) {
                  return resp;
                }
              });
            };
          }

          // 3. Fallback: if an inline ad still enters `.ad-showing` state, fast-forward/skip ONLY while ad is active.
          var sweepTimer = null;
          var bodyScanTimer = null;
          var bodyDeadlineTimer = null;
          var observedPlayer = null;
          var playerObs = null;
          var bodyObs = null;

          function clearSweepTimer() {
            if (sweepTimer !== null) {
              clearTimeout(sweepTimer);
              sweepTimer = null;
            }
          }

          function stopBodyDiscovery() {
            if (bodyScanTimer !== null) {
              clearTimeout(bodyScanTimer);
              bodyScanTimer = null;
            }
            if (bodyDeadlineTimer !== null) {
              clearTimeout(bodyDeadlineTimer);
              bodyDeadlineTimer = null;
            }
            if (bodyObs) {
              bodyObs.disconnect();
            }
          }

          var savedMutedBeforeAd = null;

          function isAdState(player) {
            return !!(player && (player.classList.contains("ad-showing") || player.classList.contains("ad-interrupting")));
          }

          function restoreAdMuteIfNeeded(player) {
            if (savedMutedBeforeAd === null) return;
            var targetMuted = savedMutedBeforeAd;
            savedMutedBeforeAd = null;
            var p = (player && player.isConnected) ? player : document.querySelector(".html5-video-player");
            var video = p ? p.querySelector("video") : null;
            if (video && video.muted !== targetMuted) {
              video.muted = targetMuted;
            }
          }

          function sweepPlayerAd() {
            sweepTimer = null;
            if (!window.__verticalShieldActive) {
              restoreAdMuteIfNeeded(observedPlayer);
              return;
            }
            var player = observedPlayer && observedPlayer.isConnected ? observedPlayer : document.querySelector(".html5-video-player");
            if (!player) return;
            if (player !== observedPlayer) {
              attachPlayerObserver(player);
            }
            if (isAdState(player)) {
              var video = player.querySelector("video");
              if (video) {
                if (savedMutedBeforeAd === null) {
                  savedMutedBeforeAd = !!video.muted;
                }
                if (!video.muted) {
                  video.muted = true;
                }
                if (isFinite(video.duration) && video.duration > 0 && video.currentTime < video.duration - 0.1) {
                  try { video.currentTime = video.duration; } catch (_) {}
                }
              }
              var skipBtn = player.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern");
              if (skipBtn && typeof skipBtn.click === "function") {
                try { skipBtn.click(); } catch (_) {}
              }
            } else {
              restoreAdMuteIfNeeded(player);
            }
          }

          function scheduleSweep() {
            if (sweepTimer !== null) return;
            sweepTimer = setTimeout(sweepPlayerAd, 120);
          }

          function onPlayerClassMutation() {
            if (!window.__verticalShieldActive || !isAdState(observedPlayer)) {
              clearSweepTimer();
              restoreAdMuteIfNeeded(observedPlayer);
              return;
            }
            scheduleSweep();
          }

          function attachPlayerObserver(player) {
            if (playerObs) { playerObs.disconnect(); }
            observedPlayer = player;
            playerObs = new MutationObserver(onPlayerClassMutation);
            playerObs.observe(player, { attributes: true, attributeFilter: ["class"] });
            stopBodyDiscovery();
          }

          function scanForPlayer() {
            bodyScanTimer = null;
            if (!window.__verticalShieldActive || document.hidden || !document.body) return;
            var found = document.querySelector(".html5-video-player");
            if (found) {
              attachPlayerObserver(found);
              if (isAdState(found)) { scheduleSweep(); }
            }
          }

          if (typeof MutationObserver === "function") {
            var startObserver = function () {
              stopBodyDiscovery();
              if (!window.__verticalShieldActive || document.hidden || !document.body) return;
              if (observedPlayer && observedPlayer.isConnected) {
                if (isAdState(observedPlayer)) { sweepPlayerAd(); }
                return;
              }
              var player = document.querySelector(".html5-video-player");
              if (player) {
                attachPlayerObserver(player);
                if (isAdState(player)) { sweepPlayerAd(); }
                return;
              }
              if (!bodyObs) {
                bodyObs = new MutationObserver(function () {
                  if (bodyScanTimer !== null || document.hidden) return;
                  bodyScanTimer = setTimeout(scanForPlayer, 150);
                });
              }
              bodyObs.observe(document.body, { childList: true, subtree: true });
              // Avoid leaving a subtree observer attached indefinitely on non-player feeds (Home, Search, Subscriptions).
              bodyDeadlineTimer = setTimeout(stopBodyDiscovery, 4000);
            };
            if (document.readyState === "loading") {
              document.addEventListener("DOMContentLoaded", startObserver, { once: true });
            } else {
              startObserver();
            }
            document.addEventListener("yt-navigate-finish", startObserver, { passive: true });
            document.addEventListener("visibilitychange", function () {
              if (document.hidden) {
                clearSweepTimer();
                stopBodyDiscovery();
              } else if (!observedPlayer || !observedPlayer.isConnected) {
                startObserver();
              }
            }, { passive: true });
          }
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }
}
