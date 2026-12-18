import CryptoKit
import Foundation
import Security
import WebKit

/// Errors for standard 4-byte length-prefixed JSON native messaging framing.
enum NativeMessagingFramingError: Error, Equatable {
    case invalidJSON
    case emptyPayload
    case messageTooLarge(length: Int)
}

/// Standard WebExtensions stdio wire format: 4-byte little-endian length prefix + UTF-8 JSON.
enum NativeMessagingFraming {
    static let prefixSize = 4
    static let maximumOutboundBytes = 1024 * 1024
    static let maximumInboundBytes = 1024 * 1024

    static func encode(_ message: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(message) else {
            throw NativeMessagingFramingError.invalidJSON
        }
        let payload = try JSONSerialization.data(withJSONObject: message, options: [])
        guard !payload.isEmpty else {
            throw NativeMessagingFramingError.emptyPayload
        }
        guard payload.count <= maximumOutboundBytes else {
            throw NativeMessagingFramingError.messageTooLarge(length: payload.count)
        }
        var frame = Data(capacity: prefixSize + payload.count)
        var leLength = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: &leLength) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    static func decodeNextFrame(from buffer: inout Data) throws -> Any? {
        guard buffer.count >= prefixSize else { return nil }
        let rawLength = buffer.withUnsafeBytes { ptr -> UInt32 in
            ptr.loadUnaligned(as: UInt32.self)
        }
        let length = Int(UInt32(littleEndian: rawLength))
        guard length > 0 else {
            throw NativeMessagingFramingError.emptyPayload
        }
        guard length <= maximumInboundBytes else {
            throw NativeMessagingFramingError.messageTooLarge(length: length)
        }
        let total = prefixSize + length
        guard buffer.count >= total else { return nil }
        let payload = buffer.subdata(in: prefixSize..<total)
        buffer.removeSubrange(0..<total)
        let decoded = try JSONSerialization.jsonObject(with: payload, options: [.fragmentsAllowed])
        guard JSONSerialization.isValidJSONObject(decoded) else {
            throw NativeMessagingFramingError.invalidJSON
        }
        return decoded
    }
}

/// Verified host descriptor; never trusts unverified manifest paths or spoofs other browsers.
struct AuthorizedNativeMessagingHost {
    let name: String
    let executableURL: URL
    let allowedExtensionIDs: Set<String>
    let requirePublisherCRX3: Bool
    let callerOrigin: String?

    init(name: String,
         executableURL: URL,
         allowedExtensionIDs: Set<String>,
         requirePublisherCRX3: Bool,
         callerOrigin: String? = nil) {
        self.name = name
        self.executableURL = executableURL
        self.allowedExtensionIDs = allowedExtensionIDs
        self.requirePublisherCRX3 = requirePublisherCRX3
        self.callerOrigin = callerOrigin
    }
}

enum NativeMessagingBridgeError: Error, LocalizedError {
    case invalidHostName
    case permissionMissing
    case hostNotAuthorized
    case extensionIdentityInvalid
    case backpressureExceeded
    case timeout
    case launchFailed
    case hostExited
    case framingError(NativeMessagingFramingError)

    var errorDescription: String? {
        switch self {
        case .invalidHostName: return "Invalid native messaging host name specified."
        case .permissionMissing: return "Access to the specified native messaging host is forbidden."
        case .hostNotAuthorized: return "Specified native messaging host not found."
        case .extensionIdentityInvalid: return "Access to the specified native messaging host is forbidden."
        case .backpressureExceeded: return "Error when communicating with the native messaging host."
        case .timeout: return "Native host timed out."
        case .launchFailed: return "Failed to start native messaging host."
        case .hostExited: return "Native host has exited."
        case .framingError: return "Error when communicating with the native messaging host."
        }
    }
}

/// On-demand stdio session for one verified extension context and authorized host.
@available(macOS 15.4, *)
@MainActor
final class NativeMessagingSession {
    static let maxPendingOutbound = 32

    let hostName: String
    let contextUniqueID: String

    var onMessage: ((Any) -> Void)?
    var onTermination: ((Error?) -> Void)?

    private let process = Process()
    private let inputPipe = Pipe()
    private let outputPipe = Pipe()
    private let errorPipe = Pipe()
    private let writeQueue = DispatchQueue(label: "com.vertical.native-messaging.write")
    private nonisolated(unsafe) var pendingWrites = 0
    private let lock = NSLock()
    private var outputBuffer = Data()
    private nonisolated(unsafe) var stopped = false
    private var stdoutEOF = false
    private var pendingExitStatus: Int32?
    private var exitDrainWorkItem: DispatchWorkItem?

    init(host: AuthorizedNativeMessagingHost, context: WKWebExtensionContext, verifiedExtensionID: String) {
        self.hostName = host.name
        self.contextUniqueID = context.uniqueIdentifier
        process.executableURL = host.executableURL
        // Standard Native Messaging stdio protocol: pass the verified CWS callerOrigin when
        // authorized by the host manifest; never spoof browser names or unverified IDs.
        if let callerOrigin = host.callerOrigin {
            process.arguments = [callerOrigin]
        } else {
            process.arguments = [context.baseURL.absoluteString, verifiedExtensionID]
        }
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe
    }

