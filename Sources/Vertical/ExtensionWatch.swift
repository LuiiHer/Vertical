import AppKit
import CoreGraphics
import WebKit

/// Adapted under the MIT License from `driceroland/Search`
/// (`Sources/Search/ExtensionWatch.swift`, commit `cc88ef4a4f193b992805524102d5b95a5c0812ce`),
/// Copyright (c) 2026 Office Commun / driceroland.
///
/// Event-driven tab group and system idle monitors for WKWebExtension contexts.
/// Zero timers or observers run unless an extension actively connects a listener port.
@available(macOS 15.4, *)
@MainActor
final class ExtensionEar {
    let extensionID: String
    var worker = false
    let say: ([String: Any]) -> Void
    let hears: () -> Bool
    let close: () -> Void
    var threshold: TimeInterval = 60
    var told = "active"

    init(extensionID: String, say: @escaping ([String: Any]) -> Void, hears: @escaping () -> Bool, close: @escaping () -> Void = {}) {
        self.extensionID = extensionID
        self.say = say
        self.hears = hears
        self.close = close
    }
}

@available(macOS 15.4, *)
@MainActor
final class GroupWatch {
    struct Shape: Hashable {
        let id: String
        let name: String
        let collapsed: Bool
    }

    private let read: () -> Set<Shape>
    private let soon: (@escaping @MainActor () -> Void) -> Void
    private var ears: [ExtensionEar] = []
    private var last: Set<Shape> = []
    private var settling = false

    init(read: @escaping () -> Set<Shape>, soon: @escaping (@escaping @MainActor () -> Void) -> Void) {
        self.read = read
        self.soon = soon
    }

    var isListened: Bool { !ears.isEmpty }

    func add(_ ear: ExtensionEar) {
        ears.removeAll { !$0.hears() }
        guard !ears.contains(where: { $0 === ear }) else { return }
        if ears.isEmpty { last = read() }
        ears.append(ear)
    }

    func remove(_ ear: ExtensionEar) {
        ears.removeAll { $0 === ear }
    }

    func changed() {
        guard !ears.isEmpty, !settling else { return }
        settling = true
        soon { [weak self] in self?.settle() }
    }

    private func settle() {
        settling = false
        ears.removeAll { !$0.hears() }
        guard !ears.isEmpty else { return }
        let now = read()
        guard now != last else { return }
        last = now
        for ear in ears { ear.say(["changed": true]) }
    }
}

@available(macOS 15.4, *)
@MainActor
final class IdleWatch {
    struct Reading {
        var locked: Bool
        var quiet: TimeInterval
    }

    private let read: () -> Reading
    private let after: (TimeInterval, @escaping () -> Void) -> () -> Void
    private let signals: (@escaping () -> Void) -> () -> Void
    private var ears: [ExtensionEar] = []
    private var cancelCheck: (() -> Void)?
    private var stopSignals: (() -> Void)?

    init(read: @escaping () -> Reading,
         after: @escaping (TimeInterval, @escaping () -> Void) -> () -> Void,
         signals: @escaping (@escaping () -> Void) -> () -> Void) {
        self.read = read
        self.after = after
        self.signals = signals
    }

    var isRunning: Bool { cancelCheck != nil || stopSignals != nil }

    nonisolated static func state(_ reading: Reading, threshold: TimeInterval) -> String {
        reading.locked ? "locked" : reading.quiet >= threshold ? "idle" : "active"
    }

    nonisolated static func wait(after state: String, quiet: TimeInterval, threshold: TimeInterval) -> TimeInterval {
        switch state {
        case "active": return max(threshold - quiet, 0) + 1
        case "locked": return 300
        default: return 15
        }
    }

    func add(_ ear: ExtensionEar, threshold: TimeInterval) {
        ear.threshold = threshold
        if !ears.contains(where: { $0 === ear }) { ears.append(ear) }
        if stopSignals == nil { stopSignals = signals { [weak self] in self?.check() } }
        check()
    }

