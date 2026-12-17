import Foundation

enum GrabExportError: LocalizedError {
    case emptySelection
    case cancelled
    case symlinkRejected(String)
    case archiveFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            return tr("No hay elementos capturados para exportar.")
        case .cancelled:
            return tr("Exportación cancelada.")
        case .symlinkRejected(let name):
            return tr("Archivo omitido por seguridad (enlace simbólico): %@", name)
        case .archiveFailed(let reason):
            return tr("No se pudo crear el archivo ZIP: %@", reason)
        }
    }
}

struct GrabExportSummary {
    let destinationURL: URL
    let exportedCount: Int
}

final class GrabExportService {
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func export(
        items: [GrabItem],
        spaceName: String,
        store: GrabShelfStore,
        to destinationURL: URL,
        onProcessCreated: (@Sendable (Process) -> Void)? = nil
    ) async throws -> GrabExportSummary {
        guard !items.isEmpty else { throw GrabExportError.emptySelection }
        try Task.checkCancellation()

        let fm = FileManager.default
        let workRoot = fm.temporaryDirectory.appendingPathComponent("vertical-grab-export-\(UUID().uuidString)", isDirectory: true)
        let bundleName = GrabSecurity.sanitizedFilename("Vertical-Grab-\(spaceName)", fallback: "Vertical-Grab")
        let stagingDir = workRoot.appendingPathComponent(bundleName, isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: workRoot) }

        let imagesDir = stagingDir.appendingPathComponent("Images", isDirectory: true)
        let vectorsDir = stagingDir.appendingPathComponent("Vectors", isDirectory: true)
        let colorsDir = stagingDir.appendingPathComponent("Colors", isDirectory: true)
        let typoDir = stagingDir.appendingPathComponent("Typography", isDirectory: true)
        let textDir = stagingDir.appendingPathComponent("Text", isDirectory: true)
        let elementsDir = stagingDir.appendingPathComponent("Elements", isDirectory: true)

        var usedImageNames: Set<String> = []
        var usedVectorNames: Set<String> = []
        var paletteEntries: [[String: String]] = []
        var paletteCSS: [String] = [":root {"]
        var fontEntries: [[String: String]] = []
        var fontCSS: [String] = []
        var textSnippets: [String] = []
        var links: [String] = []
        var elementCSS: [String] = []
        var elementHTML: [String] = []
        var sourceRecords: [[String: String]] = []
        var notesLines: [String] = []

        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let sanitizedOrigin = GrabSecurity.sanitizedOriginURL(item.sourceURL)
            var sourceRecord: [String: String] = [
                "id": item.id,
                "kind": item.kind.rawValue,
                "title": item.title,
                "sourceURL": sanitizedOrigin,
                "capturedAt": isoFormatter.string(from: item.capturedAt),
                "licenseNote": "Captured on demand for reference; original site assets remain subject to their respective copyright and license terms."
            ]

