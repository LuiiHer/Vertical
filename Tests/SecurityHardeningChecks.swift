import Darwin
import Foundation
import SQLite3

@main
struct SecurityHardeningChecks {
    private static var passed = 0
    private static var failed = 0

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        if condition() {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL: \(label)\n", stderr)
        }
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            fputs("Usage: SecurityHardeningChecks <temp-fixture-dir>\n", stderr)
            exit(2)
        }
        let tempRoot = URL(fileURLWithPath: args[1], isDirectory: true)

        checkFilenameSanitizer()
        checkFileContainment(tempRoot: tempRoot)
        checkOriginAndPreferenceValidators(tempRoot: tempRoot)
        checkHeaderAndCommentSanitizers()
        checkPasswordCSVHardening()
        checkSQLiteSnapshotHardening(tempRoot: tempRoot)
        checkCRXUnzipHardening(tempRoot: tempRoot)

        print("PASS: SecurityHardeningChecks (\(passed) checks passed, \(failed) failed)")
        if failed > 0 { exit(1) }
    }

    private static func checkFilenameSanitizer() {
        check(
            SecuritySanitizers.sanitizedDownloadFilename("../../.zshrc", fallback: "Download") == "zshrc",
            "Strips traversal and leading dots from dotfiles"
        )
        check(
            SecuritySanitizers.sanitizedDownloadFilename("report\u{202E}gpj.txt", fallback: "Download") == "reportgpj.txt",
            "Removes RTLO directional override character"
        )
        check(
            SecuritySanitizers.sanitizedDownloadFilename("...", fallback: "Download") == "Download",
            "Falls back when name consists solely of dots"
        )
        check(
            SecuritySanitizers.sanitizedDownloadFilename("a:b\\c/foo\0bar.png", fallback: "Download") == "foobar.png",
            "Takes last segment and strips NUL"
        )
        check(
            SecuritySanitizers.sanitizedDownloadFilename("..hidden:name.txt", fallback: "Download") == "hidden-name.txt",
            "Neutralizes colon and leading dots"
        )
        let longName = String(repeating: "a", count: 240) + ".tar.gz"
        let clamped = SecuritySanitizers.sanitizedDownloadFilename(longName, fallback: "Download")
        check(clamped.utf16.count <= 200 && clamped.hasSuffix(".gz"), "Clamps overlong filenames preserving extension")
    }

    private static func checkFileContainment(tempRoot: URL) {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("contain", isDirectory: true)
        let sub = dir.appendingPathComponent("scripts", isDirectory: true)
        let outside = tempRoot.appendingPathComponent("outside.txt")
        let inside = sub.appendingPathComponent("content.js")
        let linkInside = sub.appendingPathComponent("linked.js")

        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        fm.createFile(atPath: outside.path, contents: Data("outside".utf8))
        fm.createFile(atPath: inside.path, contents: Data("inside".utf8))
        try? fm.createSymbolicLink(at: linkInside, withDestinationURL: outside)

        check(SecuritySanitizers.isRegularNonSymlinkFile(inside), "Accepts regular file")
        check(!SecuritySanitizers.isRegularNonSymlinkFile(linkInside), "Rejects symlink file")
        check(SecuritySanitizers.isContainedRegularFile(inside, inside: dir), "Accepts contained regular file")
        check(!SecuritySanitizers.isContainedRegularFile(linkInside, inside: dir), "Rejects contained symlink")
        check(!SecuritySanitizers.isContainedRegularFile(outside, inside: dir), "Rejects outside regular file")
    }

    private static func checkOriginAndPreferenceValidators(tempRoot: URL) {
        check(
            SecuritySanitizers.validatedCredentialOrigin("HTTPS://Example.COM:8443/") == "https://example.com:8443",
            "Normalizes valid origin with port"
        )
        check(
            SecuritySanitizers.validatedCredentialOrigin("https://user:pass@example.com") == nil,
            "Rejects credential origin with userinfo"
        )
        check(
            SecuritySanitizers.validatedCredentialOrigin("https://example.com/login?a=1") == nil,
            "Rejects credential origin with path/query"
        )
        check(
            SecuritySanitizers.validatedCredentialOrigin("javascript:alert(1)") == nil,
            "Rejects non-HTTP(S) credential origin"
        )

        check(SecuritySanitizers.isSafeDirectoryPath(""), "Allows empty downloadsDirectory reset")
        check(SecuritySanitizers.isSafeDirectoryPath(tempRoot.path), "Allows valid existing directory")
        check(!SecuritySanitizers.isSafeDirectoryPath("../relative"), "Rejects relative downloadsDirectory")
        check(!SecuritySanitizers.isSafeDirectoryPath("/tmp/../etc"), "Rejects traversal in downloadsDirectory")

        let linkDir = tempRoot.appendingPathComponent("dir-link")
        try? FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: tempRoot)
        check(!SecuritySanitizers.isSafeDirectoryPath(linkDir.path), "Rejects symlink downloadsDirectory")

        check(SecuritySanitizers.isValidCustomSearchTemplate(""), "Allows empty customSearchURL")
        check(SecuritySanitizers.isValidCustomSearchTemplate("https://"), "Allows partial https prefix while typing")
        check(
            SecuritySanitizers.isValidCustomSearchTemplate("https://kagi.com/search?q={query}"),
            "Allows HTTPS custom search template"
        )
        check(
            !SecuritySanitizers.isValidCustomSearchTemplate("javascript:void(0)"),
            "Rejects javascript scheme in customSearchURL"
        )
        check(
            !SecuritySanitizers.isValidCustomSearchTemplate("file:///etc/hosts"),
            "Rejects file scheme in customSearchURL"
        )

        check(
            SecuritySanitizers.validatedHTTPURL(URL(string: "https://example.com/img.png")) != nil,
            "Accepts clean HTTPS URL"
        )
        check(
            SecuritySanitizers.validatedHTTPURL(URL(string: "data:image/svg+xml,<svg/>")) == nil,
            "Rejects data SVG URL in HTTP validator"
        )
        check(
            SecuritySanitizers.validatedHTTPURL(URL(string: "https://a@example.com/img.png")) == nil,
            "Rejects userinfo in HTTP URL"
        )

        check(SecuritySanitizers.safeImageExtension(mimeType: "image/PNG; charset=utf-8") == "png", "Extracts png from MIME")
        check(SecuritySanitizers.safeImageExtension(mimeType: "image/svg+xml") == nil, "Excludes SVG MIME from raster extensions")
        check(SecuritySanitizers.safeImageExtension(mimeType: "text/html") == nil, "Excludes HTML MIME")

        let httpsURL = URL(string: "https://app.example.test/page")!
        check(
            SecuritySanitizers.matchingSecurityOrigin(scheme: "https", host: "app.example.test", port: 0, against: httpsURL),
            "Matches default port 0 against HTTPS URL"
        )
        check(
            !SecuritySanitizers.matchingSecurityOrigin(scheme: "https", host: "", port: 0, against: httpsURL),
            "Rejects empty host opaque origin"
        )
        check(
            !SecuritySanitizers.matchingSecurityOrigin(scheme: "https", host: "app.example.test", port: 8443, against: httpsURL),
            "Rejects mismatched explicit port"
        )
        check(
            !SecuritySanitizers.matchingSecurityOrigin(scheme: "http", host: "app.example.test", port: 80, against: httpsURL),
            "Rejects scheme downgrade mismatch"
        )
    }

    private static func checkHeaderAndCommentSanitizers() {
        check(SecuritySanitizers.sanitizedHeaderToken("Vertical/1.0") == "Vertical/1.0", "Keeps clean header token")
        check(SecuritySanitizers.sanitizedHeaderToken("Bad\r\nX-Injected: 1") == nil, "Rejects CRLF header token")
        check(SecuritySanitizers.sanitizedHeaderToken("Bad\0Token") == nil, "Rejects NUL header token")

        let comment = SecuritySanitizers.sanitizedCSSCommentText("foo */ body { color: red } /* bar")
        check(!comment.contains("*/") && !comment.contains("/*"), "Neutralizes CSS comment breakouts")
    }

    private static func checkPasswordCSVHardening() {
        let csv = PasswordCSVHelper.serializeCSV([
            (origin: "https://example.test", username: "=cmd", password: "-secret+pass@1"),
            (origin: "https://site.test", username: "\t+user", password: "ok")
        ])
        check(csv.contains("'=cmd"), "Prefixes formula trigger in exported username")
        check(csv.contains("'\t+user"), "Prefixes tab+formula trigger in exported username")
        check(csv.contains(",-secret+pass@1\n"), "Preserves password verbatim without corruption")

        let parsed = PasswordCSVHelper.parseCredentials(from: "name,url,username,password\nx,https://user:pass@evil.test,u,p\n")
        check(parsed.credentials.isEmpty && parsed.skippedMalformed == 1, "Rejects credential URL containing userinfo")
    }

    private static func checkSQLiteSnapshotHardening(tempRoot: URL) {
        let dbURL = tempRoot.appendingPathComponent("sample.sqlite")
        var db: OpaquePointer?
        if sqlite3_open(dbURL.path, &db) == SQLITE_OK, let handle = db {
            sqlite3_exec(handle, "CREATE TABLE items (v TEXT); INSERT INTO items VALUES ('ok');", nil, nil, nil)
            sqlite3_close(handle)
        }

        let value = try? MigrationSQLiteReader.withReadOnlySnapshot(at: dbURL) { handle -> String? in
            var stmt: OpaquePointer?
            defer { if let stmt { sqlite3_finalize(stmt) } }
            guard sqlite3_prepare_v2(handle, "SELECT v FROM items LIMIT 1", -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return MigrationSQLiteReader.columnString(stmt, index: 0)
        }
        check(value == "ok", "Reads regular SQLite snapshot")

        let dbLink = tempRoot.appendingPathComponent("sample-link.sqlite")
        try? FileManager.default.createSymbolicLink(at: dbLink, withDestinationURL: dbURL)
        var symlinkRejected = false
        do {
            _ = try MigrationSQLiteReader.withReadOnlySnapshot(at: dbLink) { _ in 1 }
        } catch {
            symlinkRejected = true
        }
        check(symlinkRejected, "Rejects symlinked SQLite file before copy")
    }

    private static func checkCRXUnzipHardening(tempRoot: URL) {
        let validZip = tempRoot.appendingPathComponent("valid.zip")
        let trailingSpaceExecZip = tempRoot.appendingPathComponent("trailing-exec.zip")
        let validDest = tempRoot.appendingPathComponent("crx-valid-dest", isDirectory: true)
        let badDest = tempRoot.appendingPathComponent("crx-bad-dest", isDirectory: true)

        var validUnzipOK = false
        if FileManager.default.fileExists(atPath: validZip.path) {
            do {
                try CRXPackageHelper.safeUnzip(zipURL: validZip, destinationDir: validDest)
                validUnzipOK = FileManager.default.fileExists(atPath: validDest.appendingPathComponent("manifest.json").path)
            } catch {
                validUnzipOK = false
            }
        }
        check(validUnzipOK, "Extracts safe CRX zip archive")

        var blockedTrailingExec = false
        if FileManager.default.fileExists(atPath: trailingSpaceExecZip.path) {
            do {
                try CRXPackageHelper.safeUnzip(zipURL: trailingSpaceExecZip, destinationDir: badDest)
            } catch CRXError.forbiddenExecutable {
                blockedTrailingExec = true
            } catch {
                blockedTrailingExec = false
            }
        }
        check(blockedTrailingExec, "Blocks forbidden executable extension with trailing whitespace")
    }
}
