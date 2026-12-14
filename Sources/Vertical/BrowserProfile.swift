import CryptoKit
import Foundation
import WebKit

/// Isolation is selected once, before constructing a window or WebKit object.
struct BrowserProfile {
    let qaID: UUID?
    let root: URL?
    let sessionFile: URL?
    let websiteStoreID: UUID?

    var isQA: Bool { qaID != nil }
    var credentialNamespace: String {
        qaID.map { "com.vertical.webkit.qa.\($0.uuidString).autofill" } ?? "com.vertical.webkit.autofill"
    }

    var extensionStoreID: UUID? {
        guard let qaID else { return nil }
        let digest = Array(SHA256.hash(data: Data("vertical.qa.extensions.\(qaID.uuidString)".utf8)))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5],
                           digest[6], digest[7], digest[8], digest[9], digest[10], digest[11],
                           digest[12], digest[13], digest[14], digest[15]))
    }

    static func resolve(arguments: [String], bundleIdentifier: String?, forceQA: Bool = false,
                        temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> Self {
        #if VERTICAL_UBO
        let candidatePrefix = "com.vertical.webkit.ubo-qa."
        if let bundleIdentifier, bundleIdentifier.hasPrefix(candidatePrefix),
           let id = UUID(uuidString: String(bundleIdentifier.dropFirst(candidatePrefix.count))),
           !arguments.contains(where: { $0 == "--qa" || $0.hasPrefix("--qa-") }),
           let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let root = support.appendingPathComponent("Vertical uBO QA", isDirectory: true)
                .appendingPathComponent(id.uuidString, isDirectory: true)
            return Self(qaID: id, root: root, sessionFile: root.appendingPathComponent("session.json"),
                        websiteStoreID: id)
        }
        #endif
        let isQA = forceQA || bundleIdentifier == "com.vertical.webkit.qa"
            || arguments.contains { $0 == "--qa" || $0.hasPrefix("--qa-") }
        if isQA {
            let temp = temporaryDirectory.resolvingSymlinksInPath()
            if let fixture = PersistenceQA.parse(arguments) {
                let directory = fixture.directory.resolvingSymlinksInPath()
                if directory.deletingLastPathComponent().path == temp.path,
                   directory.lastPathComponent.hasPrefix("vertical-webkit-qa-") {
                    return Self(qaID: fixture.identifier, root: directory,
                                sessionFile: directory.appendingPathComponent("session.json"),
                                websiteStoreID: fixture.identifier)
                }
            }
            let id = UUID()
            let directory = temp.appendingPathComponent("vertical-qa-\(id.uuidString)", isDirectory: true)
            return Self(qaID: id, root: directory, sessionFile: nil, websiteStoreID: nil)
        }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let root = support?.appendingPathComponent("Vertical WebKit", isDirectory: true)
        return Self(qaID: nil, root: root, sessionFile: root?.appendingPathComponent("session.json"), websiteStoreID: nil)
    }

    func makeWebsiteStore(privateBrowsing: Bool) -> WKWebsiteDataStore {
        if privateBrowsing { return .nonPersistent() }
        if let websiteStoreID { return WKWebsiteDataStore(forIdentifier: websiteStoreID) }
        return isQA ? .nonPersistent() : .default()
    }

    #if VERTICAL_ISOLATED_BUILD
    private static let forceQA = true
    #else
    private static let forceQA = false
    #endif

    static let current = resolve(arguments: CommandLine.arguments, bundleIdentifier: Bundle.main.bundleIdentifier,
                                 forceQA: forceQA)
}
