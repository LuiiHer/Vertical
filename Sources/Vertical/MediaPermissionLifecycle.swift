import Foundation

/// Owns pending consent until either the requesting presentation or its policy changes.
@MainActor
final class MediaPermissionLifecycle {
    struct Context: Equatable {
        let owner: ObjectIdentifier
        let view: ObjectIdentifier
        let frame: ObjectIdentifier
        let document: UUID
        let window: ObjectIdentifier
        let space: String
        let store: ObjectIdentifier
        let policyKey: String
    }

    private struct Pending {
        let context: Context
        let keys: Set<String>
        let revisions: [String: UUID]
        let cancel: () -> Void
    }

    private var pending: [UUID: Pending] = [:]
    private var revisions: [String: [String: UUID]] = [:]

    func snapshot(at policyKey: String, keys: Set<String>) -> [String: UUID] {
        (revisions[policyKey] ?? [:]).filter { keys.contains($0.key) }
    }

    func begin(_ context: Context, keys: Set<String>, cancel: @escaping () -> Void) -> UUID? {
        guard !pending.values.contains(where: {
            $0.context.view == context.view ||
            ($0.context.policyKey == context.policyKey && !$0.keys.isDisjoint(with: keys))
        }) else { return nil }
        let id = UUID()
        pending[id] = Pending(context: context, keys: keys,
                              revisions: snapshot(at: context.policyKey, keys: keys), cancel: cancel)
        return id
    }

    /// Consuming the entry before calling out also makes an AppKit double completion harmless.
    func resolve(_ id: UUID, current: Context?) -> Bool {
        guard let request = pending.removeValue(forKey: id) else { return false }
        guard request.context == current,
              request.revisions == snapshot(at: request.context.policyKey, keys: request.keys) else {
            request.cancel()
            return false
        }
        return true
    }

    func policyChanged(at policyKey: String, keys: Set<String>) {
        guard !keys.isEmpty else { return }
        for key in keys { revisions[policyKey, default: [:]][key] = UUID() }
        cancelRequests { $0.context.policyKey == policyKey && !$0.keys.isDisjoint(with: keys) }
    }

    func invalidate(where matches: (Context) -> Bool) {
        cancelRequests { matches($0.context) }
    }

    private func cancelRequests(where matches: (Pending) -> Bool) {
        for id in pending.compactMap({ matches($0.value) ? $0.key : nil }) {
            pending.removeValue(forKey: id)?.cancel()
        }
    }
}
