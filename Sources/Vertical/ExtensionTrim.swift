import AppKit
import Darwin

/// Releases dirty freed malloc pages back to macOS after WebKit compiles
/// extension declarativeNetRequest rulesets in-process.
/// Adapted from driceroland/Search (`Trim.swift`, MIT License, pinned at
/// commit `cc88ef4a4f193b992805524102d5b95a5c0812ce`).
enum ExtensionTrim {
    private static let margin: UInt64 = 64 << 20
    private static let teardownMargin: UInt64 = 16 << 20
    nonisolated(unsafe) private static var after: UInt64 = 0
    nonisolated(unsafe) private static var started = false
    nonisolated(unsafe) private static var teardownWork: DispatchWorkItem?
    private static let queue = DispatchQueue(label: "com.vertical.extension.trim", qos: .utility)

    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: nil
        ) { _ in look() }
    }

    static func rulesBuilt() {
        queue.asyncAfter(deadline: .now() + 2) { lookNow() }
    }

    static func scheduleTrimAfterTeardown() {
        queue.async {
            teardownWork?.cancel()
            let work = DispatchWorkItem { lookNow(marginBytes: teardownMargin) }
            teardownWork = work
            queue.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
    }

    static func trimNowIfNeeded() {
        lookNow(marginBytes: teardownMargin)
    }

    private static func look() { queue.async { lookNow() } }

    private static func lookNow(marginBytes: UInt64 = margin) {
        let current = footprint()
        if current < after {
            after = current
            return
        }
        guard current > after + marginBytes else { return }
        malloc_zone_pressure_relief(nil, 0)
        after = footprint()
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