    func start() throws {
        guard !stopped else { throw NativeMessagingBridgeError.hostExited }
        _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.consumeStdout(chunk)
                }
            }
        }
        // Drain stderr without buffering or logging message payloads/tokens.
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.stopped else { return }
                    let err: Error? = proc.terminationStatus == 0 ? nil : NativeMessagingBridgeError.hostExited
                    self.pendingExitStatus = proc.terminationStatus
                    if self.stdoutEOF {
                        self.finish(error: err)
                    } else {
                        self.exitDrainWorkItem?.cancel()
                        let drainTimeout = DispatchWorkItem { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self, !self.stopped else { return }
                                self.finish(error: err)
                            }
                        }
                        self.exitDrainWorkItem = drainTimeout
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: drainTimeout)
                    }
                }
            }
        }

        do {
            try process.run()
        } catch {
            stop()
            throw NativeMessagingBridgeError.launchFailed
        }
    }

    func send(_ message: Any) throws {
        guard !stopped else { throw NativeMessagingBridgeError.hostExited }
        let frame: Data
        do {
            frame = try NativeMessagingFraming.encode(message)
        } catch let e as NativeMessagingFramingError {
            throw NativeMessagingBridgeError.framingError(e)
        }

        lock.lock()
        let overLimit = pendingWrites >= Self.maxPendingOutbound
        if !overLimit { pendingWrites += 1 }
        lock.unlock()
        guard !overLimit else {
            throw NativeMessagingBridgeError.backpressureExceeded
        }

        let writer = inputPipe.fileHandleForWriting
        writeQueue.async { [weak self] in
            defer {
                if let self {
                    self.lock.lock()
                    self.pendingWrites = max(0, self.pendingWrites - 1)
                    self.lock.unlock()
                }
            }
            guard let self, !self.stopped else { return }
            do {
                try writer.write(contentsOf: frame)
            } catch {
                Task { @MainActor [weak self] in
                    self?.finish(error: NativeMessagingBridgeError.hostExited)
                }
            }
        }
    }

    func stop() {
        finish(error: nil)
    }

    private func consumeStdout(_ chunk: Data) {
        guard !stopped else { return }
        if chunk.isEmpty {
            stdoutEOF = true
            let err: Error? = pendingExitStatus.flatMap { $0 == 0 ? nil : NativeMessagingBridgeError.hostExited }
            finish(error: err)
            return
        }
        outputBuffer.append(chunk)
        if outputBuffer.count > NativeMessagingFraming.maximumInboundBytes + NativeMessagingFraming.prefixSize {
            finish(error: NativeMessagingBridgeError.framingError(.messageTooLarge(length: outputBuffer.count)))
            return
        }
        do {
            while let msg = try NativeMessagingFraming.decodeNextFrame(from: &outputBuffer) {
                onMessage?(msg)
                if stopped { return }
            }
        } catch let e as NativeMessagingFramingError {
            finish(error: NativeMessagingBridgeError.framingError(e))
        } catch {
            finish(error: NativeMessagingBridgeError.framingError(.invalidJSON))
        }
    }

    private func finish(error: Error?) {
        guard !stopped else { return }
        stopped = true
        exitDrainWorkItem?.cancel()
        exitDrainWorkItem = nil
        outputPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        try? inputPipe.fileHandleForWriting.close()
        try? outputPipe.fileHandleForReading.close()
        try? errorPipe.fileHandleForReading.close()
        if process.isRunning {
            process.terminate()
        }
        outputBuffer.removeAll(keepingCapacity: false)
        let cb = onTermination
        onMessage = nil
        onTermination = nil
        cb?(error)
    }
}

/// Read-only resolver for legitimate system/browser native messaging host manifests (Bitwarden Desktop).
/// Never modifies or writes external browser manifests, never spoofs browser identities, and verifies
/// file ownership/permissions + Apple code signature Team ID before authorizing execution.
enum NativeMessagingHostManifestLocator {
    static let bitwardenHostName = "com.8bit.bitwarden"
    static let bitwardenTeamID = "LTZ2PFU5D6"
    static let bitwardenBundleIdentifier = "com.bitwarden.desktop"

    static let applePasswordManagerHostName = "com.apple.passwordmanager"
    static let appleICloudPasswordsExtensionID = "pejdijmoenmkgeppbflobdenhhabjlaj"
    static let applePasswordManagerEntitlement = "com.apple.developer.web-browser.public-key-credential"
    static let applePasswordManagerHelperIdentifier = "com.apple.PasswordManagerBrowserExtensionHelper"

