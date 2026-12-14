import Foundation
import WebKit

/// Adapted under the MIT License from `driceroland/Search`
/// (`Sources/Search/ExtensionFetch.swift`, commit `cc88ef4a4f193b992805524102d5b95a5c0812ce`),
/// Copyright (c) 2026 Office Commun / driceroland.
///
/// Helpers retained for isolated compatibility checks. Native ports cannot
/// identify the requesting frame or website data store, so this route is disabled.
@available(macOS 15.4, *)
@MainActor
enum ExtensionFetch {
    static let portName = "com.vertical.webkit.fetch"

    struct HeaderChange: Sendable {
        let name: String
        let operation: String
        let value: String?
    }

    nonisolated static func breaksLine(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0 == "\0" }
    }

    nonisolated static func ruleMayChange(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.isEmpty, !breaksLine(name) else { return false }
        return !["host", "content-length", "connection", "transfer-encoding", "upgrade", "te", "keep-alive", "proxy-connection"].contains(lower)
    }

    nonisolated static func headerChanges(for url: URL, method: String, rules: [[String: Any]]) -> [HeaderChange] {
        var matching: [(priority: Int, id: Int, headers: [[String: Any]])] = []
        var allowPriority: Int?
        for rule in rules {
            guard let action = rule["action"] as? [String: Any],
                  let type = action["type"] as? String,
                  let condition = rule["condition"] as? [String: Any] else { continue }
            let priority = rule["priority"] as? Int ?? 1
            let id = rule["id"] as? Int ?? 0
            guard ruleMatches(condition, url: url, method: method) else { continue }
            if type == "allow" {
                allowPriority = max(allowPriority ?? Int.min, priority)
            } else if type == "modifyHeaders", let reqHeaders = action["requestHeaders"] as? [[String: Any]] {
                matching.append((priority, id, reqHeaders))
            }
        }
        let filtered = matching.filter { entry in
            guard let allow = allowPriority else { return true }
            return entry.priority > allow
        }.sorted { a, b in
            a.priority != b.priority ? a.priority > b.priority : a.id < b.id
        }

        var first: [String: String] = [:]
        var changes: [HeaderChange] = []
        let local = url.host?.lowercased() == "localhost" || url.host == "127.0.0.1" || url.host == "::1"
        for item in filtered {
            for entry in item.headers {
                guard let name = entry["header"] as? String, ruleMayChange(name),
                      let operation = entry["operation"] as? String, ["set", "remove", "append"].contains(operation) else { continue }
                let key = name.lowercased()
                if local && (key == "origin" || key.hasPrefix("sec-")) { continue }
                let value = entry["value"] as? String
                if operation != "remove" {
                    guard let value, !breaksLine(value) else { continue }
                }
                if let decided = first[key], decided != "append" || operation != "append" { continue }
                if first[key] == nil { first[key] = operation }
                changes.append(HeaderChange(name: name, operation: operation, value: value))
            }
        }
        return changes
    }

    nonisolated static func apply(_ changes: [HeaderChange], to request: inout URLRequest) {
        for change in changes {
            switch change.operation {
            case "remove": request.setValue(nil, forHTTPHeaderField: change.name)
            case "set": request.setValue(change.value, forHTTPHeaderField: change.name)
            default: if let value = change.value { request.addValue(value, forHTTPHeaderField: change.name) }
            }
        }
    }

    nonisolated static func ruleMatches(_ c: [String: Any], url: URL, method: String) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let strings = { (key: String) in (c[key] as? [Any])?.compactMap { ($0 as? String)?.lowercased() } }
        let ints = { (key: String) in (c[key] as? [Any])?.compactMap { $0 as? Int } }
        let under = { (domains: [String]) in domains.contains { host == $0 || host.hasSuffix("." + $0) } }
        if c["domainType"] != nil || c["initiatorDomains"] != nil || c["domains"] != nil { return false }
        if let types = strings("resourceTypes"), !types.contains("xmlhttprequest") { return false }
        if let types = strings("excludedResourceTypes"), types.contains("xmlhttprequest") { return false }
        if let methods = strings("requestMethods"), !methods.contains(method.lowercased()) { return false }
        if let methods = strings("excludedRequestMethods"), methods.contains(method.lowercased()) { return false }
        if let domains = strings("requestDomains"), !under(domains) { return false }
        if let domains = strings("excludedRequestDomains"), under(domains) { return false }
        if let tabs = ints("tabIds"), !tabs.contains(-1) { return false }
        if let tabs = ints("excludedTabIds"), tabs.contains(-1) { return false }
        let sensitive = c["isUrlFilterCaseSensitive"] as? Bool ?? false
        let address = url.absoluteString
        if let filter = c["urlFilter"] as? String {
            guard filter.utf8.count <= 4096, address.utf8.count <= 8192 else { return false }
            let hay = sensitive ? address : address.lowercased()
            let needle = sensitive ? filter : filter.lowercased()
            let clean = needle.replacingOccurrences(of: "||", with: "").replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "^", with: "")
            if !clean.isEmpty, !hay.contains(clean) { return false }
        }
        if let source = c["regexFilter"] as? String {
            guard address.utf16.count <= 2048,
                  let regex = try? NSRegularExpression(pattern: source, options: sensitive ? [] : [.caseInsensitive]) else { return false }
            let range = NSRange(address.startIndex..., in: address)
            if regex.firstMatch(in: address, range: range) == nil { return false }
        }
        return true
    }

    nonisolated static func domainMatches(_ host: String, _ cookieDomain: String) -> Bool {
        let domain = cookieDomain.lowercased()
        guard domain.hasPrefix(".") else { return host == domain }
        let bare = String(domain.dropFirst())
        return !bare.isEmpty && (host == bare || host.hasSuffix(domain))
    }

    nonisolated static func pathMatches(_ path: String, _ cookiePath: String) -> Bool {
        let prefix = cookiePath.isEmpty ? "/" : cookiePath
        return path == prefix || (path.hasPrefix(prefix) && (prefix.hasSuffix("/") || path.dropFirst(prefix.count).first == "/"))
    }

    nonisolated static func cookieApplies(_ cookie: HTTPCookie, to url: URL, now: Date = Date()) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if let expires = cookie.expiresDate, expires <= now { return false }
        if cookie.isSecure && url.scheme?.lowercased() != "https" { return false }
        guard domainMatches(host, cookie.domain) else { return false }
        let rawPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        return pathMatches(rawPath.isEmpty ? "/" : rawPath, cookie.path)
    }

}
