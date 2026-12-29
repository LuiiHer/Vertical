import AppKit
import WebKit

let application = NSApplication.shared
#if VERTICAL_ISOLATED_BUILD || VERTICAL_UBO_QA
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-onboarding-suite") {
    MainActor.assumeIsolated {
        let probe = OnboardingAndImportQA()
        application.delegate = probe
        application.setActivationPolicy(.prohibited)
        application.run()
        exit(probe.status)
    }
}
#endif
#if VERTICAL_UBO_QA
if #available(macOS 15.4, *), let idx = CommandLine.arguments.firstIndex(of: "--qa-mem-ab"),
   CommandLine.arguments.count > idx + 1 {
    MainActor.assumeIsolated {
        let probe = MemABQA(mode: CommandLine.arguments[idx + 1])
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-first-run-ubol") {
    MainActor.assumeIsolated {
        let probe = FirstRunUBOLQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-mem-audit") {
    MainActor.assumeIsolated {
        let probe = MemAuditQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-search-ext-port") {
    MainActor.assumeIsolated {
        let probe = SearchExtensionPortQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-stock-ubol-search") {
    MainActor.assumeIsolated {
        let probe = StockUBOLSearchQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-ubol-memory") {
    MainActor.assumeIsolated {
        let probe = UBOLMemoryQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-ubol-real") {
    MainActor.assumeIsolated {
        let probe = RealUBOLSafariQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-mv3-dnr-probe") {
    MainActor.assumeIsolated {
        let probe = MV3DNRProbeQA()
        application.delegate = probe
        application.setActivationPolicy(.regular)
        application.run()
        exit(probe.status)
    }
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-ubo-fixture") {
    MainActor.assumeIsolated {
        let lab = UBlockCompatibilityQA()
        application.delegate = lab
        application.setActivationPolicy(.regular)
        application.run()
        exit(lab.status)
    }
}
#endif
#if VERTICAL_ISOLATED_BUILD
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-bw-real-sites") {
    let qaDelegate = BitwardenRealSiteQA()
    application.delegate = qaDelegate
    application.setActivationPolicy(.regular)
    application.run()
    exit(0)
}
if #available(macOS 15.4, *), CommandLine.arguments.contains("--qa-bw-synthetic-e2e") {
    let qaDelegate = BitwardenSyntheticE2EQA()
    application.delegate = qaDelegate
    application.setActivationPolicy(.regular)
    application.run()
    exit(0)
}
if #available(macOS 15.4, *),
   CommandLine.arguments.contains("--qa-shield-youtube") || CommandLine.arguments.contains("--qa-youtube-real") || CommandLine.arguments.contains("--qa-shield-rust") {
    let qaDelegate = ShieldSyntheticQA()
    application.delegate = qaDelegate
    let offscreen = CommandLine.arguments.contains("--qa-offscreen")
    application.setActivationPolicy(offscreen ? .prohibited : .regular)
    application.run()
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--qa-sparkle-ux"),
   CommandLine.arguments.count > idx + 1 {
    MainActor.assumeIsolated {
        let mode = CommandLine.arguments[idx + 1]
        let extra = Array(CommandLine.arguments.dropFirst(idx + 2))
        let qaDelegate = SparkleUXQA(mode: mode, args: extra)
        application.delegate = qaDelegate
        application.setActivationPolicy(.accessory)
        application.run()
        exit(qaDelegate.status)
    }
}
if let markerPath = Bundle.main.object(forInfoDictionaryKey: "VerticalQASparkleRelaunchMarker") as? String,
   !markerPath.isEmpty {
    MainActor.assumeIsolated {
        let fm = FileManager.default
        if let root = BrowserProfile.current.root,
           let tempBase = try? QAIsolationGuard.canonicalTemporaryBase(),
           let validMarker = try? QAIsolationGuard.validatedTemporaryDirectory(
               URL(fileURLWithPath: markerPath).deletingLastPathComponent(),
               within: tempBase
           ) {
            let markerURL = validMarker.appendingPathComponent(URL(fileURLWithPath: markerPath).lastPathComponent)
            let sessionPreserved = BrowserProfile.current.sessionFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.contains("preserved-across-relaunch") ?? false
            let info = Bundle.main.infoDictionary ?? [:]
            let payload: [String: Any] = [
                "shortVersion": info["CFBundleShortVersionString"] as? String ?? "",
                "buildVersion": info["CFBundleVersion"] as? String ?? "",
                "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
                "profileRoot": root.path,
                "sessionPreserved": sessionPreserved,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                try? fm.createDirectory(at: validMarker, withIntermediateDirectories: true)
                try? data.write(to: markerURL)
            }
        }
        exit(0)
    }
}
#endif
let controller = VerticalController()
application.delegate = controller
#if VERTICAL_ISOLATED_BUILD
let qaOffscreen = CommandLine.arguments.contains("--qa-render-lab") || CommandLine.arguments.contains("--qa-appkit-equiv") || CommandLine.arguments.contains("--qa-offscreen")
application.setActivationPolicy(qaOffscreen ? .prohibited : .regular)
#else
application.setActivationPolicy(.regular)
#endif
application.run()
