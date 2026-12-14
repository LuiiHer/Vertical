import Foundation
import AppKit
@preconcurrency import UserNotifications

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private var configured = false

    func configureIfAvailable() {
        guard !configured, Bundle.main.bundleIdentifier != nil else { return }
        configured = true
        UNUserNotificationCenter.current().delegate = self
    }

    func postBrowserNotification(title: String, body: String, identifier: String = UUID().uuidString) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        configureIfAvailable()
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let deliver = {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                center.add(request, withCompletionHandler: nil)
            }
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                deliver()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { deliver() }
                }
            default:
                break
            }
        }
    }

    struct WebNotificationRequest: Sendable {
        let jsId: String
        let origin: String
        let host: String
        let title: String
        let body: String
        let tag: String
        let silent: Bool
        let tabID: String
        let docNonce: String
        let privateBrowsing: Bool
    }

    struct WebNotificationRecord: Sendable {
        let identifier: String
        let jsId: String
        let origin: String
        let host: String
        let title: String
        let body: String
        let tag: String
        let silent: Bool
        let tabID: String
        let docNonce: String
    }

    private struct TrackedWebNotification {
        let identifier: String
        let jsId: String
        let tabID: String
        let docNonce: String
        let origin: String
    }

    private var activeWebNotifications: [String: TrackedWebNotification] = [:]
    private var recentPostTimestampsByOrigin: [String: [Date]] = [:]
    private let maxTitleLength = 200
    private let maxBodyLength = 1000
    private let maxTagLength = 128
    private let rateLimitCount = 5
    private let rateLimitWindowSeconds: TimeInterval = 10
    private let maxActivePerTab = 20

    // QA hooks for deterministic E2E testing when running without a signed bundle/GUI TCC prompt.
    var qaAuthorizationOverride: UNAuthorizationStatus?
    var qaRecordedWebNotifications: [WebNotificationRecord] = []

    func currentOSAuthorizationStatus(completion: @escaping @MainActor (UNAuthorizationStatus) -> Void) {
        if let override = qaAuthorizationOverride {
            completion(override)
            return
        }
        guard Bundle.main.bundleIdentifier != nil else {
            completion(.denied)
            return
        }
        configureIfAvailable()
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                completion(status)
            }
        }
    }

    func requestOSAuthorizationIfNeeded(completion: @escaping @MainActor (UNAuthorizationStatus) -> Void) {
        if let override = qaAuthorizationOverride {
            completion(override)
            return
        }
        guard Bundle.main.bundleIdentifier != nil else {
            completion(.denied)
            return
        }
        configureIfAvailable()
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            if status == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    Task { @MainActor in
                        completion(granted ? .authorized : .denied)
                    }
                }
            } else {
                Task { @MainActor in
                    completion(status)
                }
            }
        }
    }

    private static func sanitizeTag(_ tag: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = tag.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let cleaned = String(scalars)
        return cleaned.isEmpty ? "tag" : cleaned
    }

    private static func clamp(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        return String(trimmed.prefix(maxLength))
    }

    private func dispatchNotificationEventToTab(tabID: String, docNonce: String, jsId: String, event: String) {
        for win in VerticalController.openWindows {
            if win.dispatchWebNotificationEvent(tabID: tabID, docNonce: docNonce, jsId: jsId, event: event) {
                return
            }
        }
    }

    func postWebNotification(_ req: WebNotificationRequest) {
        guard !req.privateBrowsing, !req.tabID.isEmpty, !req.docNonce.isEmpty else {
            dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
            return
        }
        let now = Date()
        let recent = (recentPostTimestampsByOrigin[req.origin] ?? []).filter { now.timeIntervalSince($0) < rateLimitWindowSeconds }
        if recent.count >= rateLimitCount {
            recentPostTimestampsByOrigin[req.origin] = recent
            dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
            return
        }
        let activeForTab = activeWebNotifications.values.filter { $0.tabID == req.tabID }.count
        if activeForTab >= maxActivePerTab && req.tag.isEmpty {
            dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
            return
        }
        recentPostTimestampsByOrigin[req.origin] = recent + [now]

        let cleanTitle = Self.clamp(req.title, maxLength: maxTitleLength)
        let cleanBody = Self.clamp(req.body, maxLength: maxBodyLength)
        let cleanTag = Self.clamp(req.tag, maxLength: maxTagLength)
        let visibleHost = req.host.isEmpty ? req.origin : req.host
        let identifier = cleanTag.isEmpty
            ? "web-\(req.tabID)-\(req.jsId)"
            : "web-\(req.tabID)-tag-\(Self.sanitizeTag(cleanTag))"

        let tracked = TrackedWebNotification(
            identifier: identifier,
            jsId: req.jsId,
            tabID: req.tabID,
            docNonce: req.docNonce,
            origin: req.origin
        )

        let deliver = { [weak self] in
            guard let self else { return }
            self.activeWebNotifications[identifier] = tracked
            let record = WebNotificationRecord(
                identifier: identifier,
                jsId: req.jsId,
                origin: req.origin,
                host: visibleHost,
                title: cleanTitle.isEmpty ? visibleHost : cleanTitle,
                body: cleanBody,
                tag: cleanTag,
                silent: req.silent,
                tabID: req.tabID,
                docNonce: req.docNonce
            )
            if self.qaAuthorizationOverride != nil {
                if !cleanTag.isEmpty {
                    self.qaRecordedWebNotifications.removeAll { $0.identifier == identifier }
                }
                self.qaRecordedWebNotifications.append(record)
                self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "show")
                return
            }
            guard Bundle.main.bundleIdentifier != nil else {
                self.activeWebNotifications.removeValue(forKey: identifier)
                self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
                return
            }
            self.configureIfAvailable()
            let content = UNMutableNotificationContent()
            content.title = record.title
            content.subtitle = visibleHost
            content.body = cleanBody
            content.sound = req.silent ? nil : .default
            content.userInfo = [
                "origin": req.origin,
                "tabID": req.tabID,
                "docNonce": req.docNonce,
                "jsId": req.jsId
            ]
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    if error != nil {
                        self.activeWebNotifications.removeValue(forKey: identifier)
                        self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
                    } else {
                        self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "show")
                    }
                }
            }
        }

        currentOSAuthorizationStatus { [weak self] status in
            guard let self else { return }
            switch status {
            case .authorized, .provisional:
                deliver()
            case .notDetermined:
                self.requestOSAuthorizationIfNeeded { nextStatus in
                    if nextStatus == .authorized || nextStatus == .provisional {
                        deliver()
                    } else {
                        self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
                    }
                }
            default:
                self.dispatchNotificationEventToTab(tabID: req.tabID, docNonce: req.docNonce, jsId: req.jsId, event: "error")
            }
        }
    }

    func closeWebNotification(tabID: String, docNonce: String, jsId: String) {
        let matching = activeWebNotifications.values.filter {
            $0.tabID == tabID && $0.docNonce == docNonce && $0.jsId == jsId
        }
        guard !matching.isEmpty else { return }
        let ids = matching.map(\.identifier)
        for id in ids {
            activeWebNotifications.removeValue(forKey: id)
        }
        if qaAuthorizationOverride != nil {
            qaRecordedWebNotifications.removeAll { ids.contains($0.identifier) }
        } else if Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        dispatchNotificationEventToTab(tabID: tabID, docNonce: docNonce, jsId: jsId, event: "close")
    }

    func clearWebNotifications(forTabID tabID: String) {
        let ids = activeWebNotifications.values.filter { $0.tabID == tabID }.map(\.identifier)
        guard !ids.isEmpty else { return }
        for id in ids {
            activeWebNotifications.removeValue(forKey: id)
        }
        if qaAuthorizationOverride != nil {
            qaRecordedWebNotifications.removeAll { ids.contains($0.identifier) }
        } else if Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    func qaSimulateNotificationResponse(identifier: String, dismiss: Bool = false) {
        guard let tracked = activeWebNotifications[identifier] else { return }
        handleNotificationResponse(
            identifier: identifier,
            tabID: tracked.tabID,
            docNonce: tracked.docNonce,
            jsId: tracked.jsId,
            origin: tracked.origin,
            isDismiss: dismiss
        )
    }

    private func handleNotificationResponse(
        identifier: String,
        tabID: String?,
        docNonce: String?,
        jsId: String?,
        origin: String?,
        isDismiss: Bool
    ) {
        activeWebNotifications.removeValue(forKey: identifier)
        if qaAuthorizationOverride != nil {
            qaRecordedWebNotifications.removeAll { $0.identifier == identifier }
        }
        if isDismiss {
            if let tabID, let docNonce, let jsId {
                dispatchNotificationEventToTab(tabID: tabID, docNonce: docNonce, jsId: jsId, event: "close")
            }
            return
        }
        if qaAuthorizationOverride == nil {
            NSApp.activate(ignoringOtherApps: true)
        }
        if let tabID {
            for win in VerticalController.openWindows {
                if win.tabs.contains(where: { $0.id == tabID }) {
                    win.selectTabById(tabID)
                    if qaAuthorizationOverride == nil { win.bringToFront() }
                    if let docNonce, let jsId {
                        _ = win.dispatchWebNotificationEvent(tabID: tabID, docNonce: docNonce, jsId: jsId, event: "click")
                    }
                    return
                }
            }
        }
        if let origin, let url = URL(string: origin) {
            for win in VerticalController.openWindows {
                if let matching = win.tabs.first(where: { ($0.data["url"] as? String)?.hasPrefix(url.absoluteString) == true }) {
                    win.selectTabById(matching.id)
                    if qaAuthorizationOverride == nil { win.bringToFront() }
                    return
                }
            }
        }
        if qaAuthorizationOverride == nil {
            VerticalController.focusedWindow?.bringToFront()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let identifier = response.notification.request.identifier
        let tabID = userInfo["tabID"] as? String
        let docNonce = userInfo["docNonce"] as? String
        let jsId = userInfo["jsId"] as? String
        let origin = userInfo["origin"] as? String
        let isDismiss = response.actionIdentifier == UNNotificationDismissActionIdentifier
        Task { @MainActor in
            NotificationManager.shared.handleNotificationResponse(
                identifier: identifier,
                tabID: tabID,
                docNonce: docNonce,
                jsId: jsId,
                origin: origin,
                isDismiss: isDismiss
            )
            completionHandler()
        }
    }
}
