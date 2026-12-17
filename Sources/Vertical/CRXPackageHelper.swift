import Foundation
import CryptoKit
import Security

enum CRXError: LocalizedError {
    case invalidMagic
    case unsupportedVersion(Int)
    case invalidHeader
    case idMismatch(expected: String, found: [String])
    case signatureVerificationFailed
    case missingManifest
    case invalidManifest(String)
    case zipSlipDetected(String)
    case forbiddenExecutable(String)
    case symlinkForbidden(String)
    case packageTooLarge(Int)
    case tooManyEntries(Int)
    case unzipFailed(String)
    case invalidUrl(String)
    case distributionUnavailable
    case registryUnavailable
    case transactionInProgress
    case rollbackFailed(String)
    case invalidReplacement

    var errorDescription: String? {
        switch self {
        case .invalidMagic:
            return tr("Formato de archivo inválido: no es un paquete CRX válido (magic Cr24 no encontrado).")
        case .unsupportedVersion(let v):
            return tr("Versión de CRX %@ no soportada (se requiere CRX3 firmado).", String(describing: v))
        case .invalidHeader:
            return tr("Encabezado de CRX dañado, truncado o con longitud inválida.")
        case .idMismatch(let expected, let found):
            return tr("Fallo de autenticidad: el ID esperado '%@' no coincide con las claves de firma del paquete (%@).",
                      expected, found.joined(separator: ", "))
        case .signatureVerificationFailed:
            return tr("Fallo de autenticidad criptográfica: la firma digital del publicador no se pudo verificar o el contenido fue alterado.")
        case .missingManifest:
            return tr("El paquete no contiene un archivo manifest.json en su raíz.")
        case .invalidManifest(let reason):
            return tr("El archivo manifest.json no es válido: %@", String(describing: reason))
        case .zipSlipDetected(let entry):
            return tr("Vulnerabilidad de seguridad detectada (Zip Slip): la entrada '%@' intenta salir del directorio de destino.", String(describing: entry))
        case .forbiddenExecutable(let file):
            return tr("Archivo potencialmente peligroso bloqueado: '%@' (binarios nativos y scripts ejecutables no están permitidos en extensiones).", String(describing: file))
        case .symlinkForbidden(let link):
            return tr("Vulnerabilidad de seguridad detectada: el paquete contiene un enlace simbólico '%@'.", String(describing: link))
        case .packageTooLarge(let bytes):
            return tr("El paquete excede el tamaño máximo permitido (%@ MB).", String(bytes / (1024 * 1024)))
        case .tooManyEntries(let count):
            return tr("El paquete contiene demasiados archivos (%@).", String(describing: count))
        case .unzipFailed(let msg):
            return tr("Error al descomprimir el archivo: %@", String(describing: msg))
        case .invalidUrl(let url):
            return tr("URL o identificador de Chrome Web Store inválido: '%@'.", String(describing: url))
        case .distributionUnavailable:
            return tr("Vertical no dispone de una vía compatible de descarga desde Chrome Web Store. Importa un CRX3 autorizado por el publicador o una carpeta de desarrollo de confianza.")
        case .registryUnavailable:
            return tr("No se puede leer o guardar el registro de extensiones.")
        case .transactionInProgress:
            return tr("Ya hay una operación en curso para esta extensión.")
        case .rollbackFailed(let reason):
            return tr("La operación falló y no se pudo restaurar la extensión en esta sesión: %@. El registro conserva la versión anterior. Reinicia Vertical.", String(describing: reason))
        case .invalidReplacement:
            return tr("La actualización debe conservar la procedencia y tener una versión posterior.")
        }
    }
}

public struct StagedExtensionInfo {
    public let id: String
    public let name: String
    public let version: String
    public let description: String
    public let manifestVersion: Int
    public let permissions: [String]
    public let optionalPermissions: [String]
    public let unsupportedPermissions: [String]
    public let hostPermissions: [String]
    public let icons: [String: String]
    public let stagingPath: String
    public let isUpdate: Bool
    public let currentVersion: String?
    public let adaptationSummary: String?
    public let sourceSHA256: String?

