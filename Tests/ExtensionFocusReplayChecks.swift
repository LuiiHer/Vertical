import Foundation

@main
struct ExtensionFocusReplayChecks {
    static func main() {
        let objects = (0..<9).map { _ in NSObject() }
        let id = objects.map(ObjectIdentifier.init)
        let scope = UUID()
        let anotherScope = UUID()
        func snapshot(controller: Int = 0, window: Int = 1, space: String = "isolated",
                      store: Int = 2, scopeID: UUID? = nil, key: UInt64 = 1,
                      activation: UInt64 = 1) -> ExtensionFocusReplay {
            ExtensionFocusReplay(controller: id[controller], window: id[window], space: space,
                                store: id[store], scope: scopeID, focusGeneration: key,
                                activationGeneration: activation)
        }
        let isolated = snapshot(scopeID: scope)
        let shared = snapshot(controller: 3, space: "shared", store: 4)
        precondition(isolated == snapshot(scopeID: scope))
        precondition(shared == snapshot(controller: 3, space: "shared", store: 4))
        for stale in [
            shared,
            snapshot(controller: 3, scopeID: scope),
            snapshot(window: 5, scopeID: scope),
            snapshot(space: "other", scopeID: scope),
            snapshot(store: 4, scopeID: scope),
            snapshot(scopeID: anotherScope),
            snapshot(scopeID: scope, key: 3),
            snapshot(scopeID: scope, activation: 3),
            nil
        ] {
            precondition(Optional(isolated) != stale)
        }

        func eligible(privateBrowsing: Bool = false, isolated: Bool = false, spaceStore: UUID? = nil,
                      controllerScope: UUID? = nil, controllerStore: UUID? = nil, sharesStore: Bool = false) -> Bool {
            ExtensionFocusReplay.permitsScope(privateBrowsing: privateBrowsing, isolated: isolated,
                                              spaceStore: spaceStore, controllerScope: controllerScope,
                                              controllerStore: controllerStore, sharesStore: sharesStore)
        }
        precondition(eligible(sharesStore: true))
        precondition(!eligible(privateBrowsing: true, sharesStore: true))
        precondition(!eligible(controllerScope: scope, sharesStore: true))
        precondition(!eligible())
        precondition(eligible(isolated: true, spaceStore: scope, controllerScope: scope, controllerStore: scope))
        precondition(!eligible(isolated: true, controllerScope: scope, controllerStore: scope))
        precondition(!eligible(isolated: true, spaceStore: scope, controllerStore: scope, sharesStore: true))
        precondition(!eligible(isolated: true, spaceStore: scope, controllerScope: anotherScope, controllerStore: scope))
        precondition(!eligible(isolated: true, spaceStore: scope, controllerScope: scope, controllerStore: anotherScope))
        precondition(!eligible(privateBrowsing: true, isolated: true, spaceStore: scope,
                               controllerScope: scope, controllerStore: scope))

        var pending = ExtensionFocusReplay.Pending()
        let superseded = pending.begin(for: id[6])
        let isolatedWake = pending.begin(for: id[6])
        let sharedWake = pending.begin(for: id[7])
        precondition(!pending.finish(superseded, for: id[6]))
        precondition(!pending.finish(isolatedWake, for: id[7]))
        precondition(!pending.finish(isolatedWake, for: id[8]))
        precondition(pending.finish(sharedWake, for: id[7]))
        precondition(pending.finish(isolatedWake, for: id[6]))
        precondition(!pending.finish(isolatedWake, for: id[6]))
        let beforeUnload = pending.begin(for: id[6])
        pending.invalidate(id[6])
        let afterReload = pending.begin(for: id[6])
        precondition(!pending.finish(beforeUnload, for: id[6]))
        precondition(pending.finish(afterReload, for: id[6]))
        print("PASS focus replay: valid shared/isolated, changed owner/window/Space/store/key, missing target, context separation and duplicate completion")
    }
}
