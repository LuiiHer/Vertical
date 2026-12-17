import Foundation
import WebKit

/// Browser-hosted WebSocket transport for `WKWebExtension` service workers.
///
/// WebKit runs an extension's service worker on the main thread of its WebContent process.
/// Calling WebKit's native `new WebSocket(...)` inside a `WKWebExtension` service worker
/// enters `WebCore::WorkerThreadableWebSocketChannel` which blocks on a `BinarySemaphore`
/// waiting for the main thread — permanently deadlocking the worker and every popup page
/// sharing that extension process (reproduced on macOS 27.3 with Bitwarden SignalR push).
///
/// Attribution (MIT License):
/// Architecture and message protocol adapted under the MIT License from `driceroland/Search`
/// (`Sources/Search/ExtensionSocket.swift`, commit `e1e383f3051dbe55fa7c9210570a8528f28d5e47`),
/// Copyright (c) driceroland. Uses 100% public `URLSessionWebSocketTask` and
/// `WKWebExtension.MessagePort` APIs.
@available(macOS 15.4, *)
@MainActor
enum ExtensionSocket {
    /// Internal native-messaging identifier handled strictly in-process by Vertical (never forwarded to external apps).
    static let applicationName = "vertical.internal.websocket"
    private static let maxFrameBytes = 4 * 1024 * 1024

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: nil, delegateQueue: .main)
    }()

    private static var openConnections: [ObjectIdentifier: Connection] = [:]

    static func connect(_ port: WKWebExtension.MessagePort, from context: WKWebExtensionContext) {
        let connection = Connection(port: port, context: context)
        let key = ObjectIdentifier(connection)
        openConnections[key] = connection
        connection.onEnd = { openConnections[key] = nil }
    }

    static func closeAll(for context: WKWebExtensionContext) {
        let connections = openConnections.values.filter { $0.context === context }
        for connection in connections { connection.end(disconnectPort: true) }
    }

    nonisolated static func destination(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "wss" || scheme == "ws", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        return url
    }

    // WebExtension host patterns describe WebSocket endpoints through their HTTP handshake scheme.
    nonisolated static func authorizedDestination(
        _ address: String, hasNativeMessaging: Bool, hasHostAccess: (URL) -> Bool
    ) -> URL? {
        guard hasNativeMessaging, let url = destination(address),
              var handshake = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        handshake.scheme = url.scheme?.lowercased() == "wss" ? "https" : "http"
        guard let permissionURL = handshake.url, hasHostAccess(permissionURL) else { return nil }
        return url
    }

    nonisolated static func allowsNativeHandshake(policy: Any?) -> Bool {
        guard let policy else { return true }
        let source: String
        if let text = policy as? String {
            source = text
        } else if let policy = policy as? [String: Any],
                  let text = policy["extension_pages"] as? String {
            source = text
        } else {
            return false
        }
        // A native handshake cannot enforce a worker's destination CSP.
        return !source.split(separator: ";").contains { directive in
            guard let name = directive.split(whereSeparator: \.isWhitespace).first else { return false }
            return ["connect-src", "default-src"].contains(name.lowercased())
        }
    }

    @MainActor
    final class Connection: NSObject, URLSessionWebSocketDelegate {
        private let port: WKWebExtension.MessagePort
        weak var context: WKWebExtensionContext?
        private var task: URLSessionWebSocketTask?
        private var ended = false
        var onEnd: (() -> Void)?

        init(port: WKWebExtension.MessagePort, context: WKWebExtensionContext) {
            self.port = port
            self.context = context
            super.init()
            port.messageHandler = { [weak self] message, _ in
                MainActor.assumeIsolated { self?.handle(message) }
            }
            port.disconnectHandler = { [weak self] _ in
                MainActor.assumeIsolated { self?.end(disconnectPort: false) }
            }
            post(["ready": true])
        }

        private func handle(_ message: Any?) {
            guard context?.isLoaded == true else { end(disconnectPort: true); return }
            guard let dict = message as? [String: Any] else { return }
            if let address = dict["open"] as? String {
                post(["ready": true])
                guard task == nil, !ended else { return }
                start(
                    address,
                    protocols: dict["protocols"] as? [String] ?? [],
                    userAgent: dict["userAgent"] as? String
                )
            } else if let text = dict["send"] as? String {
                guard text.utf8.count <= ExtensionSocket.maxFrameBytes else { return }
                task?.send(.string(text)) { _ in }
            } else if let b64 = dict["sendBinary"] as? String,
                      let data = Data(base64Encoded: b64),
                      data.count <= ExtensionSocket.maxFrameBytes {
                task?.send(.data(data)) { _ in }
            } else if dict["close"] != nil {
                let code = (dict["close"] as? Int)
                    .flatMap(URLSessionWebSocketTask.CloseCode.init(rawValue:)) ?? .normalClosure
                let reason = (dict["reason"] as? String).map { Data($0.utf8) }
                guard let task else { fail(); return }
                task.cancel(with: code, reason: reason)
            }
        }

        private func start(_ address: String, protocols: [String], userAgent: String?) {
            guard task == nil, let context, context.isLoaded, let host = context.baseURL.host,
                  ExtensionSocket.allowsNativeHandshake(policy: context.webExtension.manifest["content_security_policy"]),
                  let url = ExtensionSocket.authorizedDestination(
                    address, hasNativeMessaging: context.hasPermission(.nativeMessaging),
                    hasHostAccess: { context.hasAccess(to: $0) }
                  ) else {
                fail()
                return
            }
            var request = URLRequest(url: url)
            request.setValue("webkit-extension://\(host)", forHTTPHeaderField: "Origin")
            if let cleanUserAgent = Self.sanitizedHeaderValue(userAgent) {
                request.setValue(cleanUserAgent, forHTTPHeaderField: "User-Agent")
            }
            let cleanProtocols = protocols.compactMap(Self.sanitizedHeaderValue)
            if !cleanProtocols.isEmpty {
                request.setValue(cleanProtocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
            }
            let wsTask = ExtensionSocket.session.webSocketTask(with: request)
            wsTask.maximumMessageSize = ExtensionSocket.maxFrameBytes
            wsTask.delegate = self
            self.task = wsTask
            wsTask.resume()
        }

        private static func sanitizedHeaderValue(_ raw: String?) -> String? {
            guard let raw,
                  !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        private func receiveLoop(for wsTask: URLSessionWebSocketTask) {
            Task { [weak self] in
                while let msg = try? await wsTask.receive() {
                    guard let self, !self.ended else { return }
                    switch msg {
                    case .string(let text):
                        self.post(["text": text])
                    case .data(let data):
                        let b64 = autoreleasepool { data.base64EncodedString() }
                        self.post(["binary": b64])
                    @unknown default:
                        break
                    }
                }
            }
        }

        private func post(_ payload: [String: Any]) {
            guard !port.isDisconnected else { return }
            port.sendMessage(payload, completionHandler: nil)
        }

        private func fail() {
            post(["failed": true])
            post(["closed": 1006, "reason": "", "clean": false])
            end(disconnectPort: true)
        }

        fileprivate func end(disconnectPort: Bool) {
            guard !ended else { return }
            ended = true
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
            if disconnectPort, !port.isDisconnected {
                port.disconnect()
            }
            onEnd?()
        }

        nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocolName: String?) {
            MainActor.assumeIsolated {
                post(["opened": protocolName ?? ""])
                receiveLoop(for: webSocketTask)
            }
        }

        nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
            MainActor.assumeIsolated {
                let reasonStr = reason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                post(["closed": closeCode.rawValue, "reason": reasonStr, "clean": true])
                end(disconnectPort: true)
            }
        }

        nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                    willPerformHTTPRedirection response: HTTPURLResponse,
                                    newRequest request: URLRequest,
                                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            MainActor.assumeIsolated {
                guard !ended else { return }
                if error != nil {
                    fail()
                } else {
                    post(["closed": 1005, "reason": "", "clean": true])
                    end(disconnectPort: true)
                }
            }
        }
    }
}
