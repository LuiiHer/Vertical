import AppKit
import Foundation
import Sparkle

/// User-controlled Sparkle 2 software update coordinator.
///
/// Design guarantees:
/// - Never contacts an invented or non-HTTPS feed URL.
/// - Automatic checks and automatic downloads default to `false` until explicit user consent.
/// - Never disables EdDSA signature verification (`SUPublicEDKey`).
/// - Never sends telemetry or system profile data (`sendsSystemProfile == false`).
/// - Flushes browser session/Spaces state synchronously before Sparkle relaunches.
@MainActor
final class UpdateManager: NSObject, SPUUpdaterDelegate {
    static let shared = UpdateManager()

    private static let automaticChecksKey = "SUEnableAutomaticChecks"
    private static let automaticDownloadsKey = "SUAutomaticallyUpdate"

    private var controller: SPUStandardUpdaterController?
    private var configuredFeedURL: String?
    private var configuredPublicEDKey: String?

    var onStatusChanged: (() -> Void)?
    var onWillRelaunchForUpdate: (() -> Void)?

    private(set) var statusMessage: String = ""

    var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
    }

    var isFeedConfigured: Bool {
        configuredFeedURL != nil && configuredPublicEDKey != nil
    }

    var automaticChecksEnabled: Bool {
        get {
            guard isFeedConfigured else { return false }
            return UserDefaults.standard.bool(forKey: Self.automaticChecksKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.automaticChecksKey)
            if !newValue {
                UserDefaults.standard.set(false, forKey: Self.automaticDownloadsKey)
            }
            if let updater = controller?.updater {
                updater.automaticallyChecksForUpdates = isFeedConfigured && newValue
                if !newValue {
                    updater.automaticallyDownloadsUpdates = false
                }
            }
            onStatusChanged?()
        }
    }

    var automaticDownloadsEnabled: Bool {
        get {
            guard isFeedConfigured, automaticChecksEnabled else { return false }
            return UserDefaults.standard.bool(forKey: Self.automaticDownloadsKey)
        }
        set {
            let effective = automaticChecksEnabled && newValue
            UserDefaults.standard.set(effective, forKey: Self.automaticDownloadsKey)
            if let updater = controller?.updater {
                updater.automaticallyDownloadsUpdates = isFeedConfigured && effective
            }
            onStatusChanged?()
        }
    }

    private override init() {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        let rawFeed = (info["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rawFeed, let url = URLComponents(string: rawFeed),
           url.scheme == "https", let host = url.host, !host.isEmpty,
           url.user == nil, url.password == nil, url.fragment == nil,
           let rawKey, Data(base64Encoded: rawKey)?.count == 32 {
            self.configuredFeedURL = rawFeed
            self.configuredPublicEDKey = rawKey
        }

        UserDefaults.standard.register(defaults: [
            Self.automaticChecksKey: false,
            Self.automaticDownloadsKey: false
        ])

        if isFeedConfigured {
            startUpdaterController()
        } else {
            statusMessage = tr("Feed HTTPS y firma EdDSA pendientes de configuración de distribución.")
        }
    }

    private func startUpdaterController() {
        guard controller == nil else { return }
        let std = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        std.updater.automaticallyChecksForUpdates = UserDefaults.standard.bool(forKey: Self.automaticChecksKey)
        std.updater.automaticallyDownloadsUpdates = std.updater.automaticallyChecksForUpdates
            && UserDefaults.standard.bool(forKey: Self.automaticDownloadsKey)
        std.updater.sendsSystemProfile = false
        self.controller = std
        std.startUpdater()
    }

    func checkForUpdates() {
        guard isFeedConfigured else {
            statusMessage = tr("Las actualizaciones aún no están configuradas para esta compilación Pre-Alpha.")
            onStatusChanged?()
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = tr("Actualizaciones no configuradas")
            alert.informativeText = tr("Esta compilación Pre-Alpha aún no tiene un canal HTTPS ni clave pública EdDSA configurados.")
            alert.addButton(withTitle: tr("Aceptar"))
            alert.runModal()
            return
        }
        startUpdaterController()
        statusMessage = tr("Comprobando actualizaciones…")
        onStatusChanged?()
        controller?.checkForUpdates(nil)
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated {
            configuredFeedURL
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Task { @MainActor in
            self.statusMessage = tr("Actualización disponible: %@", item.displayVersionString)
            self.onStatusChanged?()
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            self.statusMessage = tr("Vertical está actualizado.")
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.statusMessage = tr("No se pudo comprobar si hay actualizaciones: %@", message)
            self.onStatusChanged?()
        }
    }

    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        MainActor.assumeIsolated {
            self.onWillRelaunchForUpdate?()
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    func qaConfigureLocalFeed(url: String, publicEDKey: String) {
        self.configuredFeedURL = url
        self.configuredPublicEDKey = publicEDKey
        self.statusMessage = ""
        onStatusChanged?()
    }

    func qaUpdater() -> SPUUpdater? {
        controller?.updater
    }
    #endif
}