            switch item.kind {
            case .image:
                if let img = item.image {
                    if let assetURL = store.assetURL(for: item) {
                        let values = try assetURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                        if values.isSymbolicLink == true || values.isRegularFile != true {
                            throw GrabExportError.symlinkRejected(assetURL.lastPathComponent)
                        }
                        try fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                        let ext = GrabSecurity.imageExtension(for: img.mimeType, url: img.sourceURL)
                        let baseStem = GrabSecurity.sanitizedFilename(item.title, fallback: "image-\(index + 1)")
                        let filename = uniqueFilename(stem: baseStem, ext: ext, used: &usedImageNames)
                        try fm.copyItem(at: assetURL, to: imagesDir.appendingPathComponent(filename))
                        sourceRecord["exportedFile"] = "Images/\(filename)"
                    } else if let reason = img.blockedReason {
                        sourceRecord["blockedReason"] = reason
                    }
                    let refURL = GrabSecurity.sanitizedOriginURL(img.sourceURL)
                    if !refURL.isEmpty {
                        links.append("[\(item.title)] \(refURL)")
                    }
                }

            case .svg:
                if let rawSVG = item.svgMarkup, let safeSVG = GrabSecurity.sanitizeSVG(rawSVG) {
                    try fm.createDirectory(at: vectorsDir, withIntermediateDirectories: true)
                    let baseStem = GrabSecurity.sanitizedFilename(item.title, fallback: "vector-\(index + 1)")
                    let filename = uniqueFilename(stem: baseStem, ext: "svg", used: &usedVectorNames)
                    try safeSVG.write(to: vectorsDir.appendingPathComponent(filename), atomically: true, encoding: .utf8)
                    sourceRecord["exportedFile"] = "Vectors/\(filename)"
                }

            case .color:
                if let color = item.color {
                    let token = GrabSecurity.sanitizedFilename("color-\(paletteEntries.count + 1)-\(item.title)", fallback: "color-\(paletteEntries.count + 1)").lowercased()
                    var entry: [String: String] = [
                        "token": token,
                        "hex": color.hex,
                        "rgb": color.rgb,
                        "hsl": color.hsl,
                        "sourceURL": sanitizedOrigin
                    ]
                    let commentRGB = SecuritySanitizers.sanitizedCSSCommentText(color.rgb)
                    let commentHSL = SecuritySanitizers.sanitizedCSSCommentText(color.hsl)
                    paletteCSS.append("  --\(token): \(color.hex); /* \(commentRGB) | \(commentHSL) */")
                    if let bgHex = color.backgroundHex {
                        entry["backgroundHex"] = bgHex
                        if let bgRGB = color.backgroundRGB { entry["backgroundRGB"] = bgRGB }
                        if let bgHSL = color.backgroundHSL { entry["backgroundHSL"] = bgHSL }
                        paletteCSS.append("  --\(token)-bg: \(bgHex);")
                    }
                    paletteEntries.append(entry)
                }

            case .typography:
                if let typo = item.typography {
                    let cls = GrabSecurity.sanitizedFilename("type-\(fontEntries.count + 1)", fallback: "type-\(fontEntries.count + 1)").lowercased()
                    fontEntries.append([
                        "token": cls,
                        "fontFamily": typo.fontFamily,
                        "fontSize": typo.fontSize,
                        "fontWeight": typo.fontWeight,
                        "lineHeight": typo.lineHeight,
                        "letterSpacing": typo.letterSpacing,
                        "sourceURL": sanitizedOrigin
                    ])
                    fontCSS.append("""
                    .\(cls) {
                      font-family: \(typo.fontFamily);
                      font-size: \(typo.fontSize);
                      font-weight: \(typo.fontWeight);
                      line-height: \(typo.lineHeight);
                      letter-spacing: \(typo.letterSpacing);
                    }
                    """)
                }

            case .text:
                if let text = item.text, !text.isEmpty {
                    textSnippets.append("--- \(item.title) (\(sanitizedOrigin)) ---\n\(text)")
                }
                if let link = item.linkURL, !link.isEmpty {
                    let cleanLink = GrabSecurity.sanitizedOriginURL(link)
                    if !cleanLink.isEmpty { links.append(cleanLink) }
                }

            case .element:
                if let el = item.element {
                    let safeTag = SecuritySanitizers.sanitizedCSSCommentText(el.tagName)
                    let safeOrigin = SecuritySanitizers.sanitizedCSSCommentText(sanitizedOrigin)
                    elementCSS.append("/* \(safeTag) · \(safeOrigin) */\n\(el.summaryCSS)")
                    if let html = el.sanitizedHTML, !html.isEmpty {
                        let safeHTMLTag = safeTag.replacingOccurrences(of: "-->", with: "-- >")
                        let safeHTMLOrigin = safeOrigin.replacingOccurrences(of: "-->", with: "-- >")
                        elementHTML.append("<!-- \(safeHTMLTag) · \(safeHTMLOrigin) -->\n\(html)")
                    }
                }
            }

