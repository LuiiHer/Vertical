import Foundation

@main
enum SidebarProjectionChecks {
    static func main() {
        let groups = [
            group("root"), group("child", "root"), group("leaf", "child"),
            group("orphan", "missing"), group("a", "b"), group("b", "a"),
            group("self", "self"), group(""), group("child", "missing")
        ]
        let groupIDs: [String?] = [nil, "root", "child", "leaf", "orphan", "a", "b", "self", "", "deleted"]
        let favorites = [TabModel(id: "favorite", url: "https://site.test/path", title: "", spaceId: "A")]
        var checks = 0
        for size in [0, 1, 50, 200] {
            let original = (0..<size).map { i in
                var tab = TabModel(id: "\(i)", url: "https://site.test/path/", title: "Tab \(i)",
                                   spaceId: i % 3 == 0 ? "B" : "A", isPinned: i % 2 == 0,
                                   isDiscarded: i % 5 == 0, favoriteUrl: i % 7 == 1 ? "/alias/" : nil)
                tab.groupID = groupIDs[i % groupIDs.count]
                return tab
            }
            var edited = Array(original.reversed())
            if !edited.isEmpty {
                edited[0].title = "Changed"
                edited[0].isDiscarded.toggle()
                edited[0].isPinned.toggle()
                edited[0].spaceId = edited[0].spaceId == "A" ? "B" : "A"
                edited[0].groupID = "leaf"
                edited[0].badge = TabBadge(count: 42)
                edited[0].hasAudioPlaying = true
                edited[0].isMuted = true
                edited[0].isLoading = true
                if let duplicate = original.last { edited.append(duplicate) }
            }
            for tabs in [original, edited] {
                for space in ["A", "B", "absent"] {
                    for activeID in ["missing"] + tabs.map(\.id) {
                        verify(tabs, groups, favorites, space, activeID)
                        checks += 1
                    }
                }
            }
        }
        print("Sidebar projection: \(checks) equivalent cases")
        verifyFavoriteGridMetrics()
    }

    static func verifyFavoriteGridMetrics() {
        // 4-column hover layout (e.g. 2x4 favorites): exact 54px tiles and 8px horizontal margins.
        let hover4 = FavoriteGridMetrics.hoverWidth(for: 4)
        precondition(hover4 == 256)
        let grid4 = FavoriteGridMetrics(width: hover4, compact: false, requestedColumns: 4, hoverLayout: true)
        precondition(grid4.columns == 4)
        precondition(grid4.tileWidth == 54)
        precondition(grid4.gridWidth == 240)
        precondition((hover4 - grid4.gridWidth) / 2 == FavoriteGridMetrics.inset)

        // Pre-layout compact clip (84px) and mid-animation clip (180px) must NOT shrink hoverViewport.
        let preLayout = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 8, onRight: false,
            windowBoundsInClip: CGRect(x: -8, y: 0, width: 1280, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 84, height: 700),
            contentWidth: 1280
        )
        precondition(preLayout == nil)

        let midAnimation = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 0, onRight: false,
            windowBoundsInClip: CGRect(x: 0, y: 0, width: 1280, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 180, height: 700),
            contentWidth: 1280
        )
        precondition(midAnimation == nil)

        // Full expanded clip (left and right rails, with and without floating inset) uses full rail width.
        let fullLeft = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 8, onRight: false,
            windowBoundsInClip: CGRect(x: -8, y: 0, width: 1280, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 256, height: 700),
            contentWidth: 1280
        )
        precondition(fullLeft == nil)

        let fullRight = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 8, onRight: true,
            windowBoundsInClip: CGRect(x: -1016, y: 0, width: 1280, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 256, height: 700),
            contentWidth: 1280
        )
        precondition(fullRight == nil)

        // Genuinely narrow window clips symmetrically with positive width.
        let narrow = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 0, onRight: false,
            windowBoundsInClip: CGRect(x: 0, y: 0, width: 200, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 200, height: 700),
            contentWidth: 200
        )
        precondition(narrow == CGRect(x: 56, y: 0, width: 144, height: 0))
        // Negative halfWidth in genuinely narrow clip is rejected cleanly (never produces a 1-column negative CGRect).
        let negativeHalf = FavoriteGridMetrics.resolvedHoverViewport(
            railWidth: 256, edgeInset: 0, onRight: false,
            windowBoundsInClip: CGRect(x: 0, y: 0, width: 100, height: 840),
            clipBounds: CGRect(x: 0, y: 0, width: 84, height: 700),
            contentWidth: 100
        )
        precondition(negativeHalf == nil)

        // Expanded pinned mode (260px) also preserves 4 columns at 54px tile width.
        let expanded4 = FavoriteGridMetrics(width: FavoriteGridMetrics.maximumHoverWidth, compact: false, requestedColumns: 4, hoverLayout: false)
        precondition(expanded4.columns == 4 && expanded4.tileWidth == 54 && expanded4.gridWidth == 240)
        print("Favorite grid metrics: expansion viewport checks passed")
    }

    static func group(_ id: String, _ parent: String? = nil) -> SidebarGroup {
        SidebarGroup(id: id, name: id, kind: "group", parentID: parent, isCollapsed: false)
    }

    static func verify(_ tabs: [TabModel], _ groups: [SidebarGroup], _ favorites: [TabModel],
                       _ space: String, _ activeID: String) {
        let next = SidebarProjection(tabs: tabs, groups: groups, favorites: favorites,
                                     spaceID: space, activeTabID: activeID)
        let pinned = tabs.filter { $0.spaceId == space && $0.isPinned && $0.favoriteUrl == nil }
        let open = tabs.filter { $0.spaceId == space && !$0.isPinned && $0.favoriteUrl == nil }
        let atRoot: (TabModel) -> Bool = { tab in
            guard let id = tab.groupID else { return true }
            return !groups.contains { $0.id == id }
        }
        precondition(next.pinnedAtRoot == pinned.filter(atRoot))
        precondition(next.openAtRoot == open.filter(atRoot))
        precondition(next.hasOpenTabs == !open.isEmpty)
        let grouped = Dictionary(grouping: (pinned + open).filter { $0.groupID != nil }, by: { $0.groupID! })
        for group in groups {
            precondition(next.groupedTabs[group.id] == grouped[group.id])
        }
        precondition(next.foldersByParent == Dictionary(grouping: groups, by: \.parentID))
        let active = tabs.first { $0.id == activeID }
        precondition(next.activeFolderIDs == Set(groups.folderPath(to: active?.groupID ?? "").map(\.id)))
        let slashes = CharacterSet(charactersIn: "/")
        let loaded = tabs.filter { $0.spaceId == space && !$0.isDiscarded }
            .map { $0.favoriteUrl ?? $0.url.trimmingCharacters(in: slashes) }
        precondition(next.loadedFavoriteURLs == Set(loaded))
        let activeFavorite = active.flatMap { tab -> String? in
            if let favorite = tab.favoriteUrl { return favorite }
            let norm = tab.url.trimmingCharacters(in: slashes)
            return favorites.contains { $0.url.trimmingCharacters(in: slashes) == norm } ? tab.url : nil
        }
        precondition(next.activeFavoriteURL == activeFavorite)
    }
}
