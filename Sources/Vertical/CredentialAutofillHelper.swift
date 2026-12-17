import Foundation
import Security
import LocalAuthentication
import WebKit

final class CredentialAutofillHelper {
    private let servicePrefix: String
    private let synthetic: Bool
    private var fixtureCredentials: [String: [String: String]] = [:]

    init(namespace: String, synthetic: Bool) {
        servicePrefix = namespace
        self.synthetic = synthetic
    }

    private func serviceKey(for origin: String) -> String {
        return "\(servicePrefix)::\(origin)"
    }

    /// Stores or updates credentials in macOS Keychain for a specific web origin.
    @discardableResult
    func save(origin: String, username: String, password: String) -> Bool {
        guard !origin.isEmpty, !username.isEmpty, !password.isEmpty else { return false }
        guard let passwordData = password.data(using: .utf8) else { return false }
        let service = serviceKey(for: origin)

        if synthetic {
            fixtureCredentials[service, default: [:]][username] = password
            return true
        }

        // Delete any existing item for this origin and account first
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username,
            kSecValueData as String: passwordData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    /// Lists accounts/usernames saved for an origin without retrieving passwords.
    func listAccounts(for origin: String) -> [String] {
        guard !origin.isEmpty else { return [] }
        let service = serviceKey(for: origin)
        if synthetic { return fixtureCredentials[service].map { $0.keys.sorted() } ?? [] }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    /// Authenticates with Touch ID / macOS credentials and retrieves credentials for an origin.
    func getCredentials(for origin: String, username: String? = nil, completion: @escaping ([(username: String, password: String)]) -> Void) {
        guard !origin.isEmpty else { completion([]); return }
        let service = serviceKey(for: origin)

        if synthetic {
            let matches = fixtureCredentials[service, default: [:]].filter { username == nil || username == $0.key }
            completion(matches.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
            return
        }

        let fetchBlock = { [weak self] in
            guard let self else { completion([]); return }
            let accountsToFetch: [String]
            if let user = username, !user.isEmpty {
                accountsToFetch = [user]
            } else {
                accountsToFetch = self.listAccounts(for: origin)
            }

            var list: [(username: String, password: String)] = []
            for account in accountsToFetch {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecReturnData as String: true
                ]
                var result: AnyObject?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                if status == errSecSuccess, let data = result as? Data, let pwd = String(data: data, encoding: .utf8) {
                    list.append((username: account, password: pwd))
                }
            }
            completion(list)
        }

        let context = LAContext()
        context.localizedCancelTitle = tr("Cancelar")
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: tr("Autorizar autocompletado de contraseñas para %@", String(describing: origin))) { success, _ in
                DispatchQueue.main.async {
                    if success {
                        fetchBlock()
                    } else {
                        completion([])
                    }
                }
            }
        } else {
            completion([])
        }
    }

    /// Deletes a specific credential
    @discardableResult
    func delete(origin: String, username: String) -> Bool {
        let service = serviceKey(for: origin)
        if synthetic { return fixtureCredentials[service]?.removeValue(forKey: username) != nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }

    /// Deletes all credentials for an origin
    @discardableResult
    func deleteAll(for origin: String) -> Bool {
        let service = serviceKey(for: origin)
        if synthetic { return fixtureCredentials.removeValue(forKey: service) != nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }

    /// Imports parsed CSV credentials into macOS Keychain (or synthetic store in QA), deduplicating by (origin, username).
    func importCSV(_ csvText: String) -> PasswordCSVImportResult {
        let parsed = PasswordCSVHelper.parseCredentials(from: csvText)
        var imported = 0
        var duplicated = 0
        var failed = 0
        var cache: [String: Set<String>] = [:]
        for item in parsed.credentials {
            let existing = cache[item.origin] ?? {
                let set = Set(listAccounts(for: item.origin))
                cache[item.origin] = set
                return set
            }()
            if existing.contains(item.username) {
                duplicated += 1
                continue
            }
            if save(origin: item.origin, username: item.username, password: item.password) {
                cache[item.origin, default: []].insert(item.username)
                imported += 1
            } else {
                failed += 1
            }
        }
        return PasswordCSVImportResult(imported: imported, duplicated: duplicated,
                                       skippedMalformed: parsed.skippedMalformed, failed: failed)
    }

    /// Authenticates with Touch ID / macOS user credentials before reading all Keychain items for CSV export.
    func exportAllCredentials(completion: @escaping ([(origin: String, username: String, password: String)]?) -> Void) {
        let collectBlock: () -> [(origin: String, username: String, password: String)] = { [weak self] in
            guard let self else { return [] }
            let prefix = "\(self.servicePrefix)::"
            if self.synthetic {
                var out: [(origin: String, username: String, password: String)] = []
                for (svc, map) in self.fixtureCredentials where svc.hasPrefix(prefix) {
                    let origin = String(svc.dropFirst(prefix.count))
                    for (user, pass) in map.sorted(by: { $0.key < $1.key }) {
                        out.append((origin: origin, username: user, password: pass))
                    }
                }
                return out.sorted { ($0.origin, $0.username) < ($1.origin, $1.username) }
            }
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecReturnAttributes as String: true,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll
            ]
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
            var out: [(origin: String, username: String, password: String)] = []
            for item in items {
                guard let svc = item[kSecAttrService as String] as? String,
                      svc.hasPrefix(prefix),
                      let user = item[kSecAttrAccount as String] as? String,
                      let data = item[kSecValueData as String] as? Data,
                      let pass = String(data: data, encoding: .utf8) else { continue }
                let origin = String(svc.dropFirst(prefix.count))
                out.append((origin: origin, username: user, password: pass))
            }
            return out.sorted { ($0.origin, $0.username) < ($1.origin, $1.username) }
        }

        if synthetic {
            completion(collectBlock())
            return
        }
        let context = LAContext()
        context.localizedCancelTitle = tr("Cancelar")
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: tr("Autorizar exportación de contraseñas guardadas")) { success, _ in
                DispatchQueue.main.async {
                    completion(success ? collectBlock() : nil)
                }
            }
        } else {
            completion(nil)
        }
    }
}