    static func defaultSearchDirectories() -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let userLib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
            let userRelatives = [
                "Application Support/Vertical WebKit/NativeMessagingHosts",
                "Application Support/Vertical/NativeMessagingHosts",
                "Application Support/Google/Chrome/NativeMessagingHosts",
                "Application Support/Chromium/NativeMessagingHosts",
                "Application Support/Microsoft Edge/NativeMessagingHosts",
                "Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts",
                "Application Support/Vivaldi/NativeMessagingHosts",
                "Application Support/net.imput.helium/NativeMessagingHosts"
            ]
            dirs += userRelatives.map { userLib.appendingPathComponent($0, isDirectory: true) }
        }
        if let sysLib = fm.urls(for: .libraryDirectory, in: .localDomainMask).first {
            let sysRelatives = [
                "Google/Chrome/NativeMessagingHosts",
                "Application Support/Chromium/NativeMessagingHosts",
                "Microsoft/Edge/NativeMessagingHosts",
                "Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts",
                "Application Support/Vivaldi/NativeMessagingHosts"
            ]
            dirs += sysRelatives.map { sysLib.appendingPathComponent($0, isDirectory: true) }
        }
        return dirs
    }

    static func deriveCWSID(fromManifestKey base64Key: String) -> String? {
        guard let keyData = Data(base64Encoded: base64Key), !keyData.isEmpty else { return nil }
        let digest = Array(SHA256.hash(data: keyData).prefix(16))
        let alphabet = Array("abcdefghijklmnop")
        var out = String()
        out.reserveCapacity(32)
        for byte in digest {
            out.append(alphabet[Int((byte >> 4) & 0x0F)])
            out.append(alphabet[Int(byte & 0x0F)])
        }
        return out
    }

    static func isSafeFile(_ url: URL, requireRootOwned: Bool = false) -> Bool {
        let resolved = url.resolvingSymlinksInPath()
        var st = stat()
        guard lstat(resolved.path, &st) == 0 else { return false }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return false }
        if requireRootOwned {
            guard st.st_uid == 0 else { return false }
        } else {
            let euid = geteuid()
            guard st.st_uid == 0 || st.st_uid == euid else { return false }
        }
        // Disallow group-writable or world-writable manifests/executables.
        guard (st.st_mode & 0o022) == 0 else { return false }
        return true
    }

    static func systemApplePasswordManagerManifestDirectories() -> [URL] {
        [
            URL(fileURLWithPath: "/Library/Google/Chrome/NativeMessagingHosts", isDirectory: true),
            URL(fileURLWithPath: "/System/Cryptexes/App/Library/Google/Chrome/NativeMessagingHosts", isDirectory: true)
        ]
    }

    /// Returns true only when this Vertical binary holds Apple's managed browser passkey/password
    /// entitlement (`com.apple.developer.web-browser.public-key-credential == true`).
    static func hasApplePasswordsHostAuthorization() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode else {
            return false
        }
        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else {
            return false
        }
        return (entitlements[applePasswordManagerEntitlement] as? Bool) == true
    }

    /// Verifies Apple's PasswordManagerBrowserExtensionHelper executable signature against `anchor apple`
    /// and its exact code-signing identifier across all architectures.
    static func isTrustedApplePasswordManagerHelper(at executableURL: URL) -> Bool {
        let helper = "System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app/Contents/MacOS/PasswordManagerBrowserExtensionHelper"
        let systemPaths = ["/", "/System/Cryptexes/App/"].map {
            URL(fileURLWithPath: $0 + helper).resolvingSymlinksInPath().path
        }
        let executable = executableURL.resolvingSymlinksInPath()
        return systemPaths.contains(executable.path)
            && verifyApplePasswordManagerHelperSignature(at: executable)
    }

    static func verifyApplePasswordManagerHelperSignature(at executableURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(executableURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return false
        }
        var requirement: SecRequirement?
        let reqText = "anchor apple and identifier \"\(applePasswordManagerHelperIdentifier)\"" as CFString
        guard SecRequirementCreateWithString(reqText, [], &requirement) == errSecSuccess,
              let requirement else {
            return false
        }
        return SecStaticCodeCheckValidityWithErrors(
            code,
            SecCSFlags(rawValue: kSecCSCheckAllArchitectures),
            requirement,
            nil
        ) == errSecSuccess
    }

    static func verifyBitwardenCodeSignature(at executableURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(executableURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return false
        }
        let strictFlags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, strictFlags, nil) == errSecSuccess else {
            return false
        }
        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any] else {
            return false
        }
        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let bundleID = info[kSecCodeInfoIdentifier as String] as? String
        return teamID == bitwardenTeamID && bundleID == bitwardenBundleIdentifier
    }

    private static func locateVerifiedHostManifest(
        hostName: String,
        verifiedID: String,
        expectedOrigin: String,
        directories: [URL],
        requireRootOwned: Bool,
        verifySignature: (URL) -> Bool
    ) -> AuthorizedNativeMessagingHost? {
        for dir in directories {
            let manifestURL = dir.appendingPathComponent("\(hostName).json", isDirectory: false)
            guard FileManager.default.fileExists(atPath: manifestURL.path),
                  isSafeFile(manifestURL, requireRootOwned: requireRootOwned),
                  let data = try? Data(contentsOf: manifestURL),
                  data.count <= 65_536,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (obj["name"] as? String) == hostName,
                  (obj["type"] as? String) == "stdio",
                  let rawPath = obj["path"] as? String,
                  rawPath.hasPrefix("/"),
                  let allowed = obj["allowed_origins"] as? [String],
                  allowed.contains(expectedOrigin) else {
                continue
            }

            let execURL = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath()
            guard FileManager.default.isExecutableFile(atPath: execURL.path),
                  isSafeFile(execURL, requireRootOwned: requireRootOwned),
                  verifySignature(execURL) else {
                continue
            }
            return AuthorizedNativeMessagingHost(
                name: hostName,
                executableURL: execURL,
                allowedExtensionIDs: [verifiedID],
                requirePublisherCRX3: true,
                callerOrigin: expectedOrigin
            )
        }
        return nil
    }

    private static func validateCRXExtensionIdentity(
        verifiedID: String,
        isPublisherCRX3: Bool,
        hasSourceSHA256: Bool,
        manifestKeyBase64: String?
    ) throws {
        guard isPublisherCRX3, hasSourceSHA256, !verifiedID.isEmpty else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
        if let key = manifestKeyBase64 {
            guard let derived = deriveCWSID(fromManifestKey: key), derived == verifiedID else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
        }
    }

    static func resolveAuthorizedBitwardenHost(
        forVerifiedExtensionID verifiedID: String,
        isPublisherCRX3: Bool,
        hasSourceSHA256: Bool,
        manifestKeyBase64: String?,
        searchDirectories: [URL]? = nil,
        requireCodeSignature: Bool = true
    ) throws -> AuthorizedNativeMessagingHost {
        try validateCRXExtensionIdentity(
            verifiedID: verifiedID,
            isPublisherCRX3: isPublisherCRX3,
            hasSourceSHA256: hasSourceSHA256,
            manifestKeyBase64: manifestKeyBase64
        )
        let expectedOrigin = "chrome-extension://\(verifiedID)/"
        if let host = locateVerifiedHostManifest(
            hostName: bitwardenHostName,
            verifiedID: verifiedID,
            expectedOrigin: expectedOrigin,
            directories: searchDirectories ?? defaultSearchDirectories(),
            requireRootOwned: false,
            verifySignature: { !requireCodeSignature || verifyBitwardenCodeSignature(at: $0) }
        ) {
            return host
        }
        throw NativeMessagingBridgeError.hostNotAuthorized
    }

    /// Strict fail-closed resolver for Apple's official iCloud Passwords native messaging host.
    /// Requires (1) Vertical holding Apple's `com.apple.developer.web-browser.public-key-credential`
    /// entitlement, (2) verified CWS publisher CRX3 identity `pejdijmoenmkgeppbflobdenhhabjlaj`,
    /// (3) root-owned system host manifest, and (4) Apple-signed `PasswordManagerBrowserExtensionHelper`.
    static func resolveAuthorizedApplePasswordManagerHost(
        forVerifiedExtensionID verifiedID: String,
        isPublisherCRX3: Bool,
        hasSourceSHA256: Bool,
        manifestKeyBase64: String?,
        searchDirectories: [URL]? = nil
    ) throws -> AuthorizedNativeMessagingHost {
        guard hasApplePasswordsHostAuthorization() else {
            throw NativeMessagingBridgeError.hostNotAuthorized
        }
        try validateCRXExtensionIdentity(
            verifiedID: verifiedID,
            isPublisherCRX3: isPublisherCRX3,
            hasSourceSHA256: hasSourceSHA256,
            manifestKeyBase64: manifestKeyBase64
        )
        guard verifiedID == appleICloudPasswordsExtensionID else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
        let expectedOrigin = "chrome-extension://\(appleICloudPasswordsExtensionID)/"
        if let host = locateVerifiedHostManifest(
            hostName: applePasswordManagerHostName,
            verifiedID: verifiedID,
            expectedOrigin: expectedOrigin,
            directories: searchDirectories ?? systemApplePasswordManagerManifestDirectories(),
            requireRootOwned: true,
            verifySignature: { isTrustedApplePasswordManagerHelper(at: $0) }
        ) {
            return host
        }
        throw NativeMessagingBridgeError.hostNotAuthorized
    }
}

