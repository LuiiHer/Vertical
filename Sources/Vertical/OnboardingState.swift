import Foundation

/// Version-independent atomic persistence for first-run onboarding eligibility.
/// Never auto-shows on existing profiles (even legacy profiles lacking `onboarding.json`),
/// private windows, QA windows, or additional windows.
enum OnboardingStatus: String, Codable {
    case completed
    case skipped
    case interrupted
}

struct OnboardingRecord: Codable, Equatable {
    var status: OnboardingStatus
    var updatedAt: TimeInterval
}

enum OnboardingPersistence {
    private static let fileName = "onboarding.json"

    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    static func read(in directory: URL) -> OnboardingRecord? {
        let url = fileURL(in: directory)
        guard (try? QAIsolationGuard.rejectSymlink(at: directory)) != nil,
              (try? QAIsolationGuard.rejectSymlink(at: url)) != nil,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OnboardingRecord.self, from: data)
    }

    @discardableResult
    static func write(status: OnboardingStatus, in directory: URL) -> Bool {
        let fm = FileManager.default
        let url = fileURL(in: directory)
        let record = OnboardingRecord(status: status, updatedAt: Date().timeIntervalSince1970)
        do {
            try QAIsolationGuard.rejectSymlink(at: directory)
            try QAIsolationGuard.rejectSymlink(at: url)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(record)
            try QAIsolationGuard.writeRestrictedAtomic(data: data, to: url)
            return true
        } catch {
            return false
        }
    }

    /// Detects any durable evidence of an existing profile BEFORE startup writes defaults.
    static func hasDurableExistingProfile(in directory: URL) -> Bool {
        guard (try? QAIsolationGuard.rejectSymlink(at: directory)) != nil else {
            return true
        }
        let fm = FileManager.default
        let markers = ["session.json", "session.recovery.json", "extensions.json", "running"]
        for name in markers {
            let markerURL = directory.appendingPathComponent(name)
            if (try? QAIsolationGuard.rejectSymlink(at: markerURL)) == nil {
                return true
            }
            if fm.fileExists(atPath: markerURL.path) {
                return true
            }
        }
        let extDir = directory.appendingPathComponent("Extensions", isDirectory: true)
        if (try? QAIsolationGuard.rejectSymlink(at: extDir)) == nil {
            return true
        }
        if let contents = try? fm.contentsOfDirectory(atPath: extDir.path),
           contents.contains(where: { !$0.hasPrefix(".") }) {
            return true
        }
        return false
    }

    /// Evaluates whether automatic first-run onboarding should appear, and seals existing
    /// legacy profiles atomically so they never see automatic onboarding on upgrade.
    static func shouldShowAutomatically(
        directory: URL?,
        privateBrowsing: Bool,
        isQA: Bool,
        isAdditionalWindow: Bool
    ) -> Bool {
        guard !privateBrowsing, !isQA, !isAdditionalWindow, let directory else {
            return false
        }
        guard (try? QAIsolationGuard.rejectSymlink(at: directory)) != nil else {
            return false
        }
        if read(in: directory) != nil {
            return false
        }
        if hasDurableExistingProfile(in: directory) {
            _ = write(status: .completed, in: directory)
            return false
        }
        return true
    }
}