    func remove(_ ear: ExtensionEar) {
        ears.removeAll { $0 === ear }
        if ears.isEmpty { stop() }
    }

    private func stop() {
        cancelCheck?()
        cancelCheck = nil
        stopSignals?()
        stopSignals = nil
    }

    func check() {
        cancelCheck?()
        cancelCheck = nil
        ears.removeAll { !$0.hears() }
        guard !ears.isEmpty else { stop(); return }
        let reading = read()
        var next = TimeInterval.infinity
        for ear in ears {
            let state = Self.state(reading, threshold: ear.threshold)
            if state != ear.told {
                ear.told = state
                ear.say(["state": state])
            }
            next = min(next, Self.wait(after: state, quiet: reading.quiet, threshold: ear.threshold))
        }
        cancelCheck = after(next) { [weak self] in self?.check() }
    }
}

@available(macOS 15.4, *)
@MainActor
enum ExtensionWatch {
    static let groupsPort = "com.vertical.webkit.groups"
    static let idlePort = "com.vertical.webkit.idle"

    private static var activePorts: [ObjectIdentifier: ExtensionEar] = [:]
    private static var screenLocked = false

    static var groupShapeProvider: (() -> Set<GroupWatch.Shape>)?

    static let groups = GroupWatch(
        read: { groupShapeProvider?() ?? [] },
        soon: { block in DispatchQueue.main.async { block() } }
    )

    static let idle = IdleWatch(
        read: {
            let quiet = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            return IdleWatch.Reading(locked: screenLocked, quiet: max(0, quiet))
        },
        after: { delay, block in
            let item = DispatchWorkItem(block: block)
            DispatchQueue.main.asyncAfter(deadline: .now() + min(delay, 3600), execute: item)
            return { item.cancel() }
        },
        signals: { onChange in
            let center = DistributedNotificationCenter.default()
            let t1 = center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    screenLocked = true
                    onChange()
                }
            }
            let t2 = center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    screenLocked = false
                    onChange()
                }
            }
            return {
                center.removeObserver(t1)
                center.removeObserver(t2)
            }
        }
    )

    static func currentIdleState(threshold: TimeInterval) -> String {
        let quiet = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        return IdleWatch.state(.init(locked: screenLocked, quiet: max(0, quiet)), threshold: max(15, threshold))
    }

    static func notifyGroupsChanged() {
        groups.changed()
    }

    static func workerGone(of extensionID: String) {
        for (key, ear) in activePorts where ear.extensionID == extensionID {
            activePorts[key] = nil
            groups.remove(ear)
            idle.remove(ear)
            ear.close()
        }
    }

    static func connect(_ port: WKWebExtension.MessagePort, from context: WKWebExtensionContext) throws {
        let id = context.uniqueIdentifier
        let isGroups = port.applicationIdentifier == groupsPort
        let isIdle = port.applicationIdentifier == idlePort
        guard isGroups || isIdle else { return }

        var open = true
        let ear = ExtensionEar(
            extensionID: id,
            say: { payload in
                guard open, context.isLoaded else { return }
                port.sendMessage(payload, completionHandler: nil)
            },
            hears: { open && context.isLoaded },
            close: {
                open = false
                port.disconnect()
            }
        )
        let key = ObjectIdentifier(port)
        activePorts[key] = ear

        port.disconnectHandler = { _ in
            MainActor.assumeIsolated {
                open = false
                activePorts[key] = nil
                groups.remove(ear)
                idle.remove(ear)
            }
        }
        port.messageHandler = { message, _ in
            MainActor.assumeIsolated {
                guard open, context.isLoaded, let body = message as? [String: Any] else { return }
                if body["hello"] != nil {
                    port.sendMessage(["listening": true], completionHandler: nil)
                }
                if isGroups {
                    groups.add(ear)
                } else if isIdle {
                    let threshold = (body["threshold"] as? TimeInterval) ?? 60
                    idle.add(ear, threshold: max(15, threshold))
                }
            }
        }
    }
}
