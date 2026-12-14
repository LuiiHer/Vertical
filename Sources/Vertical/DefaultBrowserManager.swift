import AppKit
import Foundation

public enum DefaultBrowserStatus: Equatable {
    case isDefault
    case partial
    case notDefault
    case unavailable
}

public protocol DefaultBrowserProviding {
    var applicationBundleURL: URL? { get }
    func defaultApplicationURL(for url: URL) -> URL?
    func setDefaultApplication(at appURL: URL, toOpenURLsWithScheme scheme: String) async throws
}

public struct SystemDefaultBrowserProvider: DefaultBrowserProviding {
    public init() {}

    public var applicationBundleURL: URL? {
        let url = Bundle.main.bundleURL
        return url.pathExtension.lowercased() == "app" ? url : nil
    }

    public func defaultApplicationURL(for url: URL) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    public func setDefaultApplication(at appURL: URL, toOpenURLsWithScheme scheme: String) async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: scheme)
    }
}

@MainActor
public final class DefaultBrowserManager {
    private let provider: any DefaultBrowserProviding
    private static let httpProbe = URL(string: "http://example.com")!
    private static let httpsProbe = URL(string: "https://example.com")!

    public init(provider: any DefaultBrowserProviding = SystemDefaultBrowserProvider()) {
        self.provider = provider
    }

    public func currentStatus() -> DefaultBrowserStatus {
        guard let appURL = provider.applicationBundleURL?.resolvingSymlinksInPath().standardizedFileURL else {
            return .unavailable
        }
        let httpHandler = provider.defaultApplicationURL(for: Self.httpProbe)?.resolvingSymlinksInPath().standardizedFileURL
        let httpsHandler = provider.defaultApplicationURL(for: Self.httpsProbe)?.resolvingSymlinksInPath().standardizedFileURL
        let handlesHTTP = httpHandler == appURL
        let handlesHTTPS = httpsHandler == appURL
        if handlesHTTP && handlesHTTPS { return .isDefault }
        if handlesHTTP || handlesHTTPS { return .partial }
        return .notDefault
    }

    public struct RequestOutcome: Equatable {
        public let status: DefaultBrowserStatus
        public let feedback: String?
        public let isError: Bool
    }

    public func requestSetAsDefault() async -> RequestOutcome {
        guard let appURL = provider.applicationBundleURL else {
            return RequestOutcome(
                status: .unavailable,
                feedback: tr("No se puede cambiar el navegador predeterminado fuera del paquete de la aplicación."),
                isError: true
            )
        }
        do {
            try await provider.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http")
            try await provider.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "https")
        } catch let error as NSError {
            let status = currentStatus()
            if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError {
                return RequestOutcome(
                    status: status,
                    feedback: tr("No se cambió el navegador predeterminado."),
                    isError: false
                )
            }
            return RequestOutcome(
                status: status,
                feedback: error.localizedDescription,
                isError: true
            )
        }
        let status = currentStatus()
        if status == .isDefault {
            return RequestOutcome(status: status, feedback: nil, isError: false)
        }
        return RequestOutcome(
            status: status,
            feedback: tr("No se cambió el navegador predeterminado."),
            isError: false
        )
    }
}
