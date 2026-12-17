import Foundation
import WebKit

/// Evaluates MV3/WKWebExtension API compatibility, enforces fail-closed native messaging
/// policies, observes runtime errors, and quarantines extensions that enter tight retry storms.
@available(macOS 15.4, *)
@MainActor
final class ExtensionCompatibilityEngine {
    static let shared = ExtensionCompatibilityEngine()

    struct CompatibilityReport: Equatable {
        let extensionID: String
        let unsupportedPermissions: [String]
        let runtimeErrors: [String]
        let quarantinedReason: String?

        var userFacingWarning: String? {
            if let quarantinedReason { return quarantinedReason }
            if !runtimeErrors.isEmpty {
                return tr("Errores de compatibilidad detectados en tiempo de ejecución.")
            }
            return nil
        }
    }

    enum NativeMessagingDecision {
        case deny(code: Int, reason: String)
        case quarantine(code: Int, reason: String)
    }

    static let stormWindowSeconds: TimeInterval = 2.0
    static let stormThreshold = 15

    private var reports: [String: CompatibilityReport] = [:]
    private var observations: [String: NSObjectProtocol] = [:]
    private var rejectedTimestamps: [String: [TimeInterval]] = [:]
    private var quarantinedReasons: [String: String] = [:]

    var onReportUpdated: ((String) -> Void)?
    var onQuarantineRequested: ((String, String) -> Void)?

    private init() {}

    func registerManifestAssessment(extensionID: String, unsupportedPermissions: [String]) {
        let existing = reports[extensionID]
        reports[extensionID] = CompatibilityReport(
            extensionID: extensionID,
            unsupportedPermissions: unsupportedPermissions.sorted(),
            runtimeErrors: existing?.runtimeErrors ?? [],
            quarantinedReason: quarantinedReasons[extensionID]
        )
    }

    func observe(context: WKWebExtensionContext, extensionID: String) {
        unobserve(extensionID: extensionID)
        syncErrors(from: context, extensionID: extensionID)
        observations[extensionID] = NotificationCenter.default.addObserver(
            forName: WKWebExtensionContext.errorsDidUpdateNotification,
            object: context,
            queue: .main
        ) { [weak self, weak context] _ in
            Task { @MainActor in
                guard let self, let context else { return }
                self.syncErrors(from: context, extensionID: extensionID)
            }
        }
    }

    func unobserve(extensionID: String) {
        if let token = observations.removeValue(forKey: extensionID) {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func resetRuntimeState(for extensionID: String) {
        unobserve(extensionID: extensionID)
        rejectedTimestamps.removeValue(forKey: extensionID)
        quarantinedReasons.removeValue(forKey: extensionID)
        if let existing = reports[extensionID] {
            reports[extensionID] = CompatibilityReport(
                extensionID: extensionID,
                unsupportedPermissions: existing.unsupportedPermissions,
                runtimeErrors: [],
                quarantinedReason: nil
            )
        }
    }

    func removeAllState(for extensionID: String) {
        resetRuntimeState(for: extensionID)
        reports.removeValue(forKey: extensionID)
    }

    func report(for extensionID: String) -> CompatibilityReport? {
        reports[extensionID]
    }

    /// Evaluates a native messaging request fail-closed. Never simulates missing hosts or
    /// returns synthetic success; separates known unsupported desktop hosts (which return a clean
    /// error without quarantining/disabling the extension) from malicious retry storms.
    func evaluateNativeMessage(extensionID: String, applicationIdentifier: String?) -> NativeMessagingDecision {
        guard let appID = applicationIdentifier, !appID.isEmpty else {
            return .deny(code: 404, reason: "No application identifier specified")
        }
        if appID == "com.apple.passwordmanager" {
            return .deny(
                code: 403,
                reason: "com.apple.passwordmanager is restricted by macOS Sequoia launch constraints (Parent Process Constraint)"
            )
        }
        if appID == "com.8bit.bitwarden" || appID == "com.bitwarden.desktop" {
            return .deny(
                code: 404,
                reason: "Bitwarden Desktop biometrics native host '\(appID)' is not supported in WKWebExtension; use master password or PIN."
            )
        }

        let key = "\(extensionID)|\(appID)"
        if let existingReason = quarantinedReasons[extensionID] {
            return .quarantine(code: 429, reason: existingReason)
        }

        let now = ProcessInfo.processInfo.systemUptime
        var recent = (rejectedTimestamps[key] ?? []).filter { now - $0 <= Self.stormWindowSeconds }
        recent.append(now)
        rejectedTimestamps[key] = recent

        if recent.count >= Self.stormThreshold {
            let reason = tr("Extensión detenida por bucle de mensajería nativa hacia «%@».", appID)
            quarantinedReasons[extensionID] = reason
            let existing = reports[extensionID]
            reports[extensionID] = CompatibilityReport(
                extensionID: extensionID,
                unsupportedPermissions: existing?.unsupportedPermissions ?? [],
                runtimeErrors: existing?.runtimeErrors ?? [],
                quarantinedReason: reason
            )
            onQuarantineRequested?(extensionID, reason)
            onReportUpdated?(extensionID)
            return .quarantine(code: 429, reason: reason)
        }

        return .deny(code: 404, reason: "Native messaging host '\(appID)' is not registered")
    }

    private func syncErrors(from context: WKWebExtensionContext, extensionID: String) {
        let summaries: [String] = context.errors.prefix(12).map { raw in
            let error = raw as NSError
            let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
            let jsMsg = error.userInfo["WKJavaScriptExceptionMessage"] as? String
                ?? underlying?.userInfo["WKJavaScriptExceptionMessage"] as? String
                ?? ""
            let detail = [error.localizedDescription, jsMsg]
                .filter { !$0.isEmpty }
                .joined(separator: " | ")
            return "\(error.domain):\(error.code) \(detail.prefix(160))"
        }
        let existing = reports[extensionID]
        let updated = CompatibilityReport(
            extensionID: extensionID,
            unsupportedPermissions: existing?.unsupportedPermissions ?? [],
            runtimeErrors: summaries,
            quarantinedReason: quarantinedReasons[extensionID]
        )
        if reports[extensionID] != updated {
            reports[extensionID] = updated
            onReportUpdated?(extensionID)
        }
    }
}