    public init(id: String, name: String, version: String, description: String, manifestVersion: Int,
                permissions: [String], optionalPermissions: [String], unsupportedPermissions: [String],
                hostPermissions: [String], icons: [String: String], stagingPath: String, isUpdate: Bool,
                currentVersion: String?, adaptationSummary: String? = nil, sourceSHA256: String? = nil) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.manifestVersion = manifestVersion
        self.permissions = permissions
        self.optionalPermissions = optionalPermissions
        self.unsupportedPermissions = unsupportedPermissions
        self.hostPermissions = hostPermissions
        self.icons = icons
        self.stagingPath = stagingPath
        self.isUpdate = isUpdate
        self.currentVersion = currentVersion
        self.adaptationSummary = adaptationSummary
        self.sourceSHA256 = sourceSHA256
    }

    public var dictionary: [String: Any] {
        return [
            "id": id,
            "name": name,
            "version": version,
            "description": description,
            "manifestVersion": manifestVersion,
            "permissions": permissions,
            "optionalPermissions": optionalPermissions,
            "unsupportedPermissions": unsupportedPermissions,
            "hostPermissions": hostPermissions,
            "icons": icons,
            "stagingPath": stagingPath,
            "isUpdate": isUpdate,
            "currentVersion": currentVersion ?? NSNull(),
            "adaptationSummary": adaptationSummary ?? NSNull(),
            "sourceSHA256": sourceSHA256 ?? NSNull()
        ]
    }
}

final class CRXPackageHelper {
    // Límites estrictos de seguridad (anti Zip Bomb, anti DoS)
    static let maxPackageBytes = 80 * 1024 * 1024 // 80 MB
    static let maxUncompressedBytes = 250 * 1024 * 1024 // 250 MB
    static let maxEntryCount = 25_000

    // Extensiones prohibidas de binarios o scripts nativos
    static let forbiddenExtensions: Set<String> = [
        "dylib", "so", "dll", "exe", "bin", "app", "sh", "command",
        "bat", "cmd", "action", "workflow", "csh", "zsh", "bash", "py", "rb"
    ]

    // Permisos estándar que WebKit WebExtensions (macOS 15.4+) implementa
    static let webKitSupportedPermissions: Set<String> = [
        "activeTab", "alarms", "contextMenus", "cookies", "declarativeNetRequest",
        "declarativeNetRequestFeedback", "declarativeNetRequestWithHostAccess",
        "menus", "nativeMessaging", "scripting", "storage", "tabs", "unlimitedStorage",
        "webNavigation", "webRequest"
    ]

    // MARK: - Extracción de ID desde URL o String
    static func extractExtensionId(from input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidExtensionId(input) { return input.lowercased() }
        guard let url = URLComponents(string: input), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        let prefix: [String]
        switch url.host?.lowercased() {
        case "chromewebstore.google.com": prefix = ["detail"]
        case "chrome.google.com": prefix = ["webstore", "detail"]
        default: return nil
        }
        let path = url.path.split(separator: "/").map(String.init)
        guard path.starts(with: prefix), (1...2).contains(path.count - prefix.count),
              let id = path.last, isValidExtensionId(id) else { return nil }
        return id.lowercased()
    }