/// Cryptographically bound verification evidence linking an active context/Space and version
/// to an authentic CRX3 package signature, deterministic adaptation transforms, and current on-disk tree.
struct VerifiedExtensionPackageEvidence: Sendable {
    let contextUniqueID: String
    let extensionID: String
    let version: String
    let directoryPath: String
    let crxSHA256: String
    let expectedManifestSHA256: String
    let expectedTransforms: [String]
    let adaptationVersion: Int
    let treeDigest: String
    let verifiedAt: Date
    let verificationDurationMs: Double
}

/// Verifies that an installed CRX3 extension directory matches an authentic publisher-signed
/// `original.crx` package plus deterministic `ExtensionAdaptationLayer` transforms, with zero
/// symlinks, zero missing/extra files, and zero tampered scripts or resources.
enum ExtensionPackageIntegrityVerifier {
    static func sha256Hex(ofFile url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Data(of data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    private static func locateAuthenticCRX(for installedDirectory: URL) -> URL? {
        let candidates = [
            installedDirectory.appendingPathComponent("original.crx", isDirectory: false),
            installedDirectory.deletingLastPathComponent().appendingPathComponent("original.crx", isDirectory: false)
        ]
        for url in candidates {
            if NativeMessagingHostManifestLocator.isSafeFile(url) {
                return url
            }
        }
        return nil
    }

    private static func isSafeDirectory(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        let euid = geteuid()
        guard st.st_uid == 0 || st.st_uid == euid else { return false }
        guard (st.st_mode & 0o022) == 0 else { return false }
        return true
    }

    private static func collectFileHashes(in rootDir: URL,
                                          ignoreTopLevelFiles: Set<String> = []) throws -> [String: String] {
        let fm = FileManager.default
        let rootStd = rootDir.standardizedFileURL.path
        let prefix = rootStd.hasSuffix("/") ? rootStd : rootStd + "/"
        guard let enumerator = fm.enumerator(
            at: rootDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey],
            options: []
        ) else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }

        var hashes: [String: String] = [:]
        for case let itemURL as URL in enumerator {
            var st = stat()
            guard lstat(itemURL.path, &st) == 0 else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            let mode = st.st_mode & S_IFMT
            // Reject symlinks, sockets, FIFOs, devices anywhere in the extension tree.
            if mode == S_IFLNK || (mode != S_IFREG && mode != S_IFDIR) {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            let euid = geteuid()
            guard st.st_uid == 0 || st.st_uid == euid, (st.st_mode & 0o022) == 0 else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            if mode == S_IFDIR { continue }

            let itemPath = itemURL.standardizedFileURL.path
            guard itemPath.hasPrefix(prefix) else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            let relPath = String(itemPath.dropFirst(prefix.count))
            if ignoreTopLevelFiles.contains(relPath) { continue }
            hashes[relPath] = try sha256Hex(ofFile: itemURL)
        }
        return hashes
    }

    /// Runs full CRX3 cryptographic verification + deterministic adaptation + tree comparison off MainActor.
    static func verify(contextUniqueID: String,
                       extensionID: String,
                       expectedVersion: String,
                       installedDirectory: URL,
                       expectedCRXSHA256: String?) async throws -> VerifiedExtensionPackageEvidence {
        try await Task.detached(priority: .userInitiated) {
            let startTime = CFAbsoluteTimeGetCurrent()
            let cleanDir = installedDirectory.standardizedFileURL
            guard isSafeDirectory(cleanDir),
                  let crxURL = locateAuthenticCRX(for: cleanDir) else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }

            let crxData = try Data(contentsOf: crxURL, options: [.mappedIfSafe])
            let actualCRXSHA256 = sha256Hex(of: crxData)
            if let expected = expectedCRXSHA256, !expected.isEmpty, expected.lowercased() != actualCRXSHA256 {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }

            let tempExpectedDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("vertical-crx-integrity-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempExpectedDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempExpectedDir) }

            let staged: StagedExtensionInfo
            do {
                staged = try CRXPackageHelper.extractAndInspect(
                    crxData: crxData,
                    expectedId: extensionID,
                    stagingDir: tempExpectedDir
                )
            } catch {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }

            if !expectedVersion.isEmpty, staged.version != expectedVersion {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }

            let installedToken = ExtensionAdaptationLayer.extractChannelToken(in: cleanDir)
            let expectedTransforms: [String]
            if let adapted = try ExtensionAdaptationLayer.adaptIfNeeded(
                directory: tempExpectedDir,
                sourceCRXData: crxData,
                extensionId: extensionID,
                channelTokenOverride: installedToken
            ) {
                expectedTransforms = adapted.appliedTransforms
            } else {
                expectedTransforms = []
            }

            let expectedManifestSHA256 = try sha256Hex(
                ofFile: tempExpectedDir.appendingPathComponent("manifest.json", isDirectory: false)
            )
            let expectedHashes = try collectFileHashes(
                in: tempExpectedDir,
                ignoreTopLevelFiles: ["adaptation-manifest.json"]
            )
            let installedHashes = try collectFileHashes(
                in: cleanDir,
                ignoreTopLevelFiles: ["original.crx", "adaptation-manifest.json"]
            )

            guard expectedHashes == installedHashes else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }

            try validateAdaptationManifest(
                in: cleanDir,
                extensionID: extensionID,
                expectedTransforms: expectedTransforms,
                actualCRXSHA256: actualCRXSHA256,
                expectedManifestSHA256: expectedManifestSHA256
            )

            let treeDigest = computeTreeDigest(from: installedHashes)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
            return VerifiedExtensionPackageEvidence(
                contextUniqueID: contextUniqueID,
                extensionID: extensionID,
                version: staged.version,
                directoryPath: cleanDir.path,
                crxSHA256: actualCRXSHA256,
                expectedManifestSHA256: expectedManifestSHA256,
                expectedTransforms: expectedTransforms,
                adaptationVersion: ExtensionAdaptationLayer.adaptationVersion,
                treeDigest: treeDigest,
                verifiedAt: Date(),
                verificationDurationMs: elapsedMs
            )
        }.value
    }

