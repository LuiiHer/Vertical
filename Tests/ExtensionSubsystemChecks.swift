import Darwin
import Foundation
import Security
import WebKit

@main
struct ExtensionSubsystemChecks {
    static func expectThrows(_ label: String, _ body: () throws -> Void) {
        do {
            try body()
            preconditionFailure("Expected throw for: \(label)")
        } catch {
            // Expected
        }
    }

    static func frameData(for object: Any) -> Data {
        try! NativeMessagingFraming.encode(object)
    }

    @MainActor
    static func main() async {
        let fm = FileManager.default
        let rawRoot = fm.temporaryDirectory.appendingPathComponent("vertical-ext-checks-\(UUID().uuidString)", isDirectory: true)
        let suiteRoot = try! QAIsolationGuard.validatedTemporaryDirectory(rawRoot)
        try! fm.createDirectory(at: suiteRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: suiteRoot) }

        // 1. ExtensionAdaptationLayer v7: MV3, <head attr>, token placement after optional shims, v6->v7 upgrade, determinism
        let mv3Dir = suiteRoot.appendingPathComponent("mv3-ext", isDirectory: true)
        try! fm.createDirectory(at: mv3Dir, withIntermediateDirectories: true)
        let mv3Manifest = """
        {
          "manifest_version": 3,
          "name": "MV3 Test",
          "version": "1.0.0",
          "permissions": ["declarativeNetRequest", "offscreen", "storage"],
          "optional_host_permissions": ["https://*.example.org/*"],
          "background": { "service_worker": "sw.js" },
          "action": { "default_popup": "popup.html" },
          "web_accessible_resources": [{ "resources": ["overlay/menu.html"], "matches": ["<all_urls>"] }]
        }
        """
        try! mv3Manifest.write(to: mv3Dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let originalWorker = "console.log('worker-body-sentinel');\n"
        // Simulate a v6 worker where DNR and offscreen shims appeared AFTER /* VERTICAL_EXT_COMPAT_END */
        let legacyV6Worker = """
        /* VERTICAL_EXT_COMPAT_START */
        /* Vertical Extension Compatibility Prelude v5 (MIT patterns from driceroland/Search) */
        (function (root) {
          root.__verticalExtCompatVersion = 6;
        })(typeof globalThis !== "undefined" ? globalThis : self);
        /* VERTICAL_EXT_COMPAT_END */
        /* declarativeNetRequest WebKit compatibility shim (MIT License, driceroland/Search cc88ef4a) */
        (function (root) {
          root.__verticalDNRCompatInstalled = true;
        })(typeof globalThis !== "undefined" ? globalThis : self);
        /* chrome.offscreen WebKit compatibility shim */
        (function (root) {
          root.__verticalOffscreenCompatInstalled = true;
        })(typeof globalThis !== "undefined" ? globalThis : self);
        """ + originalWorker
        try! legacyV6Worker.write(to: mv3Dir.appendingPathComponent("sw.js"), atomically: true, encoding: .utf8)
        try! "<!doctype html><html><head data-theme=\"dark\"></head><body>Hi</body></html>".write(
            to: mv3Dir.appendingPathComponent("popup.html"), atomically: true, encoding: .utf8
        )
        let overlayDir = mv3Dir.appendingPathComponent("overlay", isDirectory: true)
        try! fm.createDirectory(at: overlayDir, withIntermediateDirectories: true)
        try! "<!doctype html><html><HEAD lang=\"en\"></HEAD><body>Menu</body></html>".write(
            to: overlayDir.appendingPathComponent("menu.html"), atomically: true, encoding: .utf8
        )

        let fixedToken = "0123456789abcdef0123456789abcdef"
        let mv3Result = try! ExtensionAdaptationLayer.adaptIfNeeded(
            directory: mv3Dir,
            sourceCRXData: Data("fake-crx-bytes".utf8),
            extensionId: "testidmv3",
            channelTokenOverride: fixedToken
        )
        precondition(mv3Result != nil && ExtensionAdaptationLayer.adaptationVersion == 7)
        let adaptedWorker = try! String(contentsOf: mv3Dir.appendingPathComponent("sw.js"), encoding: .utf8)
        // Must have stripped ALL v6 shims before prepending v7 once
        precondition(adaptedWorker.components(separatedBy: "/* declarativeNetRequest WebKit compatibility shim").count - 1 == 1,
                     "no duplicate DNR shim after v6->v7 upgrade")
        precondition(adaptedWorker.components(separatedBy: "/* chrome.offscreen WebKit compatibility shim").count - 1 == 1,
                     "no duplicate offscreen shim after v6->v7 upgrade")
        precondition(adaptedWorker.contains(originalWorker), "original worker code preserved")
        let endIdx = adaptedWorker.range(of: ExtensionAdaptationLayer.endMarker)!.upperBound
        precondition(!adaptedWorker[endIdx...].contains("declarativeNetRequest WebKit compatibility shim"),
                     "endMarker must enclose optional shims")
        let adaptedPopup = try! String(contentsOf: mv3Dir.appendingPathComponent("popup.html"), encoding: .utf8)
        precondition(adaptedPopup.contains("<head data-theme=\"dark\"><script src=\"/vertical-ext-compat.js\"></script>"),
                     "script tag injected inside <head ...> with attributes")
        let adaptedOverlay = try! String(contentsOf: overlayDir.appendingPathComponent("menu.html"), encoding: .utf8)
        precondition(adaptedOverlay.contains("<HEAD lang=\"en\"><script src=\"/vertical-ext-frame-compat.js\"></script>"),
                     "frame compat script injected inside <HEAD ...>")
        let frameJS = try! String(contentsOf: mv3Dir.appendingPathComponent("vertical-ext-frame-compat.js"), encoding: .utf8)
        precondition(!frameJS.contains(fixedToken) && !frameJS.contains("CHANNEL_TOKEN"),
                     "frame compat script stays strictly token-free")

        // Second pass with same override must be byte-for-byte deterministic
        let workerDataPass1 = try! Data(contentsOf: mv3Dir.appendingPathComponent("sw.js"))
        let _ = try! ExtensionAdaptationLayer.adaptIfNeeded(
            directory: mv3Dir,
            sourceCRXData: Data("fake-crx-bytes".utf8),
            extensionId: "testidmv3",
            channelTokenOverride: fixedToken
        )
        let workerDataPass2 = try! Data(contentsOf: mv3Dir.appendingPathComponent("sw.js"))
        precondition(workerDataPass1 == workerDataPass2, "adaptation must be byte-for-byte deterministic")

        // 2. MV2 Adaptation + CRXPackageHelper inspection (optional_host_permissions, browser_action, page_action)
        let mv2Dir = suiteRoot.appendingPathComponent("mv2-ext", isDirectory: true)
        try! fm.createDirectory(at: mv2Dir, withIntermediateDirectories: true)
        let mv2Manifest = """
        {
          "manifest_version": 2,
          "name": "MV2 Test",
          "version": "2.1.0",
          "permissions": ["storage", "https://example.com/*"],
          "optional_host_permissions": ["https://optional.example.net/*"],
          "background": { "scripts": ["bg.js"], "persistent": false },
          "page_action": { "default_popup": "p.html", "default_icon": "p.png" },
          "web_accessible_resources": ["war.html"]
        }
        """
        try! mv2Manifest.write(to: mv2Dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try! "console.log('mv2-bg');".write(to: mv2Dir.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)
        try! "<html><head></head><body>p</body></html>".write(to: mv2Dir.appendingPathComponent("p.html"), atomically: true, encoding: .utf8)
        try! "<html><head></head><body>w</body></html>".write(to: mv2Dir.appendingPathComponent("war.html"), atomically: true, encoding: .utf8)

        let mv2Staged = try! CRXPackageHelper.inspectExtractedDirectory(directory: mv2Dir, extensionId: "mv2id")
        precondition(mv2Staged.manifestVersion == 2)
        precondition(mv2Staged.optionalPermissions.contains("https://optional.example.net/*"),
                     "optional_host_permissions captured in staged optionalPermissions")
        precondition(mv2Staged.icons["default"] == "p.png", "page_action string default_icon captured")

        let mv2Res = try! ExtensionAdaptationLayer.adaptIfNeeded(
            directory: mv2Dir,
            sourceCRXData: Data("mv2-crx".utf8),
            extensionId: "mv2id",
            channelTokenOverride: fixedToken
        )
        precondition(mv2Res != nil)
        precondition(mv2Res!.appliedTransforms.contains("bgscript:bg.js"))
        precondition(mv2Res!.appliedTransforms.contains("page:p.html"))
        precondition(mv2Res!.appliedTransforms.contains("frame:war.html"))
        let mv2Compat = try! String(contentsOf: mv2Dir.appendingPathComponent("vertical-ext-compat.js"), encoding: .utf8)
        precondition(mv2Compat.contains("isBackgroundContext") && mv2Compat.contains("if (isWorker && typeof root.WebSocket"),
                     "WebSocket bridge remains strictly worker-only while background pages get storage/message relays")

        // 3. CRXPackageHelper security rejections
        let badCRX = suiteRoot.appendingPathComponent("bad.crx")
        try! Data("NOPE1234567890123456".utf8).write(to: badCRX)
        expectThrows("invalid CRX magic rejected") {
            _ = try CRXPackageHelper.parseAndValidate(crxData: Data(contentsOf: badCRX), expectedId: nil)
        }

        // 4. NativeMessagingFraming & short-lived NativeMessagingSession stdout EOF drain
        let encoded = frameData(for: ["ping": 42])
        precondition(encoded.count > 4)
        var mut = encoded
        let decoded = try! NativeMessagingFraming.decodeNextFrame(from: &mut) as? [String: Any]
        precondition((decoded?["ping"] as? Int) == 42 && mut.isEmpty)

        var oversized = Data()
        var tooBigLen = UInt32(NativeMessagingFraming.maximumInboundBytes + 1).littleEndian
        oversized.append(Data(bytes: &tooBigLen, count: 4))
        oversized.append(Data("{}".utf8))
        expectThrows("oversized native messaging frame rejected") {
            _ = try NativeMessagingFraming.decodeNextFrame(from: &oversized)
        }

        // Short-lived helper that writes one frame to stdout and exits immediately
        let helperScript = suiteRoot.appendingPathComponent("nm-fast-exit.sh")
        let replyJSON = #"{"status":"fast-ok"}"#
        let sh = """
        #!/bin/sh
        /usr/bin/python3 -c 'import sys, struct; d=b\(replyJSON.debugDescription); sys.stdout.buffer.write(struct.pack("<I", len(d))+d); sys.stdout.buffer.flush()'
        exit 0
        """
        try! sh.write(to: helperScript, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helperScript.path)

        let host = AuthorizedNativeMessagingHost(
            name: "qa.fast.host",
            executableURL: helperScript,
            allowedExtensionIDs: ["qa-ext"],
            requirePublisherCRX3: false,
            callerOrigin: "chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/"
        )
        let wkExt = try! await WKWebExtension(resourceBaseURL: mv3Dir)
        let dummyCtx = WKWebExtensionContext(for: wkExt)
        dummyCtx.uniqueIdentifier = "qa-ctx"
        let session = NativeMessagingSession(host: host, context: dummyCtx, verifiedExtensionID: "qa-ext")
        var receivedStatus: String?
        var terminationCalled = false
        var terminationErr: Error?
        session.onMessage = { msg in
            if let dict = msg as? [String: Any] {
                receivedStatus = dict["status"] as? String
            }
        }
        session.onTermination = { err in
            terminationCalled = true
            terminationErr = err
        }
        try! session.start()
        let deadline = Date().addingTimeInterval(3.0)
        while !terminationCalled && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        precondition(terminationCalled && terminationErr == nil, "fast-exit session finished cleanly (called=\(terminationCalled) err=\(String(describing: terminationErr)))")
        precondition(receivedStatus == "fast-ok", "fast-exit stdout frame was NOT dropped before termination (got=\(String(describing: receivedStatus)))")

        // 5. Apple iCloud Passwords strict official checks & fail-closed rejection
        precondition(!NativeMessagingHostManifestLocator.hasApplePasswordsHostAuthorization(),
                     "test binary must NOT falsely report Apple password manager entitlement")
        expectThrows("unentitled binary must fail closed on resolveAuthorizedApplePasswordManagerHost") {
            _ = try NativeMessagingHostManifestLocator.resolveAuthorizedApplePasswordManagerHost(
                forVerifiedExtensionID: NativeMessagingHostManifestLocator.appleICloudPasswordsExtensionID,
                isPublisherCRX3: true,
                hasSourceSHA256: true,
                manifestKeyBase64: nil
            )
        }
        let sysHelperPath = "/System/Volumes/Preboot/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app/Contents/MacOS/PasswordManagerBrowserExtensionHelper"
        if fm.isExecutableFile(atPath: sysHelperPath) {
            precondition(
                NativeMessagingHostManifestLocator.verifyApplePasswordManagerHelperSignature(
                    at: URL(fileURLWithPath: sysHelperPath)
                ),
                "real Apple PasswordManagerBrowserExtensionHelper passes anchor apple requirement"
            )
        }
        precondition(
            !NativeMessagingHostManifestLocator.verifyApplePasswordManagerHelperSignature(
                at: URL(fileURLWithPath: "/bin/echo")
            ),
            "non-helper executable /bin/echo rejected by Apple helper signature requirement"
        )
        let appleDirs = NativeMessagingHostManifestLocator.systemApplePasswordManagerManifestDirectories()
        precondition(!appleDirs.contains(where: { $0.path.contains("/Users/") }),
                     "Apple password manager search dirs exclude user-writable Library directories")

        // ExtensionCompatibilityEngine fail-closed 403 for com.apple.passwordmanager
        let engine = ExtensionCompatibilityEngine.shared
        let appleID = NativeMessagingHostManifestLocator.appleICloudPasswordsExtensionID
        engine.removeAllState(for: appleID)
        if case .deny(let code, _) = engine.evaluateNativeMessage(
            extensionID: appleID,
            applicationIdentifier: NativeMessagingHostManifestLocator.applePasswordManagerHostName
        ) {
            precondition(code == 403, "expected local 403 for com.apple.passwordmanager")
        } else {
            preconditionFailure("expected .deny(403) for com.apple.passwordmanager")
        }
        engine.removeAllState(for: appleID)

        print("PASS extension subsystem: adaptation v7 (MV3+MV2), determinism, CRX validation, NM EOF drain, Apple Passwords 403 fail-closed")
    }
}
