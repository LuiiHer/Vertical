import Foundation

/// A worker wake may complete after its window, controller or browsing partition has changed.
struct ExtensionFocusReplay: Equatable {
    let controller: ObjectIdentifier
    let window: ObjectIdentifier
    let space: String
    let store: ObjectIdentifier
    let scope: UUID?
    let focusGeneration: UInt64
    let activationGeneration: UInt64

    static func permitsScope(privateBrowsing: Bool, isolated: Bool, spaceStore: UUID?,
                             controllerScope: UUID?, controllerStore: UUID?, sharesStore: Bool) -> Bool {
        guard !privateBrowsing else { return false }
        if isolated {
            guard let spaceStore else { return false }
            return controllerScope == spaceStore && controllerStore == spaceStore
        }
        return controllerScope == nil && sharesStore
    }

    struct Pending {
        private var tickets: [ObjectIdentifier: UUID] = [:]

        mutating func begin(for context: ObjectIdentifier) -> UUID {
            let ticket = UUID()
            tickets[context] = ticket
            return ticket
        }

        mutating func invalidate(_ context: ObjectIdentifier) {
            tickets.removeValue(forKey: context)
        }

        mutating func finish(_ ticket: UUID, for context: ObjectIdentifier) -> Bool {
            guard tickets[context] == ticket else { return false }
            tickets.removeValue(forKey: context)
            return true
        }
    }
}