    /// Recomputes the full on-disk file tree digest + original.crx + adaptation-manifest.json off MainActor
    /// and verifies it matches previously authenticated CRX3 reference evidence (prevents stale/tampered cache hits).
    static func verifyCurrentTreeMatchesEvidence(_ evidence: VerifiedExtensionPackageEvidence,
                                                 installedDirectory: URL) async throws -> Double {
        try await Task.detached(priority: .userInitiated) {
            let startTime = CFAbsoluteTimeGetCurrent()
            let cleanDir = installedDirectory.standardizedFileURL
            guard cleanDir.path == evidence.directoryPath,
                  isSafeDirectory(cleanDir),
                  let crxURL = locateAuthenticCRX(for: cleanDir) else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            let actualCRXSHA256 = try sha256Hex(ofFile: crxURL)
            guard actualCRXSHA256 == evidence.crxSHA256 else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            let installedHashes = try collectFileHashes(
                in: cleanDir,
                ignoreTopLevelFiles: ["original.crx", "adaptation-manifest.json"]
            )
            let actualTreeDigest = computeTreeDigest(from: installedHashes)
            guard actualTreeDigest == evidence.treeDigest else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            try validateAdaptationManifest(
                in: cleanDir,
                extensionID: evidence.extensionID,
                expectedTransforms: evidence.expectedTransforms,
                actualCRXSHA256: actualCRXSHA256,
                expectedManifestSHA256: evidence.expectedManifestSHA256
            )
            return (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        }.value
    }

    private static func validateAdaptationManifest(in cleanDir: URL,
                                                   extensionID: String,
                                                   expectedTransforms: [String],
                                                   actualCRXSHA256: String,
                                                   expectedManifestSHA256: String) throws {
        let installedAdaptURL = cleanDir.appendingPathComponent("adaptation-manifest.json", isDirectory: false)
        if !expectedTransforms.isEmpty {
            guard NativeMessagingHostManifestLocator.isSafeFile(installedAdaptURL),
                  let adaptData = try? Data(contentsOf: installedAdaptURL),
                  let adaptJSON = (try? JSONSerialization.jsonObject(with: adaptData)) as? [String: Any],
                  (adaptJSON["extensionId"] as? String) == extensionID,
                  (adaptJSON["adaptationVersion"] as? Int) == ExtensionAdaptationLayer.adaptationVersion,
                  (adaptJSON["appliedTransforms"] as? [String]) == expectedTransforms,
                  let adaptSourceSHA = (adaptJSON["sourceSHA256"] as? String)?.lowercased(),
                  (adaptSourceSHA == actualCRXSHA256 || adaptSourceSHA == expectedManifestSHA256) else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
        } else if FileManager.default.fileExists(atPath: installedAdaptURL.path) {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
    }

    private static func computeTreeDigest(from fileHashes: [String: String]) -> String {
        var treeDigestInput = Data()
        for key in fileHashes.keys.sorted() {
            if let h = fileHashes[key] {
                treeDigestInput.append(Data("\(key)=\(h)\n".utf8))
            }
        }
        return sha256Hex(of: treeDigestInput)
    }
}

/// Manages strictly allowlisted, on-demand native messaging sessions per extension context.
@available(macOS 15.4, *)
@MainActor
final class NativeMessagingBridge {
    static let shared = NativeMessagingBridge()
    nonisolated static let defaultSingleMessageTimeout: TimeInterval = 5.0
    static let maxSessionsPerContext = 8
    static let maxTotalSessions = 32

    private var sessions: [ObjectIdentifier: NativeMessagingSession] = [:]
    private var activeSingleMessageSessions: [ObjectIdentifier: NativeMessagingSession] = [:]
    private var verifiedEvidenceByContext: [String: (objectID: ObjectIdentifier?, generation: UInt64, evidence: VerifiedExtensionPackageEvidence)] = [:]
    private var contextGenerationByUID: [String: UInt64] = [:]
    private var inFlightVerifications: [String: (generation: UInt64, version: String, path: String, crxSHA256: String?, task: Task<VerifiedExtensionPackageEvidence, Error>)] = [:]
    #if VERTICAL_ISOLATED_BUILD
    private var qaAuthorizedHosts: [String: AuthorizedNativeMessagingHost] = [:]

    func registerQAHost(_ host: AuthorizedNativeMessagingHost) {
        qaAuthorizedHosts[host.name] = host
    }

    func unregisterQAHost(named name: String) {
        qaAuthorizedHosts.removeValue(forKey: name)
    }
    #endif

    private init() {}

    func currentGeneration(forContextUniqueID uid: String) -> UInt64 {
        contextGenerationByUID[uid] ?? 0
    }

    func invalidateIntegrity(forContextUniqueID uid: String) {
        contextGenerationByUID[uid, default: 0] &+= 1
        verifiedEvidenceByContext.removeValue(forKey: uid)
        if let pending = inFlightVerifications.removeValue(forKey: uid) {
            pending.task.cancel()
        }
    }

    func invalidateIntegrity(forExtensionID extensionID: String) {
        let matchingUIDs = verifiedEvidenceByContext
            .filter { $0.value.evidence.extensionID == extensionID }
            .map(\.key)
        for uid in matchingUIDs {
            invalidateIntegrity(forContextUniqueID: uid)
        }
    }

    func verifyExtensionIntegrityIfNeeded(contextUniqueID: String,
                                          contextObjectID: ObjectIdentifier? = nil,
                                          extensionID: String,
                                          expectedVersion: String,
                                          installedDirectory: URL?,
                                          expectedCRXSHA256: String?) async throws -> VerifiedExtensionPackageEvidence {
        guard let installedDirectory else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
        let cleanPath = installedDirectory.standardizedFileURL.path
        let normalizedSHA = (expectedCRXSHA256?.isEmpty == false) ? expectedCRXSHA256?.lowercased() : nil
        let capturedGen = currentGeneration(forContextUniqueID: contextUniqueID)

        if let entry = verifiedEvidenceByContext[contextUniqueID],
           entry.generation == capturedGen,
           (contextObjectID == nil || entry.objectID == nil || entry.objectID == contextObjectID),
           entry.evidence.extensionID == extensionID,
           entry.evidence.version == expectedVersion,
           entry.evidence.directoryPath == cleanPath,
           entry.evidence.adaptationVersion == ExtensionAdaptationLayer.adaptationVersion,
           (normalizedSHA == nil || entry.evidence.crxSHA256 == normalizedSHA) {
            do {
                _ = try await ExtensionPackageIntegrityVerifier.verifyCurrentTreeMatchesEvidence(
                    entry.evidence,
                    installedDirectory: installedDirectory
                )
                guard currentGeneration(forContextUniqueID: contextUniqueID) == capturedGen else {
                    throw NativeMessagingBridgeError.extensionIdentityInvalid
                }
                return entry.evidence
            } catch {
                if currentGeneration(forContextUniqueID: contextUniqueID) == capturedGen {
                    invalidateIntegrity(forContextUniqueID: contextUniqueID)
                    closeSessions(forContextUniqueID: contextUniqueID)
                }
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
        }

        let task: Task<VerifiedExtensionPackageEvidence, Error>
        if let existing = inFlightVerifications[contextUniqueID],
           existing.generation == capturedGen,
           existing.version == expectedVersion,
           existing.path == cleanPath,
           existing.crxSHA256 == normalizedSHA {
            task = existing.task
        } else {
            if let stale = inFlightVerifications.removeValue(forKey: contextUniqueID) {
                stale.task.cancel()
            }
            let newTask = Task<VerifiedExtensionPackageEvidence, Error> {
                try await ExtensionPackageIntegrityVerifier.verify(
                    contextUniqueID: contextUniqueID,
                    extensionID: extensionID,
                    expectedVersion: expectedVersion,
                    installedDirectory: installedDirectory,
                    expectedCRXSHA256: normalizedSHA
                )
            }
            inFlightVerifications[contextUniqueID] = (capturedGen, expectedVersion, cleanPath, normalizedSHA, newTask)
            task = newTask
        }

        do {
            let evidence = try await task.value
            if inFlightVerifications[contextUniqueID]?.generation == capturedGen {
                inFlightVerifications.removeValue(forKey: contextUniqueID)
            }
            guard currentGeneration(forContextUniqueID: contextUniqueID) == capturedGen else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            verifiedEvidenceByContext[contextUniqueID] = (contextObjectID, capturedGen, evidence)
            return evidence
        } catch {
            if inFlightVerifications[contextUniqueID]?.generation == capturedGen {
                inFlightVerifications.removeValue(forKey: contextUniqueID)
            }
            throw error
        }
    }

    static func isValidHostName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128 else { return false }
        return name.range(of: #"^[a-z0-9_]+(\.[a-z0-9_]+)*$"#, options: .regularExpression) != nil
    }

    private func validateActiveContext(_ context: WKWebExtensionContext,
                                       contextValidator: (@MainActor () -> Bool)?) throws {
        guard context.isLoaded,
              context.hasPermission(.nativeMessaging),
              (contextValidator?() ?? true) else {
            invalidateIntegrity(forContextUniqueID: context.uniqueIdentifier)
            closeSessions(forContextUniqueID: context.uniqueIdentifier)
            throw NativeMessagingBridgeError.permissionMissing
        }
    }

    private func enforceSessionLimits(forContextUniqueID uid: String) throws {
        let contextCount = sessions.values.filter { $0.contextUniqueID == uid }.count
            + activeSingleMessageSessions.values.filter { $0.contextUniqueID == uid }.count
        let totalCount = sessions.count + activeSingleMessageSessions.count
        guard contextCount < Self.maxSessionsPerContext, totalCount < Self.maxTotalSessions else {
            throw NativeMessagingBridgeError.backpressureExceeded
        }
    }

    private func verifyIntegrityAndRevalidate(
        for context: WKWebExtensionContext,
        verifiedExtensionID: String,
        isPublisherCRX3: Bool,
        hasSourceSHA256: Bool,
        installedDirectory: URL?,
        expectedVersion: String,
        expectedCRXSHA256: String?,
        capturedGeneration: UInt64,
        contextValidator: (@MainActor () -> Bool)?
    ) async throws {
        guard isPublisherCRX3, hasSourceSHA256 else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
        let uid = context.uniqueIdentifier
        let versionToVerify = expectedVersion.isEmpty ? (context.webExtension.version ?? "") : expectedVersion
        _ = try await verifyExtensionIntegrityIfNeeded(
            contextUniqueID: uid,
            contextObjectID: ObjectIdentifier(context),
            extensionID: verifiedExtensionID,
            expectedVersion: versionToVerify,
            installedDirectory: installedDirectory,
            expectedCRXSHA256: expectedCRXSHA256
        )
        // Revalidate context state, generation, and permission immediately after async suspension.
        guard currentGeneration(forContextUniqueID: uid) == capturedGeneration else {
            throw NativeMessagingBridgeError.extensionIdentityInvalid
        }
        try validateActiveContext(context, contextValidator: contextValidator)
        try Task.checkCancellation()
    }

    func authorizedHost(named name: String,
                        for context: WKWebExtensionContext,
                        verifiedExtensionID: String,
                        isPublisherCRX3: Bool,
                        hasSourceSHA256: Bool = true,
                        installedDirectory: URL? = nil,
                        expectedVersion: String = "",
                        expectedCRXSHA256: String? = nil,
                        contextValidator: (@MainActor () -> Bool)? = nil) async throws -> AuthorizedNativeMessagingHost {
        guard Self.isValidHostName(name) else {
            throw NativeMessagingBridgeError.invalidHostName
        }
        let uid = context.uniqueIdentifier
        let capturedGen = currentGeneration(forContextUniqueID: uid)
        try validateActiveContext(context, contextValidator: contextValidator)

        #if VERTICAL_ISOLATED_BUILD
        if let host = qaAuthorizedHosts[name] {
            guard host.allowedExtensionIDs.contains(verifiedExtensionID) else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            if host.requirePublisherCRX3 && !isPublisherCRX3 {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            guard FileManager.default.isExecutableFile(atPath: host.executableURL.path) else {
                throw NativeMessagingBridgeError.hostNotAuthorized
            }
            return host
        }
        #endif
        if name == NativeMessagingHostManifestLocator.bitwardenHostName {
            try await verifyIntegrityAndRevalidate(
                for: context,
                verifiedExtensionID: verifiedExtensionID,
                isPublisherCRX3: isPublisherCRX3,
                hasSourceSHA256: hasSourceSHA256,
                installedDirectory: installedDirectory,
                expectedVersion: expectedVersion,
                expectedCRXSHA256: expectedCRXSHA256,
                capturedGeneration: capturedGen,
                contextValidator: contextValidator
            )
            let manifestKey = context.webExtension.manifest["key"] as? String
            return try NativeMessagingHostManifestLocator.resolveAuthorizedBitwardenHost(
                forVerifiedExtensionID: verifiedExtensionID,
                isPublisherCRX3: isPublisherCRX3,
                hasSourceSHA256: hasSourceSHA256,
                manifestKeyBase64: manifestKey
            )
        }
        if name == NativeMessagingHostManifestLocator.applePasswordManagerHostName {
            guard NativeMessagingHostManifestLocator.hasApplePasswordsHostAuthorization() else {
                throw NativeMessagingBridgeError.hostNotAuthorized
            }
            guard verifiedExtensionID == NativeMessagingHostManifestLocator.appleICloudPasswordsExtensionID else {
                throw NativeMessagingBridgeError.extensionIdentityInvalid
            }
            try await verifyIntegrityAndRevalidate(
                for: context,
                verifiedExtensionID: verifiedExtensionID,
                isPublisherCRX3: isPublisherCRX3,
                hasSourceSHA256: hasSourceSHA256,
                installedDirectory: installedDirectory,
                expectedVersion: expectedVersion,
                expectedCRXSHA256: expectedCRXSHA256,
                capturedGeneration: capturedGen,
                contextValidator: contextValidator
            )
            let manifestKey = context.webExtension.manifest["key"] as? String
            return try NativeMessagingHostManifestLocator.resolveAuthorizedApplePasswordManagerHost(
                forVerifiedExtensionID: verifiedExtensionID,
                isPublisherCRX3: isPublisherCRX3,
                hasSourceSHA256: hasSourceSHA256,
                manifestKeyBase64: manifestKey
            )
        }
        // Production fail-closed for all other unauthorized hosts.
        throw NativeMessagingBridgeError.hostNotAuthorized
    }

    func hasAuthorizedHost(named name: String) -> Bool {
        if name == NativeMessagingHostManifestLocator.bitwardenHostName {
            return true
        }
        if name == NativeMessagingHostManifestLocator.applePasswordManagerHostName {
            return NativeMessagingHostManifestLocator.hasApplePasswordsHostAuthorization()
        }
        #if VERTICAL_ISOLATED_BUILD
        return qaAuthorizedHosts[name] != nil
        #else
        return false
        #endif
    }

    func connect(port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext,
                 verifiedExtensionID: String,
                 isPublisherCRX3: Bool,
                 hasSourceSHA256: Bool = true,
                 installedDirectory: URL? = nil,
                 expectedVersion: String = "",
                 expectedCRXSHA256: String? = nil,
                 contextValidator: (@MainActor () -> Bool)? = nil) async throws {
        guard let name = applicationIdentifier else {
            throw NativeMessagingBridgeError.invalidHostName
        }
        let host = try await authorizedHost(
            named: name,
            for: context,
            verifiedExtensionID: verifiedExtensionID,
            isPublisherCRX3: isPublisherCRX3,
            hasSourceSHA256: hasSourceSHA256,
            installedDirectory: installedDirectory,
            expectedVersion: expectedVersion,
            expectedCRXSHA256: expectedCRXSHA256,
            contextValidator: contextValidator
        )
        try validateActiveContext(context, contextValidator: contextValidator)
        try enforceSessionLimits(forContextUniqueID: context.uniqueIdentifier)

        let session = NativeMessagingSession(host: host, context: context, verifiedExtensionID: verifiedExtensionID)
        let key = ObjectIdentifier(port)
        sessions[key] = session
        var interactionToken = ExtensionPopupHost.shared.beginNativeMessagingInteraction(for: context)
        func releasePopupToken() {
            if let token = interactionToken {
                interactionToken = nil
                ExtensionPopupHost.shared.endNativeMessagingInteraction(tokenID: token)
            }
        }

        session.onMessage = { [weak port] message in
            port?.sendMessage(message) { _ in }
        }
        session.onTermination = { [weak self, weak port] error in
            releasePopupToken()
            self?.sessions.removeValue(forKey: key)
            if let error {
                port?.disconnect(throwing: error)
            } else {
                port?.disconnect()
            }
        }
        port.messageHandler = { [weak self, weak session, weak port] message, error in
            guard error == nil, let message, let session else { return }
            do {
                try session.send(message)
            } catch let sendError {
                releasePopupToken()
                self?.sessions.removeValue(forKey: key)
                session.stop()
                port?.disconnect(throwing: sendError)
            }
        }
        port.disconnectHandler = { [weak self] _ in
            releasePopupToken()
            self?.sessions.removeValue(forKey: key)?.stop()
        }

        do {
            try session.start()
        } catch {
            releasePopupToken()
            sessions.removeValue(forKey: key)
            throw error
        }
    }

    func sendSingleMessage(_ message: Any,
                           applicationIdentifier: String?,
                           for context: WKWebExtensionContext,
                           verifiedExtensionID: String,
                           isPublisherCRX3: Bool,
                           hasSourceSHA256: Bool = true,
                           installedDirectory: URL? = nil,
                           expectedVersion: String = "",
                           expectedCRXSHA256: String? = nil,
                           contextValidator: (@MainActor () -> Bool)? = nil,
                           timeoutSeconds: TimeInterval = defaultSingleMessageTimeout) async throws -> Any? {
        guard let name = applicationIdentifier else {
            throw NativeMessagingBridgeError.invalidHostName
        }
        let host = try await authorizedHost(
            named: name,
            for: context,
            verifiedExtensionID: verifiedExtensionID,
            isPublisherCRX3: isPublisherCRX3,
            hasSourceSHA256: hasSourceSHA256,
            installedDirectory: installedDirectory,
            expectedVersion: expectedVersion,
            expectedCRXSHA256: expectedCRXSHA256,
            contextValidator: contextValidator
        )
        try validateActiveContext(context, contextValidator: contextValidator)
        try enforceSessionLimits(forContextUniqueID: context.uniqueIdentifier)

        let session = NativeMessagingSession(host: host, context: context, verifiedExtensionID: verifiedExtensionID)
        let sessionKey = ObjectIdentifier(session)
        activeSingleMessageSessions[sessionKey] = session
        var interactionToken = ExtensionPopupHost.shared.beginNativeMessagingInteraction(for: context)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                var resumed = false
                var timeoutTask: Task<Void, Never>?

                @MainActor
                func finish(_ result: Result<Any?, Error>) {
                    guard !resumed else { return }
                    resumed = true
                    timeoutTask?.cancel()
                    activeSingleMessageSessions.removeValue(forKey: sessionKey)
                    if let token = interactionToken {
                        interactionToken = nil
                        ExtensionPopupHost.shared.endNativeMessagingInteraction(tokenID: token)
                    }
                    session.stop()
                    continuation.resume(with: result)
                }

                session.onMessage = { reply in
                    finish(.success(reply))
                }
                session.onTermination = { err in
                    finish(.failure(err ?? NativeMessagingBridgeError.hostExited))
                }
                timeoutTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(max(0.05, timeoutSeconds) * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    finish(.failure(NativeMessagingBridgeError.timeout))
                }

                do {
                    try session.start()
                    try session.send(message)
                } catch {
                    finish(.failure(error))
                }
            }
        } onCancel: {
            Task { @MainActor in
                session.stop()
            }
        }
    }

    func closeSessions(forContextUniqueID uid: String) {
        if let pending = inFlightVerifications.removeValue(forKey: uid) {
            pending.task.cancel()
        }
        let matchingPorts = sessions.filter { $0.value.contextUniqueID == uid }
        for (key, session) in matchingPorts {
            sessions.removeValue(forKey: key)
            session.stop()
        }
        let matchingSingle = activeSingleMessageSessions.filter { $0.value.contextUniqueID == uid }
        for (key, session) in matchingSingle {
            activeSingleMessageSessions.removeValue(forKey: key)
            session.stop()
        }
    }
}
