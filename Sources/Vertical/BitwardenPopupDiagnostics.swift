import AppKit
import Foundation
import WebKit

@MainActor
final class BitwardenPopupDiagnostics: ObservableObject {
    static let shared = BitwardenPopupDiagnostics()
    static let extensionID = "nngceckbapebfimnlniiiahkandclblb"

    enum Status { case off, armed, capturing, saving, saved, failed, expired }
    @Published private(set) var status = Status.off

    private var captureID: UUID?
    private var start = 0.0
    private var timestamp = Date()
    private var events: [[String: Any]] = []
    private var timer: Task<Void, Never>?
    private weak var observedPopover: NSPopover?
    private var probePending = false
    private var formSeen = false

    nonisolated static var reportURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("BitwardenDiagnostics", isDirectory: true)
            .appendingPathComponent("Bitwarden-Diagnostic.json")
    }

    func arm() {
        guard status != .saving, status != .armed, status != .capturing else { return }
        status = .armed
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, let self, self.status == .armed else { return }
            self.status = .expired
        }
    }

    func stop() {
        if let captureID { finish(captureID, reason: "stopped") }
        else if status == .armed {
            timer?.cancel()
            timer = nil
            status = .off
        }
    }

    func begin(for id: String) -> UUID? {
        guard id == Self.extensionID, status == .armed else { return nil }
        timer?.cancel()
        let id = UUID()
        captureID = id
        status = .capturing
        start = ProcessInfo.processInfo.systemUptime
        timestamp = Date()
        formSeen = false
        probePending = false
        events.removeAll(keepingCapacity: true)
        append("request", for: id, values: Self.hostMetrics())
        return id
    }

    func append(_ name: String, for id: UUID, values: [String: Any] = [:]) {
        guard id == captureID, events.count < 100 else { return }
        var event = values
        event["event"] = name
        event["ms"] = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        events.append(event)
    }

    static func errorCode(_ error: any Error) -> [String: Any] {
        let error = error as NSError
        let domains = ["WKErrorDomain", "WKWebExtensionContextErrorDomain", "WKWebExtensionErrorDomain",
                       "NSURLErrorDomain", "NSCocoaErrorDomain", "NSPOSIXErrorDomain"]
        var output: [String: Any] = [
            "category": domains.contains(error.domain) ? error.domain : "other",
            "code": error.code,
            "location": "unavailable"
        ]
        guard error.domain == "WKWebExtensionContextErrorDomain" else { return output }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if let underlying {
            output["underlyingCategory"] = domains.contains(underlying.domain) ? underlying.domain : "other"
            output["underlyingCode"] = underlying.code
        }

        // Error descriptions can contain URLs and user data. Only emit fixed
        // labels and allowlisted packaged source names with numeric coordinates.
        let details = [
            error.userInfo["WKJavaScriptExceptionMessage"] as? String,
            underlying?.userInfo["WKJavaScriptExceptionMessage"] as? String,
            error.localizedFailureReason,
            underlying?.localizedFailureReason,
            error.localizedDescription,
            underlying?.localizedDescription
        ].compactMap { $0 }
        let pattern = #"(?<![A-Za-z0-9_./-])(?:background[.]js|popup/(?:index[.]html|main[.]js|polyfills[.]js|vendor[.]js|vendor-angular[.]js)|vertical-ext-compat[.]js):[0-9]{1,7}(?::[0-9]{1,8})?(?![0-9:])"#
        for detail in details {
            if let range = detail.range(of: pattern, options: .regularExpression) {
                output["location"] = String(detail[range])
                break
            }
        }
        let errorKinds = ["TypeError", "ReferenceError", "SyntaxError", "RangeError", "SecurityError",
                          "DataError", "OperationError", "InvalidStateError", "CompileError", "LinkError"]
        output["scriptErrorKind"] = errorKinds.first { kind in
            details.contains { $0.range(of: kind, options: .literal) != nil }
        } ?? "unavailable"
        let shapes = ["undefined is not an object", "null is not an object", "is not a function",
                      "not enough arguments", "cannot read properties of undefined",
                      "cannot read properties of null", "failed to fetch", "unhandled promise rejection"]
        output["scriptErrorShape"] = shapes.first { shape in
            details.contains { $0.range(of: shape, options: .caseInsensitive) != nil }
        } ?? "unavailable"
        let operations = [
            "chrome.runtime.getContexts", "chrome.runtime.connect", "chrome.runtime.sendMessage",
            "chrome.storage.session", "chrome.storage.local", "chrome.storage.managed",
            "chrome.offscreen.createDocument", "chrome.sidePanel.setOptions",
            "chrome.cookies.get", "chrome.tabs.query", "crypto.subtle", "getRandomValues",
            "IndexedDB", "WebAssembly", "WebSocket", "BroadcastChannel", "fetch"
        ]
        output["scriptErrorOperations"] = operations.filter { operation in
            details.contains { $0.range(of: operation, options: .caseInsensitive) != nil }
        }
        return output
    }

    @available(macOS 15.4, *)
    func observe(_ id: UUID, context: WKWebExtensionContext, popup: NSPopover, web: WKWebView?, hostKind: String = "other") {
        guard id == captureID else { return }
        observedPopover = popup
        let safeHostKind = ["extension_popup_host", "native_action_popover"].contains(hostKind) ? hostKind : "other"
        append("popup", for: id, values: [
            "shown": popup.isShown,
            "webViewAvailable": web != nil,
            "hostKind": safeHostKind,
            "popoverWidth": Int(popup.contentSize.width.rounded()),
            "popoverHeight": Int(popup.contentSize.height.rounded()),
            "webAlpha": web.map { Double(($0.alphaValue * 100).rounded() / 100) } ?? -1.0
        ])
        let owner = context.baseURL
        timer = Task { @MainActor [weak self, weak context, weak popup, weak web] in
            for index in 0..<24 {
                guard !Task.isCancelled, let self, id == self.captureID else { return }
                guard let popup, popup.isShown else {
                    self.finish(id, reason: "popup_closed")
                    return
                }
                var sample: [String: Any] = [
                    "contextLoaded": context?.isLoaded == true,
                    "loading": web?.isLoading == true,
                    "popoverWidth": Int(popup.contentSize.width.rounded()),
                    "popoverHeight": Int(popup.contentSize.height.rounded())
                ]
                if let web {
                    sample["progressPercent"] = Int((web.estimatedProgress * 100).rounded())
                    sample["webWidth"] = Int(web.frame.width.rounded())
                    sample["webHeight"] = Int(web.frame.height.rounded())
                    sample["webAlpha"] = Double((web.alphaValue * 100).rounded() / 100)
                    let matches = web.url.map { $0.scheme == owner.scheme && $0.host == owner.host } ?? false
                    sample["extensionOrigin"] = matches
                    if matches, let host = owner.host, !self.probePending, !self.formSeen, index.isMultiple(of: 2) {
                        self.probe(web, host: host, id: id)
                    }
                }
                if index.isMultiple(of: 4) {
                    let errors = context?.errors.prefix(12).map { Self.errorCode($0) } ?? []
                    sample["contextErrors"] = errors
                }
                self.append("sample", for: id, values: sample)
                try? await Task.sleep(for: .milliseconds(500))
            }
            self?.finish(id, reason: "timeout")
        }
    }

    func recordWebContentTerminated(for popup: NSPopover) {
        guard observedPopover === popup, let captureID else { return }
        append("web_content_terminated", for: captureID)
    }

    func closed(_ popup: NSPopover) {
        guard observedPopover === popup, let captureID else { return }
        finish(captureID, reason: "popup_closed")
    }

    private func probe(_ web: WKWebView, host: String, id: UUID) {
        probePending = true
        web.callAsyncJavaScript(#"""
            if (location.protocol !== 'webkit-extension:' || location.hostname !== owner) return null;
            const ua = navigator.userAgent;
            const chrome = ua.match(/(?:^| )Chrome[/]([0-9]+(?:[.][0-9]+){0,3})/);
            const safari = ua.includes('Safari/') && ua.match(/(?:^| )Version[/]([0-9]+(?:[.][0-9]+){0,3})/);
            const hash = (location.hash || '').toLowerCase();
            const routeCategory = !hash || hash === '#/' ? 'empty'
                : hash.includes('intro') ? 'intro'
                : hash.includes('login') ? 'login'
                : hash.includes('lock') ? 'lock'
                : hash.includes('vault') ? 'vault' : 'other';
            const appRoot = document.querySelector('app-root');
            const textLen = (document.body?.innerText || '').trim().length;
            const visibleTextBucket = textLen === 0 ? 'none' : textLen < 20 ? 'short' : 'normal';
            const visibleControls = [...document.querySelectorAll('button, input, a')]
                .some(el => el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden');
            return {
                shim: globalThis.__verticalExtCompatApplied === true,
                form: !!document.querySelector('input[type="email"], input[formcontrolname="email"], input[name="email"]')?.getClientRects().length,
                passwordInput: !!document.querySelector('input[type="password"], input[formcontrolname="masterPassword"]')?.getClientRects().length,
                spinner: !!document.querySelector('app-root > div > i'),
                loading: document.readyState !== 'complete',
                routeCategory,
                appRootChildren: appRoot ? appRoot.children.length : -1,
                visibleTextBucket,
                visibleControls,
                uaFamily: chrome ? 'chrome' : safari ? 'safari' : 'other',
                uaVersion: (chrome || safari)?.[1] ?? ''
            };
            """#, arguments: ["owner": host], in: nil, in: .page) { [weak self] result in
            guard let self, self.captureID == id else { return }
            self.probePending = false
            switch result {
            case .success(let value):
                guard let data = value as? [String: Any] else {
                    self.append("probe_unavailable", for: id)
                    return
                }
                let family = data["uaFamily"] as? String ?? ""
                let version = data["uaVersion"] as? String ?? ""
                let safeVersion = version.range(of: #"^[0-9]{1,4}([.][0-9]{1,4}){0,3}$"#, options: .regularExpression) != nil
                let rawRoute = data["routeCategory"] as? String ?? "other"
                let safeRoute = ["empty", "intro", "login", "lock", "vault", "other"].contains(rawRoute) ? rawRoute : "other"
                let rawBucket = data["visibleTextBucket"] as? String ?? "none"
                let safeBucket = ["none", "short", "normal"].contains(rawBucket) ? rawBucket : "none"
                let appRootChildren = (data["appRootChildren"] as? NSNumber)?.intValue ?? -1
                self.formSeen = data["form"] as? Bool == true
                self.append("probe", for: id, values: [
                    "shim": data["shim"] as? Bool == true,
                    "form": self.formSeen,
                    "passwordInput": data["passwordInput"] as? Bool == true,
                    "spinner": data["spinner"] as? Bool == true,
                    "documentLoading": data["loading"] as? Bool == true,
                    "routeCategory": safeRoute,
                    "appRootChildren": min(99, max(-1, appRootChildren)),
                    "visibleTextBucket": safeBucket,
                    "visibleControls": data["visibleControls"] as? Bool == true,
                    "uaFamily": ["chrome", "safari"].contains(family) ? family : "other",
                    "uaVersion": safeVersion ? version : "unavailable"
                ])
            case .failure(let error):
                self.append("probe_error", for: id, values: Self.errorCode(error))
            }
        }
    }

    func finish(_ id: UUID, reason: String) {
        guard id == captureID else { return }
        var metrics = Self.hostMetrics()
        metrics["probeAwaitingCallback"] = probePending
        append("end", for: id, values: metrics)
        captureID = nil
        timer?.cancel()
        timer = nil
        observedPopover = nil
        status = .saving
        let report: [String: Any] = [
            "schema": 2, "startedUTC": ISO8601DateFormatter().string(from: timestamp), "reason": reason,
            "sampleScope": "vertical_host_only", "webKitProcessMetrics": "unavailable",
            "backgroundEffectiveUA": "unavailable", "backgroundReadyState": "unavailable",
            "events": events
        ]
        events.removeAll()
        guard let bytes = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else {
            status = .failed
            return
        }
        let url = Self.reportURL
        Task { [weak self] in
            let saved = await Task.detached(priority: .utility) {
                do {
                    let directory = url.deletingLastPathComponent()
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values.isDirectory == true, values.isSymbolicLink != true,
                          chmod(directory.path, 0o700) == 0 else { return false }
                    try bytes.write(to: url, options: .atomic)
                    return chmod(url.path, 0o600) == 0
                } catch { return false }
            }.value
            self?.status = saved ? .saved : .failed
        }
    }

    private static func hostMetrics() -> [String: Any] {
        var output: [String: Any] = [:]
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            output["hostCpuMs"] = (Int64(usage.ru_utime.tv_sec) + Int64(usage.ru_stime.tv_sec)) * 1000
                + (Int64(usage.ru_utime.tv_usec) + Int64(usage.ru_stime.tv_usec)) / 1000
        }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            output["hostRssBytes"] = info.resident_size
            output["hostFootprintBytes"] = info.phys_footprint
        }
        return output
    }
}