            if let note = item.notes, !note.isEmpty {
                notesLines.append("[\(item.kind.rawValue)] \(item.title): \(note)")
            }
            sourceRecords.append(sourceRecord)
        }

        if !paletteEntries.isEmpty {
            try fm.createDirectory(at: colorsDir, withIntermediateDirectories: true)
            paletteCSS.append("}")
            try writeJSON(paletteEntries, to: colorsDir.appendingPathComponent("palette.json"))
            try paletteCSS.joined(separator: "\n").write(to: colorsDir.appendingPathComponent("palette.css"), atomically: true, encoding: .utf8)
        }
        if !fontEntries.isEmpty {
            try fm.createDirectory(at: typoDir, withIntermediateDirectories: true)
            try writeJSON(fontEntries, to: typoDir.appendingPathComponent("fonts.json"))
            try fontCSS.joined(separator: "\n\n").write(to: typoDir.appendingPathComponent("fonts.css"), atomically: true, encoding: .utf8)
        }
        if !textSnippets.isEmpty || !links.isEmpty {
            try fm.createDirectory(at: textDir, withIntermediateDirectories: true)
            if !textSnippets.isEmpty {
                try textSnippets.joined(separator: "\n\n").write(to: textDir.appendingPathComponent("snippets.txt"), atomically: true, encoding: .utf8)
            }
            if !links.isEmpty {
                try links.joined(separator: "\n").write(to: textDir.appendingPathComponent("links.txt"), atomically: true, encoding: .utf8)
            }
        }
        if !elementCSS.isEmpty || !elementHTML.isEmpty {
            try fm.createDirectory(at: elementsDir, withIntermediateDirectories: true)
            if !elementCSS.isEmpty {
                try elementCSS.joined(separator: "\n\n").write(to: elementsDir.appendingPathComponent("components.css"), atomically: true, encoding: .utf8)
            }
            if !elementHTML.isEmpty {
                try elementHTML.joined(separator: "\n\n").write(to: elementsDir.appendingPathComponent("components.html.txt"), atomically: true, encoding: .utf8)
            }
        }

        try writeJSON(sourceRecords, to: stagingDir.appendingPathComponent("sources.json"))
        if !notesLines.isEmpty {
            try notesLines.joined(separator: "\n").write(to: stagingDir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        }

        try Task.checkCancellation()
        let tempZip = workRoot.appendingPathComponent("\(bundleName).zip")
        try await runDittoZip(sourceDir: stagingDir, zipURL: tempZip, onProcessCreated: onProcessCreated)
        try Task.checkCancellation()

        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempZip)
        } else {
            try fm.moveItem(at: tempZip, to: destinationURL)
        }

        return GrabExportSummary(destinationURL: destinationURL, exportedCount: items.count)
    }

    private static func uniqueFilename(stem: String, ext: String, used: inout Set<String>) -> String {
        var candidate = "\(stem).\(ext)"
        var counter = 2
        while used.contains(candidate.lowercased()) {
            candidate = "\(stem)-\(counter).\(ext)"
            counter += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func runDittoZip(
        sourceDir: URL,
        zipURL: URL,
        onProcessCreated: (@Sendable (Process) -> Void)?
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--keepParent", sourceDir.path, zipURL.path]
            let errPipe = Pipe()
            process.standardError = errPipe
            onProcessCreated?(process)

            process.terminationHandler = { proc in
                if proc.terminationReason == .uncaughtSignal {
                    continuation.resume(throwing: GrabExportError.cancelled)
                    return
                }
                if proc.terminationStatus == 0 {
                    continuation.resume(returning: ())
                } else {
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "ditto exit \(proc.terminationStatus)"
                    continuation.resume(throwing: GrabExportError.archiveFailed(msg))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: GrabExportError.archiveFailed(error.localizedDescription))
            }
        }
    }
}
