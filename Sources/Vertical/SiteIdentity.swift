import Foundation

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
