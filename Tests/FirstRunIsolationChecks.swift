import Darwin
import Foundation

@main
struct FirstRunIsolationChecks {
    static func expectThrows<E: Error & Equatable>(
        _ expected: E? = nil,
        _ label: String,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            preconditionFailure("Expected failure for: \(label)")
        } catch let error as E {
            if let expected {
                precondition(error == expected, "\(label): expected \(expected), got \(error)")
            }
        } catch {
            if expected != nil {
                preconditionFailure("\(label): unexpected error \(error)")
            }
        }
    }

    static func main() {
        let fm = FileManager.default
        let rawSuiteRoot = fm.temporaryDirectory
            .appendingPathComponent("vertical-first-run-checks-\(UUID().uuidString)", isDirectory: true)
        let suiteRoot = try! QAIsolationGuard.validatedTemporaryDirectory(rawSuiteRoot)
        try! fm.createDirectory(at: suiteRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: suiteRoot) }

        // 1. Explicit temporary root resolves cleanly without touching production
        let explicitRaw = suiteRoot.appendingPathComponent("explicit-profile", isDirectory: true)
        let isolated = try! BrowserProfile.isolatedTemporary(
            root: explicitRaw,
            temporaryDirectory: suiteRoot
        )
        let canonicalExplicit = try! isolated.requireIsolatedRoot(within: suiteRoot)
        precondition(isolated.isQA)
        precondition(isolated.sessionFile == nil)
        precondition(canonicalExplicit == explicitRaw.resolvingSymlinksInPath().standardizedFileURL)
        precondition(!QAIsolationGuard.isProductionOrLibraryPath(canonicalExplicit))
        precondition(!fm.fileExists(atPath: canonicalExplicit.path),
                     "isolatedTemporary must validate before creating directories")

        let persistentID = UUID()
        let persistentProfile = try! BrowserProfile.isolatedTemporary(
            root: explicitRaw,
            identifier: persistentID,
            persistentSession: true,
            websiteStoreID: persistentID,
            temporaryDirectory: suiteRoot
        )
        precondition(persistentProfile.sessionFile == canonicalExplicit.appendingPathComponent("session.json"))
        precondition(persistentProfile.websiteStoreID == persistentID)

        // 2. Fail closed BEFORE any IO on production, external, non-canonical, or non-QA inputs
        let libraryLike = ["Library", "Application Support", "Vertical WebKit"]
            .reduce(suiteRoot) { $0.appendingPathComponent($1, isDirectory: true) }
        expectThrows(QAIsolationError.productionPathForbidden(libraryLike.path), "reject Library path") {
            _ = try BrowserProfile.isolatedTemporary(root: libraryLike, temporaryDirectory: suiteRoot)
        }
        precondition(!fm.fileExists(atPath: suiteRoot.appendingPathComponent("Library").path))

        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let prodCandidate = appSupport.appendingPathComponent("Vertical WebKit", isDirectory: true)
            expectThrows(QAIsolationError.productionPathForbidden(prodCandidate.path), "reject production Application Support") {
                _ = try BrowserProfile.isolatedTemporary(root: prodCandidate, temporaryDirectory: suiteRoot)
            }
        }

        let outside = URL(fileURLWithPath: "/private/tmp/vertical-outside-root-\(UUID().uuidString)", isDirectory: true)
        expectThrows(QAIsolationError.outsideTemporaryRoot(outside.path), "reject path outside temp root") {
            _ = try BrowserProfile.isolatedTemporary(root: outside, temporaryDirectory: suiteRoot)
        }
        precondition(!fm.fileExists(atPath: outside.path))

        expectThrows(QAIsolationError.outsideTemporaryRoot(suiteRoot.path), "reject temp root itself") {
            _ = try BrowserProfile.isolatedTemporary(root: suiteRoot, temporaryDirectory: suiteRoot)
        }

        let dotDot = URL(fileURLWithPath: suiteRoot.path + "/a/../b", isDirectory: true)
        expectThrows(QAIsolationError.nonCanonicalPath(dotDot.path), "reject .. traversal") {
            _ = try QAIsolationGuard.validatedTemporaryDirectory(dotDot, within: suiteRoot)
        }
        precondition(!fm.fileExists(atPath: suiteRoot.appendingPathComponent("a").path))

        let nonFile = URL(string: "https://example.test/profile")!
        expectThrows(QAIsolationError.nonFileURL, "reject non-file URL") {
            _ = try QAIsolationGuard.validatedTemporaryDirectory(nonFile, within: suiteRoot)
        }

        let nonQA = BrowserProfile(qaID: nil, root: explicitRaw, sessionFile: nil, websiteStoreID: nil)
        expectThrows(QAIsolationError.missingIsolatedProfile, "requireIsolatedRoot rejects non-QA profile") {
            _ = try nonQA.requireIsolatedRoot(within: suiteRoot)
        }

        // 3. Symlink rejection BEFORE any IO
        let realTarget = suiteRoot.appendingPathComponent("real-target", isDirectory: true)
        try! fm.createDirectory(at: realTarget, withIntermediateDirectories: true)
        let leafLink = suiteRoot.appendingPathComponent("vertical-webkit-qa-\(UUID().uuidString)", isDirectory: true)
        try! fm.createSymbolicLink(at: leafLink, withDestinationURL: realTarget)

        expectThrows(QAIsolationError.symlinkRejected(leafLink.path), "reject symlink root") {
            _ = try BrowserProfile.isolatedTemporary(root: leafLink, temporaryDirectory: suiteRoot)
        }
        let nestedUnderLink = leafLink.appendingPathComponent("nested-child", isDirectory: true)
        expectThrows(QAIsolationError.symlinkRejected(leafLink.path), "reject symlink intermediate component") {
            _ = try BrowserProfile.isolatedTemporary(root: nestedUnderLink, temporaryDirectory: suiteRoot)
        }
        precondition(!fm.fileExists(atPath: realTarget.appendingPathComponent("nested-child").path))

        // PersistenceQA via BrowserProfile.resolve must fail closed on symlinked fixture directory
        let badResolved = BrowserProfile.resolve(
            arguments: ["Vertical", "--qa-persistence", "write", leafLink.path, UUID().uuidString, "http://127.0.0.1:8080/fixture"],
            bundleIdentifier: "com.vertical.webkit.qa",
            forceQA: true,
            temporaryDirectory: suiteRoot
        )
        precondition(badResolved.isQA && badResolved.root == nil && badResolved.sessionFile == nil && badResolved.websiteStoreID == nil)

        // Storage layer must refuse symlinks before any read/write
        let poisonTarget = suiteRoot.appendingPathComponent("poison-target.json")
        try! Data("{\"sentinel\":true}".utf8).write(to: poisonTarget)
        let symlinkProfile = suiteRoot.appendingPathComponent("symlink-profile", isDirectory: true)
        try! fm.createDirectory(at: symlinkProfile, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(at: symlinkProfile.appendingPathComponent("onboarding.json"), withDestinationURL: poisonTarget)
        try! fm.createSymbolicLink(at: symlinkProfile.appendingPathComponent("session.json"), withDestinationURL: poisonTarget)
        try! fm.createSymbolicLink(at: symlinkProfile.appendingPathComponent("running"), withDestinationURL: poisonTarget)

        precondition(OnboardingPersistence.read(in: symlinkProfile) == nil)
        precondition(!OnboardingPersistence.write(status: .completed, in: symlinkProfile))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: leafLink, privateBrowsing: false, isQA: false, isAdditionalWindow: false))
        precondition(!CrashRecovery.begin(in: symlinkProfile))
        expectThrows(QAIsolationError.symlinkRejected(symlinkProfile.appendingPathComponent("session.json").path), "SessionStore refuses symlink") {
            try SessionStore(file: symlinkProfile.appendingPathComponent("session.json")).write(["config": [:], "tabs": []])
        }
        precondition((try? String(contentsOf: poisonTarget)) == "{\"sentinel\":true}")

        // 4. Clean first-run onboarding + session + crash recovery + history on explicit temp root
        let firstRunDir = try! QAIsolationGuard.validatedTemporaryDirectory(
            suiteRoot.appendingPathComponent("first-run-clean", isDirectory: true),
            within: suiteRoot
        )
        try! fm.createDirectory(at: firstRunDir, withIntermediateDirectories: true)
        precondition(!OnboardingPersistence.hasDurableExistingProfile(in: firstRunDir))
        precondition(OnboardingPersistence.shouldShowAutomatically(directory: firstRunDir, privateBrowsing: false, isQA: false, isAdditionalWindow: false))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: firstRunDir, privateBrowsing: true, isQA: false, isAdditionalWindow: false))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: firstRunDir, privateBrowsing: false, isQA: true, isAdditionalWindow: false))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: firstRunDir, privateBrowsing: false, isQA: false, isAdditionalWindow: true))
        precondition(OnboardingPersistence.write(status: .completed, in: firstRunDir))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: firstRunDir, privateBrowsing: false, isQA: false, isAdditionalWindow: false))

        let onboardingAttrs = try! fm.attributesOfItem(atPath: OnboardingPersistence.fileURL(in: firstRunDir).path)
        let onboardingPerms = (onboardingAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition(onboardingPerms == 0o600)

        // Legacy profile without onboarding.json seals automatically to completed
        let legacyDir = try! QAIsolationGuard.validatedTemporaryDirectory(
            suiteRoot.appendingPathComponent("legacy-profile", isDirectory: true),
            within: suiteRoot
        )
        try! fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try! Data("{}".utf8).write(to: legacyDir.appendingPathComponent("session.json"))
        precondition(!OnboardingPersistence.shouldShowAutomatically(directory: legacyDir, privateBrowsing: false, isQA: false, isAdditionalWindow: false))
        precondition(OnboardingPersistence.read(in: legacyDir)?.status == .completed)

        // SessionStore, CrashRecovery, and HistoryStore operate strictly inside firstRunDir
        precondition(!CrashRecovery.begin(in: firstRunDir))
        precondition(fm.fileExists(atPath: firstRunDir.appendingPathComponent("running").path))

        let sessionFile = firstRunDir.appendingPathComponent("session.json")
        let store = SessionStore(file: sessionFile)
        let scrubbed = SessionStore.durableURL("https://user:pass@example.invalid/cb?access_token=abc&keep=1#id_token=xyz")
        precondition(!scrubbed.contains("user") && !scrubbed.contains("pass") && !scrubbed.contains("access_token") && !scrubbed.contains("id_token") && scrubbed.contains("keep=1"))

        try! store.write([
            "config": ["homeUrl": "vertical://newtab"],
            "history": [],
            "downloads": [["id": "d1", "filename": "f.zip", "url": "https://signed.example.invalid/?sig=secret", "errorMessage": "secret", "canRetry": true, "canResume": true]],
        ])
        let sessionAttrs = try! fm.attributesOfItem(atPath: sessionFile.path)
        let sessionPerms = (sessionAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let doc = try! store.read()!
        let dl = (doc["downloads"] as? [[String: Any]])?.first
        precondition(sessionPerms == 0o600 && dl?["url"] == nil && dl?["errorMessage"] == nil && (dl?["canRetry"] as? Bool) == false)

        CrashRecovery.markClean(in: firstRunDir)
        precondition(!fm.fileExists(atPath: firstRunDir.appendingPathComponent("running").path))

        let history = HistoryStore(directory: firstRunDir)
        let sem = DispatchSemaphore(value: 0)
        var initialHistoryCount = -1
        history.query(search: "", limit: 50, offset: 0) { records in
            initialHistoryCount = records.count
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 5)
        precondition(initialHistoryCount == 0)

        print("PASS first-run isolation: explicit temp root, fail-closed before IO, canonical paths, symlink rejection, and clean bootstrap")
    }
}