    static func isValidExtensionId(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (65...80).contains($0) || (97...112).contains($0) }
    }

    static func downloadFromChromeWebStore(input: String) async throws -> (data: Data, extensionId: String) {
        guard let extId = extractExtensionId(from: input) else {
            throw CRXError.invalidUrl(input)
        }
        let endpoint = "https://clients2.google.com/service/update2/crx?response=redirect&os=mac&arch=arm64&os_arch=arm64&nacl_arch=arm64&prod=chromecrx&prodchannel=&prodversion=9999.0.9999.0&acceptformat=crx2,crx3&x=id%3D\(extId)%26installsource%3Dondemand%26uc"
        guard let url = URL(string: endpoint) else { throw CRXError.invalidUrl(input) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, finalURL.scheme?.lowercased() == "https",
              let host = finalURL.host?.lowercased(),
              host == "clients2.googleusercontent.com" || host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".google.com") else {
            throw CRXError.distributionUnavailable
        }
        guard data.count <= maxPackageBytes else { throw CRXError.packageTooLarge(data.count) }
        return (data, extId)
    }

    /// Chrome manifest versions contain 1–4 decimal components in 0...65535.
    static func versionParts(_ version: String) -> [Int]? {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(fields.count) else { return nil }
        let parts = fields.compactMap { field -> Int? in
            guard (1...5).contains(field.count), field.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(field), value <= 65535, String(value) == field else { return nil }
            return value
        }
        guard parts.count == fields.count, parts.contains(where: { $0 > 0 }) else { return nil }
        return parts + Array(repeating: 0, count: 4 - parts.count)
    }

    // MARK: - Cálculo de ID desde clave pública
    static func computeExtensionId(fromPublicKey pubKey: Data) -> String {
        let digest = SHA256.hash(data: pubKey)
        let alphabet = Array("abcdefghijklmnop")
        var result = ""
        result.reserveCapacity(32)
        var count = 0
        for byte in digest {
            if count >= 16 { break }
            let high = Int(byte >> 4)
            let low = Int(byte & 0x0F)
            result.append(alphabet[high])
            result.append(alphabet[low])
            count += 1
        }
        return result
    }

    // MARK: - Parseo y validación de paquete CRX
    static func parseAndValidate(crxData: Data, expectedId: String?) throws -> (zipData: Data, derivedIds: [String]) {
        guard crxData.count >= 16 else {
            throw CRXError.invalidHeader
        }
        guard crxData.count <= maxPackageBytes else {
            throw CRXError.packageTooLarge(crxData.count)
        }

        // Magic: "Cr24" (0x43, 0x72, 0x32, 0x34)
        let magic = crxData.subdata(in: 0..<4)
        guard magic == Data([0x43, 0x72, 0x32, 0x34]) else {
            throw CRXError.invalidMagic
        }

        func uint32(at offset: Int) -> UInt32 {
            crxData.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        let version = uint32(at: 4)
        guard version == 3 else { throw CRXError.unsupportedVersion(Int(version)) }
        let headerLength = Int(uint32(at: 8))
        guard headerLength > 0, headerLength <= 1024 * 1024, 12 + headerLength <= crxData.count - 4 else {
            throw CRXError.invalidHeader
        }
        let header = crxData.subdata(in: 12..<(12 + headerLength))
        let zip = crxData.subdata(in: (12 + headerLength)..<crxData.count)
        guard zip.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw CRXError.invalidHeader }

        let fields = try protobufFields(header)
        let signedHeaders = fields.filter { $0.number == 10000 }
        guard signedHeaders.count == 1, let signedHeader = signedHeaders.first?.bytes else {
            throw CRXError.signatureVerificationFailed
        }
        let idFields = try protobufFields(signedHeader).filter { $0.number == 1 }
        guard idFields.count == 1, let rawID = idFields.first?.bytes, rawID.count == 16 else {
            throw CRXError.invalidHeader
        }
        let alphabet = Array("abcdefghijklmnop")
        let id = String(rawID.flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 0x0f)]] })
        if let expected = expectedId?.lowercased(), expected != id {
            throw CRXError.idMismatch(expected: expected, found: [id])
        }

        var digest = SHA256()
        digest.update(data: Data("CRX3 SignedData".utf8) + Data([0]))
        digest.update(data: withUnsafeBytes(of: UInt32(signedHeader.count).littleEndian) { Data($0) })
        digest.update(data: signedHeader)
        digest.update(data: zip)
        let hash = Data(digest.finalize())

        var publisherVerified = false
        for field in fields where field.number == 2 || field.number == 3 {
            guard let encoded = field.bytes else { throw CRXError.invalidHeader }
            let proof = try protobufFields(encoded)
            let keys = proof.filter { $0.number == 1 }
            let signatures = proof.filter { $0.number == 2 }
            guard keys.count == 1, signatures.count == 1,
                  let key = keys.first?.bytes, let signature = signatures.first?.bytes else {
                throw CRXError.invalidHeader
            }
            guard verifyPublisherKey(key, signature: signature, hash: hash, rsa: field.number == 2) else {
                throw CRXError.signatureVerificationFailed
            }
            if computeExtensionId(fromPublicKey: key) == id {
                publisherVerified = true
            }
        }
        guard publisherVerified else { throw CRXError.signatureVerificationFailed }
        return (zip, [id])
    }

    private static func verifyPublisherKey(_ spki: Data, signature: Data, hash: Data, rsa: Bool) -> Bool {
        // Security.framework expects PKCS#1 for RSA and X9.63 for EC, not the SPKI envelope.
        let rsaOID = Data([0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01])
        let p256OID = Data([0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
                            0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])
        var offset = 0
        guard let sequence = derField(spki, tag: 0x30, offset: &offset), offset == spki.count else { return false }
        offset = 0
        guard let alg = derField(sequence, tag: 0x30, offset: &offset),
              rsa ? (alg == rsaOID || alg == rsaOID + Data([0x05, 0x00])) : alg == p256OID,
              let bits = derField(sequence, tag: 0x03, offset: &offset),
              offset == sequence.count, bits.first == 0 else { return false }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: rsa ? kSecAttrKeyTypeRSA : kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]
        // Chromium CRX3 supports legacy Chrome Web Store RSA-1024 publisher keys (128-byte block,
        // e.g. Wappalyzer) alongside RSA-2048+ and ECDSA P-256 (32-byte coordinate). Reject anything weaker.
        guard let key = SecKeyCreateWithData(Data(bits.dropFirst()) as CFData, attributes as CFDictionary, nil),
              SecKeyGetBlockSize(key) >= (rsa ? 128 : 32) else { return false }
        let algorithm: SecKeyAlgorithm = rsa ? .rsaSignatureDigestPKCS1v15SHA256 : .ecdsaSignatureDigestX962SHA256
        return SecKeyVerifySignature(key, algorithm, hash as CFData, signature as CFData, nil)
    }

    private static func derField(_ data: Data, tag: UInt8, offset: inout Int) -> Data? {
        guard data.count - offset >= 2, data[offset] == tag else { return nil }
        var length = Int(data[offset + 1])
        offset += 2
        if length >= 128 {
            let count = length & 127
            guard (1...3).contains(count), data.count - offset >= count else { return nil }
            length = 0
            for _ in 0..<count { length = (length << 8) | Int(data[offset]); offset += 1 }
        }
        guard length <= data.count - offset else { return nil }
        defer { offset += length }
        return data.subdata(in: offset..<(offset + length))
    }

    private static func protobufFields(_ data: Data) throws -> [(number: UInt64, bytes: Data?)] {
        var result: [(UInt64, Data?)] = []
        var offset = 0
        while offset < data.count {
            guard result.count < 1024, let (tag, next) = readVarint(data: data, from: offset),
                  tag >> 3 != 0 else { throw CRXError.invalidHeader }
            offset = next
            let number = tag >> 3
            switch tag & 7 {
            case 0:
                guard let (_, end) = readVarint(data: data, from: offset) else { throw CRXError.invalidHeader }
                offset = end
                result.append((number, nil))
            case 2:
                guard let (length, start) = readVarint(data: data, from: offset),
                      length <= UInt64(data.count - start) else { throw CRXError.invalidHeader }
                offset = start + Int(length)
                result.append((number, data.subdata(in: start..<offset)))
            default:
                throw CRXError.invalidHeader
            }
        }
        return result
    }

    private static func readVarint(data: Data, from offset: Int) -> (UInt64, Int)? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        var current = offset
        let count = data.count

        while current < count {
            let byte = data[current]
            current += 1
            if shift == 63 && byte > 1 { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return (value, current)
            }
            shift += 7
            if shift >= 64 { return nil }
        }
        return nil
    }

    // MARK: - Extracción e Inspección Segura
    static func extractAndInspect(crxData: Data, expectedId: String?, stagingDir: URL) throws -> StagedExtensionInfo {
        let (zipData, derivedIds) = try parseAndValidate(crxData: crxData, expectedId: expectedId)
        guard let resolvedId = derivedIds.first else { throw CRXError.signatureVerificationFailed }

        let tempZip = stagingDir.appendingPathComponent("package.zip")
        try zipData.write(to: tempZip, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempZip) }

        try safeUnzip(zipURL: tempZip, destinationDir: stagingDir)
        return try inspectExtractedDirectory(directory: stagingDir, extensionId: resolvedId)
    }

    static func safeUnzip(zipURL: URL, destinationDir: URL) throws {
        // 1. Validar lista de archivos con zipinfo / unzip -Z -1
        let listProcess = Process()
        listProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listProcess.arguments = ["-Z", "-1", zipURL.path]
        let outPipe = Pipe()
        listProcess.environment = ["LC_ALL": "C"]
        listProcess.standardOutput = outPipe
        listProcess.standardError = FileHandle.nullDevice
        try listProcess.run()
        let listingData = outPipe.fileHandleForReading.readDataToEndOfFile()
        listProcess.waitUntilExit()

        guard listProcess.terminationStatus == 0 else {
            throw CRXError.unzipFailed(tr("Error al listar ZIP"))
        }

        let listing = String(data: listingData, encoding: .utf8) ?? ""
        let entries = listing.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        guard entries.count <= maxEntryCount else {
            throw CRXError.tooManyEntries(entries.count)
        }

        // Inspeccionar detalladamente con unzip -Z -s para validar symlinks y tipos
        let detailProcess = Process()
        detailProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        detailProcess.arguments = ["-Z", "-s", zipURL.path]
        let detailPipe = Pipe()
        detailProcess.environment = ["LC_ALL": "C"]
        detailProcess.standardOutput = detailPipe
        try detailProcess.run()
        let detailData = detailPipe.fileHandleForReading.readDataToEndOfFile()
        detailProcess.waitUntilExit()
        guard detailProcess.terminationStatus == 0,
              let detailOut = String(data: detailData, encoding: .utf8),
              let summary = detailOut.split(whereSeparator: \.isNewline).last,
              let sizeRange = summary.range(of: #"\d+(?= bytes uncompressed)"#, options: .regularExpression),
              let size = Int(summary[sizeRange]) else { throw CRXError.invalidHeader }
        guard size <= maxUncompressedBytes else { throw CRXError.packageTooLarge(size) }

        for line in detailOut.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("Archive:") || trimmed.hasPrefix("Zip file size:") { continue }
            // Si el modo empieza con 'l' o contiene atributos de enlace simbólico
            if trimmed.hasPrefix("l") || trimmed.hasPrefix("?l") {
                throw CRXError.symlinkForbidden(trimmed)
            }
        }

        let destStandardized = destinationDir.resolvingSymlinksInPath().standardizedFileURL.path
        let destPrefix = destStandardized.hasSuffix("/") ? destStandardized : destStandardized + "/"
        for entry in entries {
            let cleanEntry = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            // Zip Slip & backslash checks
            if cleanEntry.contains("..") || cleanEntry.hasPrefix("/") || cleanEntry.hasPrefix("\\")
                || entry.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                throw CRXError.zipSlipDetected(entry)
            }
            let targetPath = destinationDir.appendingPathComponent(cleanEntry).standardizedFileURL.path
            guard targetPath == destStandardized || targetPath.hasPrefix(destPrefix) else {
                throw CRXError.zipSlipDetected(entry)
            }
            // Check forbidden binary extensions using normalized component without trailing whitespace bypass.
            let fileExt = URL(fileURLWithPath: cleanEntry).pathExtension
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if forbiddenExtensions.contains(fileExt) {
                throw CRXError.forbiddenExecutable(entry)
            }
        }

        // 2. Descomprimir de forma segura
        let unzipProcess = Process()
        unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzipProcess.arguments = ["-q", "-o", zipURL.path, "-d", destinationDir.path]
        let unzipErr = Pipe()
        unzipProcess.environment = ["LC_ALL": "C"]
        unzipProcess.standardError = unzipErr
        try unzipProcess.run()
        let unzipErrorData = unzipErr.fileHandleForReading.readDataToEndOfFile()
        unzipProcess.waitUntilExit()

        guard unzipProcess.terminationStatus == 0 else {
            let err = String(data: unzipErrorData, encoding: .utf8) ?? tr("Fallo en descompresión")
            throw CRXError.unzipFailed(err)
        }

        // 3. Post-verificación en disco: asegurar no symlinks y limpiar permisos de ejecución no deseados
        try validateDirectory(destinationDir)
    }

    static func validateDirectory(_ directory: URL) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        let root = try directory.resourceValues(forKeys: Set(keys))
        guard root.isDirectory == true, root.isSymbolicLink != true else {
            throw CRXError.symlinkForbidden(directory.lastPathComponent)
        }
        var traversalError: Error?
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: keys, errorHandler: { _, error in
            traversalError = error
            return false
        }) else { throw CRXError.missingManifest }
        var totalBytes = 0
        var count = 0
        while let item = enumerator.nextObject() as? URL {
            count += 1
            guard count <= maxEntryCount else { throw CRXError.tooManyEntries(count) }
            let values = try item.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { throw CRXError.symlinkForbidden(item.lastPathComponent) }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true, !forbiddenExtensions.contains(item.pathExtension.lowercased()) else {
                throw CRXError.forbiddenExecutable(item.lastPathComponent)
            }
            totalBytes += values.fileSize ?? 0
            guard totalBytes <= maxUncompressedBytes else { throw CRXError.packageTooLarge(totalBytes) }
        }
        if let traversalError { throw traversalError }
    }

    // MARK: - Inspección de Manifest y Permisos
    static func inspectExtractedDirectory(directory: URL, extensionId: String) throws -> StagedExtensionInfo {
        let manifestFile = directory.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestFile.path) else {
            throw CRXError.missingManifest
        }
        guard let data = try? Data(contentsOf: manifestFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CRXError.invalidManifest(tr("No se pudo parsear el archivo manifest.json como JSON"))
        }

        let name = json["name"] as? String ?? tr("Extensión sin nombre")
        guard let version = json["version"] as? String, versionParts(version) != nil else {
            throw CRXError.invalidManifest(tr("Versión ausente o inválida"))
        }
        let description = json["description"] as? String ?? ""
        let manifestVersion = json["manifest_version"] as? Int ?? 3

        var permissions: [String] = []
        if let perms = json["permissions"] as? [String] {
            permissions.append(contentsOf: perms.filter { !$0.contains("://") && $0 != "<all_urls>" })
        }

        var optionalPermissions: [String] = []
        if let optPerms = json["optional_permissions"] as? [String] {
            optionalPermissions.append(contentsOf: optPerms)
        }
        if let optHosts = json["optional_host_permissions"] as? [String] {
            for host in optHosts where !optionalPermissions.contains(host) {
                optionalPermissions.append(host)
            }
        }

        var hostPermissions = (json["permissions"] as? [String] ?? [])
            .filter { $0.contains("://") || $0 == "<all_urls>" }
        if let hosts = json["host_permissions"] as? [String] {
            hostPermissions.append(contentsOf: hosts)
        }

        // En Manifest V2 o V3, content_scripts matches también implican acceso host
        if let scripts = json["content_scripts"] as? [[String: Any]] {
            for script in scripts {
                if let matches = script["matches"] as? [String] {
                    for m in matches where !hostPermissions.contains(m) {
                        hostPermissions.append(m)
                    }
                }
            }
        }

        // Permisos no soportados por WebKit
        let unsupported = permissions.filter { !webKitSupportedPermissions.contains($0) }

        var icons: [String: String] = [:]
        if let iconDict = json["icons"] as? [String: String] {
            icons = iconDict
        } else {
            for key in ["action", "browser_action", "page_action"] {
                guard let action = json[key] as? [String: Any] else { continue }
                if let defaultIcon = action["default_icon"] as? [String: String], !defaultIcon.isEmpty {
                    icons = defaultIcon
                    break
                } else if let defaultIconStr = action["default_icon"] as? String, !defaultIconStr.isEmpty {
                    icons = ["default": defaultIconStr]
                    break
                }
            }
        }

        return StagedExtensionInfo(
            id: extensionId,
            name: name,
            version: version,
            description: description,
            manifestVersion: manifestVersion,
            permissions: permissions,
            optionalPermissions: optionalPermissions,
            unsupportedPermissions: unsupported,
            hostPermissions: hostPermissions,
            icons: icons,
            stagingPath: directory.path,
            isUpdate: false,
            currentVersion: nil
        )
    }
}
