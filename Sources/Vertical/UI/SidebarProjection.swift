import Foundation

struct SidebarProjection: Equatable {
    private(set) var pinnedAtRoot: [TabModel] = []
    private(set) var openAtRoot: [TabModel] = []
    private(set) var foldersByParent: [String?: [SidebarGroup]] = [:]
    private(set) var groupedTabs: [String: [TabModel]] = [:]
    private(set) var loadedFavoriteURLs: Set<String> = []
    private(set) var activeFavoriteURL: String?
    private(set) var activeFolderIDs: Set<String> = []
    private(set) var hasOpenTabs = false

    init(tabs: [TabModel], groups: [SidebarGroup], favorites: [TabModel],
         spaceID: String, activeTabID: String) {
        var foldersByID: [String: SidebarGroup] = [:]
        for folder in groups {
            // The original ancestor lookup takes the first matching folder.
            if foldersByID[folder.id] == nil { foldersByID[folder.id] = folder }
            foldersByParent[folder.parentID, default: []].append(folder)
        }

        let slashes = CharacterSet(charactersIn: "/")
        var activeTab: TabModel?
        var openByGroup: [String: [TabModel]] = [:]
        for tab in tabs {
            if activeTab == nil && tab.id == activeTabID { activeTab = tab }
            guard tab.spaceId == spaceID else { continue }
            if !tab.isDiscarded {
                loadedFavoriteURLs.insert(tab.favoriteUrl ?? tab.url.trimmingCharacters(in: slashes))
            }
            guard tab.favoriteUrl == nil else { continue }
            if !tab.isPinned { hasOpenTabs = true }
            if let groupID = tab.groupID, foldersByID[groupID] != nil {
                if tab.isPinned {
                    groupedTabs[groupID, default: []].append(tab)
                } else {
                    openByGroup[groupID, default: []].append(tab)
                }
            } else if tab.isPinned {
                pinnedAtRoot.append(tab)
            } else {
                openAtRoot.append(tab)
            }
        }
        for (groupID, openTabs) in openByGroup {
            groupedTabs[groupID, default: []].append(contentsOf: openTabs)
        }

        if let tab = activeTab {
            if let alias = tab.favoriteUrl {
                activeFavoriteURL = alias
            } else {
                let normalized = tab.url.trimmingCharacters(in: slashes)
                if favorites.contains(where: { $0.url.trimmingCharacters(in: slashes) == normalized }) {
                    activeFavoriteURL = tab.url
                }
            }
        }

        var nextID: String? = activeTab?.groupID ?? ""
        while let id = nextID, let folder = foldersByID[id], activeFolderIDs.insert(id).inserted {
            nextID = folder.parentID
        }
    }
}
