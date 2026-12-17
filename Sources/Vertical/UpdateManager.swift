import AppKit
import Foundation
import Sparkle

/// User-controlled Sparkle 2 software update coordinator.
///
/// Design guarantees:
/// - Never contacts an invented or non-HTTPS remote feed URL.
/// - Public feed (`SUFeedURL`) is never modified by the opt-in private local channel.
/// - Private local channel defaults to `false` (strictly opt-in) and accepts only HTTPS
///   or local loopback (`127.0.0.1` / `localhost` / `::1`) URLs with an explicit port.
/// - Automatic checks and automatic downloads default to `false` until explicit user consent.
/// - Never disables EdDSA signature verification (`SUPublicEDKey`).
/// - Never sends telemetry or system profile data (`sendsSystemProfile == false`).
/// - Flushes browser session/history/Spaces state synchronously before Sparkle relaunches.
@MainActor
final class UpdateManager: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    enum UpdateChannel: String, Equatable {
        case unconfigured
        case publicHTTPS
        case privateLocal
    }

    enum UpdatePhase: Equatable {
        case unconfigured
        case idle
        case checking
        case available(version: String)
        case downloading(version: String)
        case extracting(version: String)
        case readyToInstall(version: String)
        case readyToInstallOnQuit(version: String)
        case deferred(version: String)
        case skipped(version: String)
        case upToDate
        case error(message: String)
    }

    static let shared = UpdateManager()

    private static let automaticChecksKey = "SUEnableAutomaticChecks"
    private static let automaticDownloadsKey = "SUAutomaticallyUpdate"
    private static let privateChannelOptInKey = "VerticalPrivateUpdateChannelEnabled"
    private static let privateChannelURLKey = "VerticalPrivateUpdateFeedURL"

    private var controller: SPUStandardUpdaterController?
    private var canCheckObserver: NSKeyValueObservation?
    private let publicFeedURL: String?
    private let bundledPrivateFeedURL: String?
    private var configuredPublicEDKey: String?
    private var qaFeedOverrideURL: String?

    var onStatusChanged: (() -> Void)?
    var onWillRelaunchForUpdate: (() -> Void)?
    #if VERTICAL_ISOLATED_BUILD
    var qaDebugLog: ((String) -> Void)?
    #endif

    private(set) var phase: UpdatePhase = .unconfigured
    private(set) var statusMessage: String = ""
    private(set) var pendingInstallOnQuitVersion: String?
    private(set) var privateChannelFeedback: String?
    private(set) var privateChannelFeedbackIsError: Bool = false

    var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "48"
    }

    var hasValidPublicEDKey: Bool {
        configuredPublicEDKey != nil
    }

    var privateChannelEnabled: Bool {
        get {
            guard hasValidPublicEDKey else { return false }
            return UserDefaults.standard.bool(forKey: Self.privateChannelOptInKey)
        }
        set {
            if newValue && !hasValidPublicEDKey {
                UserDefaults.standard.set(false, forKey: Self.privateChannelOptInKey)
                privateChannelFeedback = tr("El canal privado requiere una clave pública EdDSA válida en la compilación.")
                privateChannelFeedbackIsError = true
                onStatusChanged?()
                return
            }

            UserDefaults.standard.set(newValue, forKey: Self.privateChannelOptInKey)
            privateChannelFeedback = nil
            privateChannelFeedbackIsError = false
            pendingInstallOnQuitVersion = nil

            if newValue && effectivePrivateFeedURL == nil {
                statusMessage = tr("Activa una URL local (127.0.0.1/localhost) o HTTPS válida para el canal privado.")
                phase = .unconfigured
            }

            syncUpdaterConfigurationAfterChannelChange()
        }
    }

    var privateFeedURL: String {
        if let stored = UserDefaults.standard.string(forKey: Self.privateChannelURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        return bundledPrivateFeedURL ?? ""
    }

    private var effectivePrivateFeedURL: String? {
        let candidate = privateFeedURL
        guard !candidate.isEmpty, Self.isValidPrivateLocalFeedURL(candidate) else {
            return nil
        }
        return candidate
    }

    var activeFeedURL: String? {
        if let qaFeedOverrideURL {
            return qaFeedOverrideURL
        }
        if privateChannelEnabled {
            return effectivePrivateFeedURL
        }
        return publicFeedURL
    }

    var activeChannel: UpdateChannel {
        guard hasValidPublicEDKey else { return .unconfigured }
        if qaFeedOverrideURL != nil {
            return .privateLocal
        }
        if privateChannelEnabled {
            return effectivePrivateFeedURL != nil ? .privateLocal : .unconfigured
        }
        return publicFeedURL != nil ? .publicHTTPS : .unconfigured
    }

    var isFeedConfigured: Bool {
        activeChannel != .unconfigured
    }

    var canCheckForUpdates: Bool {
        guard isFeedConfigured else { return true }
        return controller?.updater.canCheckForUpdates ?? true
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

    static func isValidPublicFeedURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || $0.value < 0x20 }),
              let url = URLComponents(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else {
            return false
        }
        return true
    }

    static func isValidPrivateLocalFeedURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || $0.value < 0x20 }),
              let url = URLComponents(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" {
            let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
            let hasValidPort = (url.port ?? 0) > 0 && (url.port ?? 0) <= 65_535
            return isLoopback && hasValidPort
        }
        return false
    }

    private override init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let rawPublicFeed = (info["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPrivateFeed = (info["VerticalPrivateFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let rawPublicFeed, Self.isValidPublicFeedURL(rawPublicFeed) {
            self.publicFeedURL = rawPublicFeed
        } else {
            self.publicFeedURL = nil
        }

        if let rawPrivateFeed, Self.isValidPrivateLocalFeedURL(rawPrivateFeed) {
            self.bundledPrivateFeedURL = rawPrivateFeed
        } else {
            self.bundledPrivateFeedURL = nil
        }

        if let rawKey, Data(base64Encoded: rawKey)?.count == 32 {
            self.configuredPublicEDKey = rawKey
        } else {
            self.configuredPublicEDKey = nil
        }

        super.init()

        UserDefaults.standard.register(defaults: [
            Self.automaticChecksKey: false,
            Self.automaticDownloadsKey: false,
            Self.privateChannelOptInKey: false
        ])

        if isFeedConfigured {
            phase = .idle
            startUpdaterController()
        } else {
            phase = .unconfigured
            statusMessage = tr("Feed HTTPS y firma EdDSA pendientes de configuración de distribución.")
        }
    }

    @discardableResult
    func setPrivateFeedURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.privateChannelURLKey)
            privateChannelFeedback = nil
            privateChannelFeedbackIsError = false
            syncUpdaterConfigurationAfterChannelChange()
            return true
        }
        guard Self.isValidPrivateLocalFeedURL(trimmed) else {
            privateChannelFeedback = tr("La URL del canal privado debe usar HTTPS o loopback local (http://127.0.0.1:puerto/…).")
            privateChannelFeedbackIsError = true
            onStatusChanged?()
            return false
        }
        UserDefaults.standard.set(trimmed, forKey: Self.privateChannelURLKey)
        privateChannelFeedback = tr("Canal privado local configurado.")
        privateChannelFeedbackIsError = false
        pendingInstallOnQuitVersion = nil
        syncUpdaterConfigurationAfterChannelChange()
        return true
    }

    private func syncUpdaterConfigurationAfterChannelChange() {
        if isFeedConfigured {
            if case .unconfigured = phase {
                phase = .idle
            }
            if activeChannel == .privateLocal {
                statusMessage = tr("Canal privado local listo con verificación EdDSA.")
            } else {
                statusMessage = ""
            }
            startUpdaterController()
            if let updater = controller?.updater {
                updater.automaticallyChecksForUpdates = UserDefaults.standard.bool(forKey: Self.automaticChecksKey)
                updater.automaticallyDownloadsUpdates = updater.automaticallyChecksForUpdates
                    && UserDefaults.standard.bool(forKey: Self.automaticDownloadsKey)
                if updater.automaticallyChecksForUpdates {
                    updater.resetUpdateCycleAfterShortDelay()
                }
            }
        } else {
            phase = .unconfigured
            if let updater = controller?.updater {
                updater.automaticallyChecksForUpdates = false
                updater.automaticallyDownloadsUpdates = false
            }
            if statusMessage.isEmpty || !privateChannelEnabled {
                statusMessage = tr("Feed HTTPS y firma EdDSA pendientes de configuración de distribución.")
            }
        }
        onStatusChanged?()
    }

    private func startUpdaterController() {
        guard controller == nil, isFeedConfigured else { return }
        let std = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        std.updater.automaticallyChecksForUpdates = UserDefaults.standard.bool(forKey: Self.automaticChecksKey)
        std.updater.automaticallyDownloadsUpdates = std.updater.automaticallyChecksForUpdates
            && UserDefaults.standard.bool(forKey: Self.automaticDownloadsKey)
        std.updater.sendsSystemProfile = false
        self.controller = std
        self.canCheckObserver = std.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.onStatusChanged?()
            }
        }
        std.startUpdater()
    }

    func checkForUpdates() {
        guard isFeedConfigured else {
            phase = .unconfigured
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
        guard let controller else { return }
        guard controller.updater.canCheckForUpdates else {
            onStatusChanged?()
            return
        }
        if !controller.updater.sessionInProgress {
            phase = .checking
            statusMessage = tr("Comprobando actualizaciones…")
            onStatusChanged?()
        }
        controller.checkForUpdates(nil)
    }

    func installPendingUpdateNow() {
        guard pendingInstallOnQuitVersion != nil else { return }
        checkForUpdates()
    }

    private func classifiedErrorMessage(for error: NSError) -> String? {
        if error.domain == SUSparkleErrorDomain {
            switch error.code {
            case Int(SUError.noUpdateError.rawValue):
                return nil
            case Int(SUError.installationCanceledError.rawValue),
                 Int(SUError.installationAuthorizeLaterError.rawValue):
                return tr("Instalación de actualización cancelada.")
            case Int(SUError.signatureError.rawValue),
                 Int(SUError.validationError.rawValue):
                return tr("La firma EdDSA o la validación de la actualización no es válida.")
            case Int(SUError.downloadError.rawValue):
                return tr("No se pudo descargar la actualización: %@", error.localizedDescription)
            case Int(SUError.unarchivingError.rawValue):
                return tr("No se pudo extraer la actualización: %@", error.localizedDescription)
            case Int(SUError.appcastParseError.rawValue),
                 Int(SUError.appcastError.rawValue),
                 Int(SUError.resumeAppcastError.rawValue):
                return tr("No se pudo leer el canal de actualizaciones: %@", error.localizedDescription)
            case Int(SUError.runningFromDiskImageError.rawValue),
                 Int(SUError.runningTranslocated.rawValue):
                return tr("Mueve Vertical a Aplicaciones antes de actualizar.")
            case Int(SUError.fileCopyFailure.rawValue),
                 Int(SUError.authenticationFailure.rawValue),
                 Int(SUError.missingUpdateError.rawValue),
                 Int(SUError.missingInstallerToolError.rawValue),
                 Int(SUError.relaunchError.rawValue),
                 Int(SUError.installationError.rawValue),
                 Int(SUError.downgradeError.rawValue),
                 Int(SUError.installationWriteNoPermissionError.rawValue):
                return tr("No se pudo instalar la actualización: %@", error.localizedDescription)
            default:
                break
            }
        }
        return tr("No se pudo completar la actualización: %@", error.localizedDescription)
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated {
            activeFeedURL
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        let allowed = MainActor.assumeIsolated { isFeedConfigured }
        if !allowed {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.invalidFeedURLError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: tr("No hay un canal de actualizaciones configurado.")]
            )
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("didFindValidUpdate version=\(item.versionString) display=\(version)")
            #endif
            self.phase = .available(version: version)
            self.statusMessage = tr("Actualización disponible: %@", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let nsError = error as NSError
        let reasonValue = (nsError.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.intValue
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("updaterDidNotFindUpdate(error:) code=\(nsError.code) reason=\(reasonValue ?? -1) desc=\(nsError.localizedDescription)")
            #endif
            self.pendingInstallOnQuitVersion = nil
            self.phase = .upToDate
            if reasonValue == Int(SPUNoUpdateFoundReason.systemIsTooOld.rawValue) {
                self.statusMessage = tr("La actualización disponible requiere una versión más reciente de macOS.")
            } else if reasonValue == Int(SPUNoUpdateFoundReason.hardwareDoesNotSupportARM64.rawValue) {
                self.statusMessage = tr("La actualización disponible requiere un Mac con Apple silicon.")
            } else {
                self.statusMessage = tr("Vertical está actualizado.")
            }
            self.onStatusChanged?()
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            self.pendingInstallOnQuitVersion = nil
            self.phase = .upToDate
            self.statusMessage = tr("Vertical está actualizado.")
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        let version = updateItem.displayVersionString
        let stage = state.stage
        Task { @MainActor in
            switch choice {
            case .install:
                if stage == .installing {
                    self.pendingInstallOnQuitVersion = nil
                    self.phase = .readyToInstall(version: version)
                    self.statusMessage = tr("Instalando actualización %@…", version)
                }
            case .dismiss:
                if stage == .installing {
                    self.pendingInstallOnQuitVersion = version
                    self.phase = .readyToInstallOnQuit(version: version)
                    self.statusMessage = tr("Actualización %@ lista para instalar al cerrar.", version)
                } else {
                    self.phase = .deferred(version: version)
                    self.statusMessage = tr("Actualización %@ aplazada.", version)
                }
            case .skip:
                if stage == .installing {
                    self.pendingInstallOnQuitVersion = nil
                }
                self.phase = .skipped(version: version)
                self.statusMessage = tr("Versión %@ omitida.", version)
            @unknown default:
                break
            }
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        let version = item.displayVersionString
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("willDownloadUpdate url=\(request.url?.absoluteString ?? "nil")")
            #endif
            self.phase = .downloading(version: version)
            self.statusMessage = tr("Descargando actualización %@…", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("didDownloadUpdate version=\(version)")
            #endif
            self.statusMessage = tr("Actualización %@ descargada.", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("failedToDownloadUpdate err=\(message)")
            #endif
            self.phase = .error(message: message)
            self.statusMessage = tr("No se pudo descargar la actualización: %@", message)
            self.onStatusChanged?()
        }
    }

    nonisolated func userDidCancelDownload(_ updater: SPUUpdater) {
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("userDidCancelDownload")
            #endif
            self.phase = .idle
            self.statusMessage = tr("Descarga de actualización cancelada.")
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willExtractUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("willExtractUpdate version=\(version)")
            #endif
            self.phase = .extracting(version: version)
            self.statusMessage = tr("Verificando y preparando la actualización %@…", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("didExtractUpdate version=\(version)")
            #endif
            self.pendingInstallOnQuitVersion = version
            self.phase = .readyToInstall(version: version)
            self.statusMessage = tr("Actualización %@ lista para instalar y reiniciar.", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            self.pendingInstallOnQuitVersion = nil
            self.statusMessage = tr("Instalando actualización %@…", version)
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        Task { @MainActor in
            self.pendingInstallOnQuitVersion = version
            self.phase = .readyToInstallOnQuit(version: version)
            self.statusMessage = tr("Actualización %@ lista para instalar al cerrar.", version)
            self.onStatusChanged?()
        }
        return false
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let nsError = error as NSError
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("didAbortWithError domain=\(nsError.domain) code=\(nsError.code) desc=\(nsError.localizedDescription)")
            #endif
            guard let message = self.classifiedErrorMessage(for: nsError) else {
                return
            }
            self.pendingInstallOnQuitVersion = nil
            if nsError.domain == SUSparkleErrorDomain,
               (nsError.code == Int(SUError.installationCanceledError.rawValue)
                || nsError.code == Int(SUError.installationAuthorizeLaterError.rawValue)) {
                self.phase = .idle
            } else {
                self.phase = .error(message: message)
            }
            self.statusMessage = message
            self.onStatusChanged?()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        let errDesc = (error as NSError?)?.localizedDescription ?? "nil"
        Task { @MainActor in
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("didFinishUpdateCycleFor check=\(updateCheck.rawValue) error=\(errDesc)")
            #endif
            if error == nil, self.phase == .checking {
                self.phase = .idle
                self.statusMessage = tr("Comprobación de actualizaciones cancelada.")
            }
            self.onStatusChanged?()
        }
    }

    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        MainActor.assumeIsolated {
            self.pendingInstallOnQuitVersion = nil
            self.onWillRelaunchForUpdate?()
        }
    }

    // MARK: - SPUStandardUserDriverDelegate

    nonisolated func standardUserDriverWillShowModalAlert() {
        MainActor.assumeIsolated {
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("standardUserDriverWillShowModalAlert")
            #endif
        }
    }

    nonisolated func standardUserDriverDidShowModalAlert() {
        MainActor.assumeIsolated {
            #if VERTICAL_ISOLATED_BUILD
            self.qaDebugLog?("standardUserDriverDidShowModalAlert")
            #endif
        }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let version = update.displayVersionString
        let stage = state.stage
        Task { @MainActor in
            switch stage {
            case .notDownloaded:
                self.phase = .available(version: version)
                self.statusMessage = tr("Actualización disponible: %@", version)
            case .downloaded:
                self.phase = .available(version: version)
                self.statusMessage = tr("Actualización %@ descargada y lista para continuar.", version)
            case .installing:
                self.phase = .readyToInstall(version: version)
                self.statusMessage = tr("Actualización %@ lista para instalar y reiniciar.", version)
            @unknown default:
                break
            }
            self.onStatusChanged?()
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in
            if self.phase == .checking {
                self.phase = .idle
                self.statusMessage = tr("Comprobación de actualizaciones cancelada.")
            } else if case .readyToInstall(let version) = self.phase {
                self.pendingInstallOnQuitVersion = version
                self.phase = .readyToInstallOnQuit(version: version)
                self.statusMessage = tr("Actualización %@ lista para instalar al cerrar.", version)
            }
            self.onStatusChanged?()
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    func qaConfigureLocalFeed(url: String, publicEDKey: String) {
        guard Self.isValidPrivateLocalFeedURL(url), Data(base64Encoded: publicEDKey)?.count == 32 else {
            return
        }
        self.qaFeedOverrideURL = url
        self.configuredPublicEDKey = publicEDKey
        self.statusMessage = ""
        self.phase = .idle
        onStatusChanged?()
    }

    func qaUpdater() -> SPUUpdater? {
        startUpdaterController()
        return controller?.updater
    }
    #endif
}
