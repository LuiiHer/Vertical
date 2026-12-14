import Foundation

@main
struct MediaPermissionLifecycleChecks {
    @MainActor
    static func main() {
        let identities = (0..<12).map { _ in NSObject() }
        let ids = identities.map(ObjectIdentifier.init)
        let document = UUID()
        let origin = "https://localhost"
        func context(owner: Int = 0, view: Int = 1, frame: Int = 2, doc: UUID? = nil,
                     window: Int = 3, space: String = "shared", store: Int = 4,
                     policy: String? = nil) -> MediaPermissionLifecycle.Context {
            .init(owner: ids[owner], view: ids[view], frame: ids[frame], document: doc ?? document,
                  window: ids[window], space: space, store: ids[store], policyKey: policy ?? origin)
        }

        let lifecycle = MediaPermissionLifecycle()
        let initial = context()
        let deviations: [(String, MediaPermissionLifecycle.Context?)] = [
            ("same-origin navigation", context(doc: UUID())),
            ("cross-origin navigation", context(doc: UUID(), policy: "https://127.0.0.1")),
            ("different main frame", context(frame: 6)),
            ("replacement view", context(view: 7)),
            ("handoff to another owner", context(owner: 8)),
            ("handoff to another window", context(window: 9)),
            ("change between shared Spaces", context(space: "other-shared")),
            ("store replacement", context(store: 10)),
            ("closed view", nil),
        ]
        for (label, current) in deviations {
            var denials = 0
            let ticket = lifecycle.begin(initial, keys: ["camera"]) { denials += 1 }!
            precondition(!lifecycle.resolve(ticket, current: current), label)
            precondition(!lifecycle.resolve(ticket, current: initial) && denials == 1, label)
        }

        var denied = 0
        let combined = lifecycle.begin(initial, keys: ["camera", "microphone"]) { denied += 1 }!
        let otherWindow = context(owner: 8, view: 7, frame: 6, window: 9)
        precondition(lifecycle.begin(otherWindow, keys: ["microphone"], cancel: {}) == nil)
        precondition(lifecycle.begin(otherWindow, keys: ["camera"], cancel: {}) == nil)
        let isolated = context(owner: 8, view: 7, frame: 6, window: 9, space: "isolated",
                               store: 10, policy: "space:synthetic|https://localhost")
        let isolatedTicket = lifecycle.begin(isolated, keys: ["camera"], cancel: {})!
        let privateLifecycle = MediaPermissionLifecycle()
        let privateTicket = privateLifecycle.begin(initial, keys: ["camera"], cancel: {})!
        let revision = lifecycle.snapshot(at: origin, keys: ["camera"])
        lifecycle.policyChanged(at: origin, keys: ["camera"])
        lifecycle.policyChanged(at: origin, keys: ["camera"])
        precondition(lifecycle.snapshot(at: origin, keys: ["camera"]) != revision)
        precondition(denied == 1 && !lifecycle.resolve(combined, current: initial))
        precondition(lifecycle.resolve(isolatedTicket, current: isolated))
        precondition(privateLifecycle.resolve(privateTicket, current: initial))

        let camera = lifecycle.begin(initial, keys: ["camera"]) { denied += 1 }!
        let microphone = lifecycle.begin(otherWindow, keys: ["microphone"]) { denied += 1 }!
        lifecycle.policyChanged(at: origin, keys: ["microphone"])
        precondition(!lifecycle.resolve(microphone, current: otherWindow) && denied == 2)
        precondition(lifecycle.resolve(camera, current: initial))
        precondition(!lifecycle.resolve(camera, current: initial) && denied == 2)

        let closing = lifecycle.begin(initial, keys: ["camera"]) { denied += 1 }!
        lifecycle.invalidate { $0.window == initial.window }
        lifecycle.invalidate { $0.view == initial.view }
        precondition(!lifecycle.resolve(closing, current: initial) && denied == 3)
        print("PASS media lifecycle: nine identity changes, revocation, policy revisions, concurrency and one-shot approval")
    }
}
