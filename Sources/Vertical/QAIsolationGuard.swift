import Darwin
import Foundation

enum QAIsolationError: Error, Equatable {
    case nonFileURL
    case emptyPath
    case nonCanonicalPath(String)
    case symlinkRejected(String)
    case outsideTemporaryRoot(String)
    case productionPathForbidden(String)
    case missingIsolatedProfile
}

/// Fail-closed path canonicalization, symlink rejection, and production-profile
/// boundary guards for QA and isolated first-run harnesses.
enum QAIsolationGuard {
    private static let forbiddenPathComponents: Set<String> = [
        "Library",
        "Application Support",
        "Vertical WebKit",
        "VerticalQA",
        "Vertical uBO QA",
    ]

    static func rejectSymlink(at url: URL) throws {
        guard url.isFileURL else { throw QAIsolationError.nonFileURL }
        let path = url.path
        guard !path.isEmpty else { throw QAIsolationError.emptyPath }
        var st = stat()
        if Darwin.lstat(path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw QAIsolationError.symlinkRejected(path)
            }
            return
        }
        if errno == ELOOP || errno == ENOTDIR {
            throw QAIsolationError.symlinkRejected(path)
        }
    }

    static func isProductionOrLibraryPath(_ url: URL) -> Bool {
        guard url.isFileURL else { return true }
        let standardized = url.standardizedFileURL
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        for candidate in [standardized, resolved] {
            if candidate.pathComponents.contains(where: { forbiddenPathComponents.contains($0) }) {
                return true
            }
        }
        let fm = FileManager.default
        let protectedRoots = [
            fm.urls(for: .libraryDirectory, in: .userDomainMask).first,
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        ].compactMap { $0 }
        for protected in protectedRoots {
            let roots = [protected.standardizedFileURL.path, protected.resolvingSymlinksInPath().standardizedFileURL.path]
            for rootPath in roots where !rootPath.isEmpty && rootPath != "/" {
                for candidatePath in [standardized.path, resolved.path] {
                    if candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") {
                        return true
                    }
                }
            }
        }
        return false
    }

    static func rejectProductionOrLibraryPath(_ url: URL) throws {
        guard url.isFileURL else { throw QAIsolationError.nonFileURL }
        guard !url.path.isEmpty else { throw QAIsolationError.emptyPath }
        if isProductionOrLibraryPath(url) {
            throw QAIsolationError.productionPathForbidden(url.path)
        }
    }

    static func canonicalTemporaryBase(_ temporaryDirectory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard temporaryDirectory.isFileURL else { throw QAIsolationError.nonFileURL }
        guard !temporaryDirectory.path.isEmpty else { throw QAIsolationError.emptyPath }
        if temporaryDirectory.pathComponents.contains("..") || temporaryDirectory.pathComponents.contains(".") {
            throw QAIsolationError.nonCanonicalPath(temporaryDirectory.path)
        }
        try rejectProductionOrLibraryPath(temporaryDirectory)
        let canonical = temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard canonical.path != "/" else {
            throw QAIsolationError.outsideTemporaryRoot(canonical.path)
        }
        try rejectProductionOrLibraryPath(canonical)
        try rejectSymlink(at: canonical)
        return canonical
    }

    /// Validates an explicit QA/test directory inside `temporaryDirectory` without
    /// creating any files or directories on disk. Rejects non-canonical segments,
    /// symlinks anywhere in the relative subpath, and any production/Library target.
    static func validatedTemporaryDirectory(
        _ candidate: URL,
        within temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        guard candidate.isFileURL else { throw QAIsolationError.nonFileURL }
        let rawPath = candidate.path
        guard !rawPath.isEmpty else { throw QAIsolationError.emptyPath }
        if candidate.pathComponents.contains("..") || candidate.pathComponents.contains(".") {
            throw QAIsolationError.nonCanonicalPath(rawPath)
        }

        // Check the literal candidate before resolving so symlinks inside temp fail closed.
        try rejectSymlink(at: candidate)
        try rejectProductionOrLibraryPath(candidate)

        let canonicalBase = try canonicalTemporaryBase(temporaryDirectory)
        let canonicalCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        try rejectProductionOrLibraryPath(canonicalCandidate)

        guard canonicalCandidate.path != canonicalBase.path,
              canonicalCandidate.path.hasPrefix(canonicalBase.path + "/") else {
            throw QAIsolationError.outsideTemporaryRoot(canonicalCandidate.path)
        }

        let rawStandardized = candidate.standardizedFileURL
        let rawBaseStandardized = temporaryDirectory.standardizedFileURL
        let matchedBase: URL?
        if rawStandardized.path.hasPrefix(canonicalBase.path + "/") {
            matchedBase = canonicalBase
        } else if rawStandardized.path.hasPrefix(rawBaseStandardized.path + "/") {
            matchedBase = rawBaseStandardized
        } else {
            matchedBase = nil
        }

        if let matchedBase {
            let suffix = String(rawStandardized.path.dropFirst(matchedBase.path.count + 1))
            var cursor = matchedBase
            for component in suffix.split(separator: "/").map(String.init) {
                cursor = cursor.appendingPathComponent(component, isDirectory: true)
                try rejectSymlink(at: cursor)
            }
        } else {
            // Candidate used a non-matching prefix (e.g. symlinked parent) before resolving into canonicalBase.
            throw QAIsolationError.symlinkRejected(rawPath)
        }

        try rejectSymlink(at: canonicalCandidate)
        return canonicalCandidate
    }

    static func writeRestrictedAtomic(data: Data, to destinationURL: URL) throws {
        guard destinationURL.isFileURL else { throw QAIsolationError.nonFileURL }
        let dir = destinationURL.deletingLastPathComponent()
        try rejectSymlink(at: dir)
        try rejectSymlink(at: destinationURL)
        let tempName = ".vertical-export-\(UUID().uuidString).tmp"
        let tempURL = dir.appendingPathComponent(tempName)
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var moved = false
        defer {
            if !moved {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard Darwin.rename(tempURL.path, destinationURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        moved = true
        _ = Darwin.chmod(destinationURL.path, S_IRUSR | S_IWUSR)
    }
}
