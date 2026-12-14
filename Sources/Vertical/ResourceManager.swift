import Foundation
import AppKit

@MainActor
final class ResourceManager {
    static let shared = ResourceManager()

    enum PressureState: String {
        case normal
        case warning
        case critical
    }

    private(set) var pressureState: PressureState = .normal
    private(set) var trimCount: Int = 0
    private(set) var lastTrimDate: Date?

    private var memorySource: DispatchSourceMemoryPressure?
    private let minTrimInterval: TimeInterval = 10.0
    private var trimHandlers: [ObjectIdentifier: (Bool) -> Void] = [:]

    private init() {}

    func start(for owner: AnyObject, onTrim: @escaping (Bool) -> Void) {
        trimHandlers[ObjectIdentifier(owner)] = onTrim
        guard memorySource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.critical) {
                self.handlePressure(.critical)
            } else if flags.contains(.warning) {
                self.handlePressure(.warning)
            } else if flags.contains(.normal) {
                self.handlePressure(.normal)
            }
        }
        source.resume()
        memorySource = source
    }

    func stop(for owner: AnyObject) {
        trimHandlers.removeValue(forKey: ObjectIdentifier(owner))
    }

    func handlePressure(_ level: PressureState, forceForQA: Bool = false) {
        pressureState = level
        guard level != .normal else { return }
        let now = Date()
        if !forceForQA, let last = lastTrimDate, now.timeIntervalSince(last) < minTrimInterval {
            return
        }
        lastTrimDate = now
        trimCount += 1
        let isCritical = (level == .critical)
        LocalFaviconHelper.shared.trimToSoftLimit(maxEntries: isCritical ? 32 : 80)
        for trim in Array(trimHandlers.values) { trim(isCritical) }
        ExtensionTrim.scheduleTrimAfterTeardown()
    }

    static func currentHostFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }
}
