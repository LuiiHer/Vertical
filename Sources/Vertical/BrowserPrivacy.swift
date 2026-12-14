import AppKit
import CryptoKit
import WebKit

final class OfflineContentRules {
    static let shared = OfflineContentRules()
    private static let identifierPrefix = "vertical-alpha-offline-"

    private(set) var list: WKContentRuleList?
    private(set) var activeIdentifier: String?
    private(set) var compileCount = 0
    private(set) var lookupHitCount = 0

    private var inFlightCompletions: [String: [() -> Void]] = [:]
    private var isCompiling = false
    private var pendingCompileWork: [() -> Void] = []

    func prepare(fixture: PrivacyQA? = nil, profile: BrowserProfile, completion: @escaping () -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.prepare(fixture: fixture, profile: profile, completion: completion) }
            return
        }
        let selectedStore: WKContentRuleListStore?
        let storeKey: String
        if profile.isQA {
            guard let root = profile.root else { completion(); return }
            let directory = root.appendingPathComponent("ContentRules", isDirectory: true)
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { completion(); return }
            selectedStore = WKContentRuleListStore(url: directory)
            storeKey = directory.path
        } else {
            selectedStore = .default()
            storeKey = "default"
        }
        guard let file = Bundle.main.url(forResource: "ContentRules", withExtension: "json"),
              let source = try? String(contentsOf: file, encoding: .utf8),
              let store = selectedStore else { completion(); return }
        let rules: String
        if let fixture, var items = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [[String: Any]] {
            items.append(["trigger": ["url-filter": fixture.trackerFilter, "load-type": ["third-party"]],
                          "action": ["type": "block"]])
            rules = String(decoding: (try? JSONSerialization.data(withJSONObject: items)) ?? Data(source.utf8), as: UTF8.self)
        } else {
            rules = source
        }
        let digest = SHA256.hash(data: Data(rules.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let identifier = "\(Self.identifierPrefix)\(digest)"
        let requestKey = "\(storeKey)|\(identifier)"

        if inFlightCompletions[requestKey] != nil {
            inFlightCompletions[requestKey, default: []].append(completion)
            return
        }
        inFlightCompletions[requestKey] = [completion]

        let finishRequest: (WKContentRuleList?) -> Void = { [weak self] resolvedList in
            guard let self else {
                completion()
                return
            }
            if let resolvedList {
                self.list = resolvedList
                self.activeIdentifier = identifier
                self.cleanupObsoleteLists(in: store, keeping: identifier)
            }
            let callbacks = self.inFlightCompletions.removeValue(forKey: requestKey) ?? []
            callbacks.forEach { $0() }
        }

        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] cached, error in
            DispatchQueue.main.async {
                guard let self else { return }
                #if VERTICAL_ISOLATED_BUILD
                if CommandLine.arguments.contains("--qa-startup-timing") {
                    let state = cached != nil ? "hit" : "miss"
                    fputs("[STARTUP_RULE] lookup=\(state) id=\(identifier) code=\((error as NSError?)?.code ?? 0)\n", stderr)
                }
                #endif
                if let cached {
                    self.lookupHitCount += 1
                    finishRequest(cached)
                    return
                }
                self.enqueueCompile { [weak self] done in
                    guard let self else { done(); return }
                    #if VERTICAL_ISOLATED_BUILD
                    let timing = CommandLine.arguments.contains("--qa-startup-timing")
                    let start = timing ? ProcessInfo.processInfo.systemUptime : 0
                    #endif
                    store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules) { compiled, error in
                        DispatchQueue.main.async {
                            #if VERTICAL_ISOLATED_BUILD
                            if timing {
                                let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1_000
                                fputs("[STARTUP_RULE] compile_ms=\(milliseconds) id=\(identifier) ok=\(compiled != nil) code=\((error as NSError?)?.code ?? 0)\n", stderr)
                            }
                            #endif
                            if compiled != nil {
                                self.compileCount += 1
                            }
                            finishRequest(compiled)
                            done()
                        }
                    }
                }
            }
        }
    }

    private func enqueueCompile(_ work: @escaping (@escaping () -> Void) -> Void) {
        pendingCompileWork.append { [weak self] in
            work {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isCompiling = false
                    self.drainNextCompile()
                }
            }
        }
        drainNextCompile()
    }

    private func drainNextCompile() {
        guard !isCompiling, !pendingCompileWork.isEmpty else { return }
        isCompiling = true
        let next = pendingCompileWork.removeFirst()
        next()
    }

    private func cleanupObsoleteLists(in store: WKContentRuleListStore, keeping activeIdentifier: String) {
        store.getAvailableContentRuleListIdentifiers { identifiers in
            guard let identifiers else { return }
            for candidate in identifiers where candidate.hasPrefix(Self.identifierPrefix) && candidate != activeIdentifier {
                store.removeContentRuleList(forIdentifier: candidate) { _ in }
            }
        }
    }
}

enum SiteIdentity {
    static func host(_ text: String) -> String? {
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard host.utf8.count <= 253,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.utf8.count <= 63 && $0.first != "-" && $0.last != "-" &&
                  $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return nil }
        return host
    }

    static func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(),
              let host = url.host.flatMap(host), ["http", "https"].contains(scheme) else { return nil }
        let defaultPort = scheme == "https" ? 443 : 80
        return "\(scheme)://\(host)\(url.port.map { $0 == defaultPort ? "" : ":\($0)" } ?? "")"
    }

    static func secureOrigin(_ url: URL?) -> String? {
        guard url?.scheme == "https" else { return nil }
        return origin(url)
    }
}

struct PrivacyQA {
    let site: URL
    let downloads: URL

    static func parse(_ args: [String]) -> Self? {
        guard let flag = args.firstIndex(of: "--qa-privacy"), args.count > flag + 2,
              let site = URL(string: args[flag + 1]), site.scheme == "http", site.host == "127.0.0.1",
              site.port != nil else { return nil }
        let directory = URL(fileURLWithPath: args[flag + 2], isDirectory: true).standardizedFileURL
        guard directory.lastPathComponent.hasPrefix("privacy-fixture-"),
              directory.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path else { return nil }
        return Self(site: site, downloads: directory)
    }

    var trackerFilter: String {
        "^http://localhost:\(site.port!)/synthetic-tracker[.]png$"
    }
}

final class BrowserTrackingView: NSView {
    private var region: NSTrackingArea?
    var positionChanged: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let region { removeTrackingArea(region) }
        let tracking = NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .enabledDuringMouseDrag],
            owner: self, userInfo: nil)
        addTrackingArea(tracking)
        region = tracking
    }

    override func mouseEntered(with event: NSEvent) { positionChanged?() }
    override func mouseExited(with event: NSEvent) { positionChanged?() }
}
