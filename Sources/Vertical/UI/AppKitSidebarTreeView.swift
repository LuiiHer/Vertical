import AppKit
import SwiftUI

enum SidebarRendererConfig {
#if VERTICAL_ISOLATED_BUILD
    static let appkitOutline: Bool = {
        if CommandLine.arguments.contains("--qa-appkit-outline") { return true }
        if CommandLine.arguments.contains("--qa-render-lab") || CommandLine.arguments.contains("--qa-plain-sidebar") { return false }
        return !UserDefaults.standard.bool(forKey: "VerticalDisableAppKitSidebar")
    }()
    static let appkitFavorites = appkitOutline && !CommandLine.arguments.contains("--qa-appkit-no-favorites")
    static let appkitSpaces = appkitOutline && !CommandLine.arguments.contains("--qa-appkit-no-spaces")
    static let appkitSpaceHeader = appkitOutline && !CommandLine.arguments.contains("--qa-appkit-no-space-header")
#else
    // Local rollback kill-switch: `defaults write com.vertical.webkit VerticalDisableAppKitSidebar -bool true`
    static let appkitOutline = !UserDefaults.standard.bool(forKey: "VerticalDisableAppKitSidebar")
    static let appkitFavorites = appkitOutline
    static let appkitSpaces = appkitOutline
    static let appkitSpaceHeader = appkitOutline
#endif
}

struct AppKitSidebarOutlineCallbacks {
    var onSelectTab: (String) -> Void
    var onCloseTab: (String) -> Void
    var onPinTab: (String) -> Void
    var onNewTab: () -> Void
    var onClearTabs: () -> Void
    var onDuplicate: (String) -> Void
    var onRenameTab: (String) -> Void
    var onAutoGroupTabs: () -> Void
    var onOpenTabArchive: () -> Void
    var onPreview: (String, Bool) -> Void
    var onSaveFavorite: (String) -> Void
    var onToggleMute: (String) -> Void
    var onMoveToGroup: (String, String?) -> Void
    var onMoveToSpace: (String, String) -> Void
    var onToggleGroup: (String) -> Void
    var onCreateGroup: (String, String?) -> String?
    var onRenameGroup: (String, String) -> Void
    var onDeleteGroup: (String) -> Void
    var onCopyGroupLinks: (String) -> Void
    var onMoveGroup: (String, String?) -> Void
    var onSetGroupColor: (String, String?) -> Void
    var onDropTab: (SidebarTabDrag, SidebarDrop) -> Bool
    var onRequestHoverPreview: (String, CGRect) -> Void
    var onCancelHoverPreview: (String) -> Void
    var onTogglePinnedExpanded: () -> Void
    var onBeginRenaming: (SidebarGroup) -> Void
    var onFinishRenaming: (String, String, Bool) -> Void
    var onSidebarDragChanged: (String?, CGPoint) -> Void
    var onSidebarDragEnded: (String) -> Void
    var onSidebarDragCancelled: () -> Void
    var onSidebarDropZoneUpdate: (SidebarDropZoneID?, TabDropEdge) -> Void
    var onSidebarFolderDragChanged: (String?, CGPoint) -> Void
    var onSidebarFolderDragEnded: (SidebarGroup, CGPoint) -> Void
}

struct AppKitSidebarSnapshot {
    let spaceID: String
    let spaceTransitionDirection: Int
    let palette: ChromePalette
    let isCompact: Bool
    let isFloatingRail: Bool
    let compactDensity: Bool
    let titleWidth: CGFloat?
    let railIconSize: CGFloat
    let rowHeight: CGFloat
    let rowGap: CGFloat
    let containerWidth: CGFloat
    let privateBrowsing: Bool
    let isSplit: Bool
    let usesSiteBadgeColor: Bool
    let faviconBackground: ClosedRange<Double>?
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let highContrast: Bool
    let pinnedExpanded: Bool
    let newTabTooltip: String
    let activeTabID: String
    let tabDragWindowID: UUID
    let spaces: [SpaceModel]
    let groups: [SidebarGroup]
    let projection: SidebarProjection
    let editingFolderID: String?
    let editingFolderText: String
    let activeDropZone: SidebarDropZoneID?
    let activeTabEdge: TabDropEdge
    let draggingTabID: String?
    let draggingFolderID: String?
    let scrollViewFrameInSidebar: CGRect

    func isContentEqual(to other: Self) -> Bool {
        activeTabID == other.activeTabID
            && projection.activeFolderIDs == other.projection.activeFolderIDs
            && isStructuralEqual(to: other)
    }

    static func titleFontReduction(for titleWidth: CGFloat?) -> CGFloat {
        guard let tw = titleWidth else { return 0 }
        let minimum = FavoriteGridMetrics.hoverWidth(for: 2)
        return min(1, max(0, (minimum + 40 - tw) / 40))
    }

    func isStructuralEqual(to other: Self) -> Bool {
        spaceID == other.spaceID
            && palette == other.palette
            && isCompact == other.isCompact
            && isFloatingRail == other.isFloatingRail
            && compactDensity == other.compactDensity
            && abs(Self.titleFontReduction(for: titleWidth) - Self.titleFontReduction(for: other.titleWidth)) < 0.001
            && railIconSize == other.railIconSize
            && rowHeight == other.rowHeight
            && rowGap == other.rowGap
            && abs(containerWidth - other.containerWidth) < 0.1
            && privateBrowsing == other.privateBrowsing
            && isSplit == other.isSplit
            && usesSiteBadgeColor == other.usesSiteBadgeColor
            && faviconBackground == other.faviconBackground
            && reduceMotion == other.reduceMotion
            && reduceTransparency == other.reduceTransparency
            && highContrast == other.highContrast
            && pinnedExpanded == other.pinnedExpanded
            && editingFolderID == other.editingFolderID
            && (editingFolderID == nil || editingFolderText == other.editingFolderText)
            && activeDropZone == other.activeDropZone
            && (activeDropZone == nil || activeTabEdge == other.activeTabEdge)
            && draggingTabID == other.draggingTabID
            && draggingFolderID == other.draggingFolderID
            && groups == other.groups
            && projection.pinnedAtRoot == other.projection.pinnedAtRoot
            && projection.openAtRoot == other.projection.openAtRoot
            && projection.foldersByParent == other.projection.foldersByParent
            && projection.groupedTabs == other.projection.groupedTabs
            && projection.hasOpenTabs == other.projection.hasOpenTabs
    }
}

struct AppKitSidebarTreeRepresentable: NSViewRepresentable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot.isContentEqual(to: rhs.snapshot)
            && lhs.snapshot.scrollViewFrameInSidebar == rhs.snapshot.scrollViewFrameInSidebar
    }

    let snapshot: AppKitSidebarSnapshot
    let callbacks: AppKitSidebarOutlineCallbacks
    let scrollViewFrameProvider: () -> CGRect
    let bindDropHitTester: (@escaping (CGPoint, String, Bool) -> (SidebarDropZoneID, TabDropEdge)?) -> Void

    func makeNSView(context: Context) -> AppKitSidebarTreeNSView {
        let view = AppKitSidebarTreeNSView(snapshot: snapshot, callbacks: callbacks, scrollViewFrameProvider: scrollViewFrameProvider)
        bindDropHitTester { [weak view] pointInSidebar, draggedID, isFolderDrag in
            view?.hitTestDropZone(atSidebarPoint: pointInSidebar, draggedID: draggedID, isFolderDrag: isFolderDrag)
        }
        return view
    }

    func updateNSView(_ nsView: AppKitSidebarTreeNSView, context: Context) {
        nsView.apply(snapshot: snapshot, callbacks: callbacks, scrollViewFrameProvider: scrollViewFrameProvider)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppKitSidebarTreeNSView, context: Context) -> CGSize? {
        let width = snapshot.containerWidth > 1 ? snapshot.containerWidth : (proposal.width ?? 1)
        let height = nsView.preferredContentHeight(forWidth: width)
        return CGSize(width: width, height: height)
    }
}

// MARK: - Helpers & Layout

func nsCGColor(_ color: Color) -> CGColor {
    let nsc = NSColor(color)
    return nsc.usingColorSpace(.sRGB)?.cgColor ?? nsc.cgColor
}

func pathTimingFunction() -> CAMediaTimingFunction {
    CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
}

func swiftUISpringAnimation(keyPath: String, response: Double, dampingFraction: Double, from: Any?, to: Any?) -> CASpringAnimation {
    let anim = CASpringAnimation(keyPath: keyPath)
    anim.mass = 1.0
    let omega = 2.0 * Double.pi / max(0.05, response)
    anim.stiffness = omega * omega
    anim.damping = 2.0 * dampingFraction * omega
    anim.fromValue = from
    anim.toValue = to
    anim.duration = anim.settlingDuration
    return anim
}

func centeredScaleTransform(_ scale: CGFloat, in size: CGSize) -> CATransform3D {
    guard abs(scale - 1.0) > 0.0001 else { return CATransform3DIdentity }
    let cx = size.width / 2
    let cy = size.height / 2
    var t = CATransform3DMakeTranslation(cx, cy, 0)
    t = CATransform3DScale(t, scale, scale, 1)
    t = CATransform3DTranslate(t, -cx, -cy, 0)
    return t
}

func sidebarRowSurfaceRect(rowFrame: CGRect, indent: CGFloat, isCompact: Bool, isFloatingRail: Bool) -> CGRect {
    let hPad: CGFloat = isFloatingRail ? (isCompact ? 15 : 7) : (isCompact ? 13 : 0)
    let vPad: CGFloat = isCompact ? 3 : 0
    return CGRect(
        x: indent + hPad,
        y: rowFrame.minY + vPad,
        width: max(0, rowFrame.width - indent - hPad * 2),
        height: max(0, rowFrame.height - vPad * 2)
    )
}

enum SidebarSymbolCache {
    struct CGKey: Hashable {
        let name: String
        let sizeTenths: Int
        let weightRaw: CGFloat
        let r: Int
        let g: Int
        let b: Int
        let a: Int
    }

    struct SymKey: Hashable {
        let name: String
        let sizeTenths: Int
        let weightRaw: CGFloat
    }

    private static var cgCache: [CGKey: CGImage] = [:]
    private static var tintedFavCache: [String: CGImage] = [:]
    private static var symbolCache: [SymKey: NSImage] = [:]

    static func symbolImage(name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
        let key = SymKey(name: name, sizeTenths: Int((pointSize * 10).rounded()), weightRaw: weight.rawValue)
        if let cached = symbolCache[key] { return cached }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let styled = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)) ?? base
        symbolCache[key] = styled
        return styled
    }

    static func tintedSymbolCGImage(name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor) -> CGImage? {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let key = CGKey(
            name: name,
            sizeTenths: Int((pointSize * 10).rounded()),
            weightRaw: weight.rawValue,
            r: Int((srgb.redComponent * 255).rounded()),
            g: Int((srgb.greenComponent * 255).rounded()),
            b: Int((srgb.blueComponent * 255).rounded()),
            a: Int((srgb.alphaComponent * 255).rounded())
        )
        if let cached = cgCache[key] { return cached }
        guard let styled = symbolImage(name: name, pointSize: pointSize, weight: weight) else { return nil }
        let sz = styled.size
        guard sz.width > 0, sz.height > 0 else { return nil }
        let scale: CGFloat = 2
        let pw = max(1, Int(ceil(sz.width * scale)))
        let ph = max(1, Int(ceil(sz.height * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)
        var proposed = NSRect(origin: .zero, size: sz)
        if let mask = styled.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
            let drawRect = CGRect(origin: .zero, size: sz)
            ctx.clip(to: drawRect, mask: mask)
            ctx.setFillColor(srgb.cgColor)
            ctx.fill(drawRect)
        }
        guard let out = ctx.makeImage() else { return nil }
        if cgCache.count > 64 { cgCache.removeAll(keepingCapacity: true) }
        cgCache[key] = out
        return out
    }

    static func tintedBitmapCGImage(key: String, source: NSImage, lightGlyph: Bool) -> Any {
        let cacheKey = "\(key)|\(lightGlyph ? "L" : "D")"
        if let cached = tintedFavCache[cacheKey] { return cached }
        let sz = source.size
        guard sz.width > 0, sz.height > 0 else { return source }
        let scale: CGFloat = 2
        let pw = max(1, Int(ceil(sz.width * scale)))
        let ph = max(1, Int(ceil(sz.height * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let mask = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return source
        }
        ctx.scaleBy(x: scale, y: scale)
        let drawRect = CGRect(origin: .zero, size: sz)
        ctx.clip(to: drawRect, mask: mask)
        ctx.setFillColor(lightGlyph ? NSColor.white.cgColor : NSColor.black.cgColor)
        ctx.fill(drawRect)
        guard let out = ctx.makeImage() else { return source }
        if tintedFavCache.count > 128 { tintedFavCache.removeAll(keepingCapacity: true) }
        tintedFavCache[cacheKey] = out
        return out
    }
}

private enum SidebarTreeRowKind {
    case pinnedHeader(count: Int, expanded: Bool)
    case openHeader(hasOpenTabs: Bool, extraTopPad: CGFloat)
    case newTab
    case folder(folder: SidebarGroup, depth: Int, selected: Bool, indent: CGFloat, closedTint: NSColor?)
    case tab(tab: TabModel, depth: Int, indent: CGFloat, isActive: Bool)
    case openEnd
}

private struct SidebarTreeRowLayout {
    let id: String
    let frame: CGRect
    let kind: SidebarTreeRowKind
    let ancestorFolderIDs: [String]
}

private struct SidebarFolderBackdropSpec {
    let folderID: String
    let frame: CGRect
    let color: NSColor
    let cornerRadius: CGFloat
    let alpha: CGFloat
    let depth: Int
}

private struct SidebarTreeComputedLayout {
    let width: CGFloat
    let totalHeight: CGFloat
    let rows: [SidebarTreeRowLayout]
    let backdrops: [SidebarFolderBackdropSpec]
    let folderCollapsedState: [String: Bool]

    static func build(for s: AppKitSidebarSnapshot, width: CGFloat) -> SidebarTreeComputedLayout {
        let effectiveW = max(1, width)
        let rowH = s.rowHeight
        let gap = s.rowGap
        var curY: CGFloat = 0
        var rows: [SidebarTreeRowLayout] = []
        var backdrops: [SidebarFolderBackdropSpec] = []
        var collapsedMap: [String: Bool] = [:]
        let baseAlpha: Double = s.highContrast ? 0.17 : 0.13

        func appendRow(id: String, height: CGFloat, kind: SidebarTreeRowKind, ancestors: [String]) {
            rows.append(SidebarTreeRowLayout(
                id: id,
                frame: CGRect(x: 0, y: curY, width: effectiveW, height: height),
                kind: kind,
                ancestorFolderIDs: ancestors
            ))
            curY += height + gap
        }

        // 1. Pinned section
        if !s.projection.pinnedAtRoot.isEmpty || s.activeDropZone == .pinnedSection {
            if !s.isCompact {
                appendRow(
                    id: "hdr:pinned",
                    height: 21,
                    kind: .pinnedHeader(count: s.projection.pinnedAtRoot.count, expanded: s.pinnedExpanded),
                    ancestors: []
                )
            }
            if s.pinnedExpanded || s.isCompact {
                for tab in s.projection.pinnedAtRoot {
                    appendRow(
                        id: "tab:\(tab.id)",
                        height: rowH,
                        kind: .tab(tab: tab, depth: 0, indent: 0, isActive: s.activeTabID == tab.id),
                        ancestors: []
                    )
                }
            }
        }

        // 2. Open Tabs Header
        if !s.isCompact {
            let extraTop: CGFloat = s.projection.pinnedAtRoot.isEmpty ? 0 : 8
            let headerH: CGFloat = extraTop + 26 + 3
            appendRow(
                id: "hdr:open",
                height: headerH,
                kind: .openHeader(hasOpenTabs: s.projection.hasOpenTabs, extraTopPad: extraTop),
                ancestors: []
            )
        }

        // 3. New Tab button
        let newTabBtnH: CGFloat = s.compactDensity ? 28 : 32
        let newTabBottomPad: CGFloat = s.isCompact ? 0 : 4
        appendRow(id: "btn:newTab", height: newTabBtnH, kind: .newTab, ancestors: [])
        curY += newTabBottomPad

        // 4. Folders tree (depth 0..N)
        func emitFolder(_ folder: SidebarGroup, depth: Int, hasTintedAncestor: Bool, ancestors: [String]) {
            collapsedMap[folder.id] = folder.isCollapsed
            let childFolders = s.projection.foldersByParent[folder.id] ?? []
            let folderTabs = s.projection.groupedTabs[folder.id] ?? []
            let hasChildren = !childFolders.isEmpty || !folderTabs.isEmpty
            let isExpanded = !folder.isCollapsed
            let folderSwiftColor = folder.color.flatMap { Color(hex: $0) }
            let folderNSColor = folderSwiftColor.map { NSColor($0) }
            let containerIndent: CGFloat = s.isCompact ? 0 : CGFloat(min(depth, 6)) * 12
            let childIndent: CGFloat = (!s.isCompact && depth < 6) ? CGFloat(min(depth + 1, 6)) * 12 : containerIndent

            let startY = curY
            let closedTint: NSColor? = (folder.isCollapsed && folderNSColor != nil)
                ? folderNSColor!.withAlphaComponent(s.palette.dark ? 0.10 : 0.08)
                : nil

            appendRow(
                id: "folder:\(folder.id)",
                height: rowH,
                kind: .folder(
                    folder: folder,
                    depth: depth,
                    selected: s.projection.activeFolderIDs.contains(folder.id),
                    indent: containerIndent,
                    closedTint: closedTint
                ),
                ancestors: ancestors
            )

            let expandedAlpha: Double = hasTintedAncestor ? min(baseAlpha, 0.07) : baseAlpha
            let nextTinted = hasTintedAncestor || (isExpanded && folderSwiftColor != nil)
            let childAncestors = ancestors + [folder.id]

            if isExpanded && hasChildren {
                for child in childFolders {
                    emitFolder(child, depth: depth + 1, hasTintedAncestor: nextTinted, ancestors: childAncestors)
                }
                for tab in folderTabs {
                    appendRow(
                        id: "tab:\(tab.id)",
                        height: rowH,
                        kind: .tab(tab: tab, depth: depth + 1, indent: childIndent, isActive: s.activeTabID == tab.id),
                        ancestors: childAncestors
                    )
                }
            }

            let endY = max(startY + rowH, curY - gap)
            if isExpanded, let folderNSColor {
                let rect = sidebarRowSurfaceRect(
                    rowFrame: CGRect(x: 0, y: startY, width: effectiveW, height: endY - startY),
                    indent: containerIndent,
                    isCompact: s.isCompact,
                    isFloatingRail: s.isFloatingRail
                )
                backdrops.append(SidebarFolderBackdropSpec(
                    folderID: folder.id,
                    frame: rect,
                    color: folderNSColor,
                    cornerRadius: s.isCompact ? 7.5 : 8,
                    alpha: CGFloat(expandedAlpha),
                    depth: depth
                ))
            }
        }

        for rootFolder in (s.projection.foldersByParent[nil] ?? []) {
            emitFolder(rootFolder, depth: 0, hasTintedAncestor: false, ancestors: [])
        }

        // 5. Open root tabs
        for tab in s.projection.openAtRoot {
            appendRow(
                id: "tab:\(tab.id)",
                height: rowH,
                kind: .tab(tab: tab, depth: 0, indent: 0, isActive: s.activeTabID == tab.id),
                ancestors: []
            )
        }

        // 6. Open end drop zone
        appendRow(id: "drop:openEnd", height: 36, kind: .openEnd, ancestors: [])

        let totalH = max(1, curY - gap)
        return SidebarTreeComputedLayout(
            width: effectiveW,
            totalHeight: totalH,
            rows: rows,
            backdrops: backdrops.sorted { $0.depth < $1.depth },
            folderCollapsedState: collapsedMap
        )
    }
}

// MARK: - Folder Icon CALayer View (reuses FolderBackShape + FolderFrontShape + FolderGlassPalette)

private final class FolderIconLayerView: NSView {
    override var isFlipped: Bool { true }

    private let backFillLayer = CAShapeLayer()
    private let backCavityLayer = CAShapeLayer()
    private let backStrokeLayer = CAShapeLayer()
    private let frontBaseGradLayer = CAGradientLayer()
    private let frontBaseMask = CAShapeLayer()
    private let frontTintGradLayer = CAGradientLayer()
    private let frontTintMask = CAShapeLayer()
    private let frontStrokeLayer = CAShapeLayer()
    private let highlightStrokeLayer = CAShapeLayer()
    private let highlightGradLayer = CAGradientLayer()

    private var currentIsOpen: Bool?
    private var currentPaletteKey: FolderGlassPalette.Key?
    private var cachedPalette: FolderGlassPalette?
    private var currentSize: CGFloat = 13

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }
        root.isGeometryFlipped = true
        root.masksToBounds = false

        [backFillLayer, backCavityLayer, backStrokeLayer, frontBaseGradLayer, frontTintGradLayer, frontStrokeLayer, highlightGradLayer].forEach {
            root.addSublayer($0)
        }
        backStrokeLayer.fillColor = nil
        backStrokeLayer.lineCap = .round
        backStrokeLayer.lineJoin = .round
        frontStrokeLayer.fillColor = nil
        frontStrokeLayer.lineCap = .round
        frontStrokeLayer.lineJoin = .round
        frontBaseGradLayer.startPoint = CGPoint(x: 0.5, y: 0)
        frontBaseGradLayer.endPoint = CGPoint(x: 0.5, y: 1)
        frontBaseGradLayer.mask = frontBaseMask
        frontTintGradLayer.startPoint = CGPoint(x: 0, y: 0)
        frontTintGradLayer.endPoint = CGPoint(x: 1, y: 1)
        frontTintGradLayer.mask = frontTintMask
        highlightGradLayer.startPoint = CGPoint(x: 0.5, y: 0)
        highlightGradLayer.endPoint = CGPoint(x: 0.5, y: 0.55)
        highlightStrokeLayer.fillColor = nil
        highlightStrokeLayer.lineCap = .round
        highlightStrokeLayer.lineJoin = .round
        highlightGradLayer.mask = highlightStrokeLayer
    }

    required init?(coder: NSCoder) { nil }

    func configure(isOpen: Bool, folderColor: Color?, palette: ChromePalette, size: CGFloat, highContrast: Bool, reduceMotion: Bool) {
        let w = size * 1.22
        let h = size
        currentSize = size
        let boundsRect = CGRect(x: 0, y: 0, width: w, height: h)
        let strokeWidth = max(1.05, size * 0.088)

        let key = FolderGlassPalette.Key(
            folderHex: folderColor?.toHex(),
            spaceHex: palette.chrome.toHex(),
            dark: palette.dark,
            highContrast: highContrast
        )
        let glassPalette: FolderGlassPalette
        if key == currentPaletteKey, let cached = cachedPalette {
            glassPalette = cached
        } else {
            glassPalette = FolderGlassPalette.resolve(
                folderColor: folderColor,
                spaceBackground: palette.chrome,
                dark: palette.dark,
                highContrast: highContrast
            )
            currentPaletteKey = key
            cachedPalette = glassPalette
        }

        let sizeChanged = bounds.size != boundsRect.size
        if sizeChanged {
            frame.size = boundsRect.size
        }

        let openChanged = currentIsOpen != nil && currentIsOpen != isOpen
        let wasOpen = currentIsOpen ?? isOpen
        currentIsOpen = isOpen

        let backPath = FolderBackShape().path(in: boundsRect).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        [backFillLayer, backCavityLayer, backStrokeLayer, frontBaseGradLayer, frontBaseMask, frontTintGradLayer, frontTintMask, frontStrokeLayer, highlightGradLayer].forEach {
            $0.frame = boundsRect
        }
        highlightStrokeLayer.frame = boundsRect.insetBy(dx: strokeWidth * 0.45, dy: strokeWidth * 0.45)

        backFillLayer.path = backPath
        backFillLayer.fillColor = nsCGColor(glassPalette.backFill)
        backCavityLayer.path = backPath
        backCavityLayer.fillColor = nsCGColor(glassPalette.backCavityTint)
        backCavityLayer.opacity = Float(isOpen ? 1.0 : 0.45)
        backStrokeLayer.path = backPath
        backStrokeLayer.strokeColor = nsCGColor(glassPalette.backStroke)
        backStrokeLayer.lineWidth = strokeWidth * 0.90

        frontBaseGradLayer.colors = [nsCGColor(glassPalette.frontBaseTop), nsCGColor(glassPalette.frontBaseBottom)]
        frontTintGradLayer.colors = [nsCGColor(glassPalette.frontTintTop), nsCGColor(glassPalette.frontTintBottom)]
        frontStrokeLayer.strokeColor = nsCGColor(glassPalette.frontStroke)
        frontStrokeLayer.lineWidth = strokeWidth
        highlightGradLayer.colors = [nsCGColor(glassPalette.highlightTop), CGColor.clear]
        highlightStrokeLayer.strokeColor = NSColor.white.cgColor
        highlightStrokeLayer.lineWidth = max(0.5, strokeWidth * 0.48)

        let targetFront = FolderFrontShape(openProgress: isOpen ? 1 : 0).path(in: boundsRect).cgPath
        let targetHL = FolderFrontShape(openProgress: isOpen ? 1 : 0).path(in: highlightStrokeLayer.bounds).cgPath
        frontBaseMask.path = targetFront
        frontTintMask.path = targetFront
        frontStrokeLayer.path = targetFront
        highlightStrokeLayer.path = targetHL
        CATransaction.commit()

        if openChanged && !reduceMotion {
            let startVal: CGFloat = wasOpen ? 1 : 0
            let endVal: CGFloat = isOpen ? 1 : 0
            let steps = 8
            var frontPaths: [CGPath] = []
            var hlPaths: [CGPath] = []
            frontPaths.reserveCapacity(steps + 1)
            hlPaths.reserveCapacity(steps + 1)
            for idx in 0...steps {
                let p = startVal + (endVal - startVal) * (CGFloat(idx) / CGFloat(steps))
                frontPaths.append(FolderFrontShape(openProgress: p).path(in: boundsRect).cgPath)
                hlPaths.append(FolderFrontShape(openProgress: p).path(in: highlightStrokeLayer.bounds).cgPath)
            }
            let anim = CAKeyframeAnimation(keyPath: "path")
            anim.values = frontPaths
            anim.duration = 0.22
            anim.timingFunction = pathTimingFunction()
            frontBaseMask.add(anim, forKey: "flap")
            frontTintMask.add(anim, forKey: "flap")
            frontStrokeLayer.add(anim, forKey: "flap")

            let hlAnim = CAKeyframeAnimation(keyPath: "path")
            hlAnim.values = hlPaths
            hlAnim.duration = 0.22
            hlAnim.timingFunction = pathTimingFunction()
            highlightStrokeLayer.add(hlAnim, forKey: "flap")
        }
    }
}

// MARK: - Favicon & Badge Subviews

func appKitSidebarPoint(fromWindowPoint winPt: NSPoint, view: NSView, scrollViewFrameInSidebar: CGRect) -> CGPoint {
    if let scrollView = view.enclosingScrollView {
        let topLeftLocal = scrollView.isFlipped ? scrollView.bounds.origin : CGPoint(x: scrollView.bounds.minX, y: scrollView.bounds.maxY)
        let scrollTopLeftWin = scrollView.convert(topLeftLocal, to: nil)
        let relX = winPt.x - scrollTopLeftWin.x
        let relY = scrollTopLeftWin.y - winPt.y
        return CGPoint(x: scrollViewFrameInSidebar.minX + relX, y: scrollViewFrameInSidebar.minY + relY)
    }
    return view.convert(winPt, from: nil)
}

final class SidebarFaviconLayerView: NSView {
    override var isFlipped: Bool { true }

    private let imageLayer = CALayer()
    private let fallbackShapeLayer = CAShapeLayer()
    private var spinner: NSProgressIndicator?

    private var lastFaviconString: String?
    private var lastURL: String = ""
    private var lastSize: CGFloat = 16
    private var lastDiscarded: Bool = false
    private var lastDark: Bool = false
    private var lastLoading: Bool = false
    private var lastBackgrounds: ClosedRange<Double>?
    private var classified: (key: String, glyph: AdaptiveFavicon)?
    private var classifyTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }
        root.isGeometryFlipped = true
        imageLayer.contentsGravity = .resizeAspect
        fallbackShapeLayer.fillColor = nil
        fallbackShapeLayer.lineCap = .round
        fallbackShapeLayer.lineJoin = .round
        root.addSublayer(imageLayer)
        root.addSublayer(fallbackShapeLayer)
    }

    required init?(coder: NSCoder) { nil }

    func configure(favicon: String?, url: String, size: CGFloat, fallbackSize: CGFloat? = nil, isDiscarded: Bool, isLoading: Bool, palette: ChromePalette, backgrounds: ClosedRange<Double>?, reduceMotion: Bool) {
        let spinActive = isLoading && url != "vertical://newtab"
        let bgChanged = (backgrounds != lastBackgrounds)
        let appearanceKeyChanged = (favicon != lastFaviconString || url != lastURL || abs(size - lastSize) > 0.1 || isLoading != lastLoading || palette.dark != lastDark || bgChanged)
        let discardedChanged = isDiscarded != lastDiscarded

        lastFaviconString = favicon
        lastURL = url
        lastSize = size
        lastDiscarded = isDiscarded
        lastDark = palette.dark
        lastLoading = isLoading
        lastBackgrounds = backgrounds

        let centerRect = CGRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)

        if spinActive {
            imageLayer.isHidden = true
            fallbackShapeLayer.isHidden = true
            if spinner == nil {
                let s = NSProgressIndicator(frame: CGRect(x: 4, y: 4, width: 16, height: 16))
                s.style = .spinning
                s.controlSize = .small
                s.isDisplayedWhenStopped = false
                addSubview(s)
                spinner = s
            }
            spinner?.frame = CGRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
            spinner?.isHidden = false
            spinner?.startAnimation(nil)
            return
        } else {
            spinner?.stopAnimation(nil)
            spinner?.isHidden = true
        }

        if appearanceKeyChanged {
            LocalFaviconHelper.trimImageCache()
            var resolved: (key: String, image: NSImage)?
            if let favicon, let direct = LocalFaviconHelper.renderableImage(for: favicon) {
                resolved = (favicon, direct)
            } else if let alt = LocalFaviconHelper.bundledIcon(for: URL(string: url)?.host ?? ""), alt != favicon,
                      let img = LocalFaviconHelper.renderableImage(for: alt) {
                resolved = (alt, img)
            }

            if let backgrounds, let key = resolved?.key, classified?.key != key {
                classifyTask?.cancel()
                classifyTask = Task { @MainActor [weak self] in
                    let glyph = await AdaptiveFavicon.classify(key)
                    guard !Task.isCancelled, let self, self.lastURL == url else { return }
                    self.classified = (key, glyph)
                    self.applyResolvedImage(resolved, size: size, palette: palette, backgrounds: backgrounds)
                }
            } else if resolved == nil || backgrounds == nil {
                classifyTask?.cancel()
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.frame = centerRect
            fallbackShapeLayer.frame = centerRect

            if url == "vertical://newtab" {
                imageLayer.isHidden = true
                fallbackShapeLayer.isHidden = false
                fallbackShapeLayer.path = NewTabFaviconShape().path(in: CGRect(origin: .zero, size: centerRect.size)).cgPath
                fallbackShapeLayer.strokeColor = NSColor(palette.secondary).cgColor
                fallbackShapeLayer.lineWidth = size / 12
            } else {
                fallbackShapeLayer.isHidden = true
                imageLayer.isHidden = false
                applyResolvedImage(resolved, size: fallbackSize ?? size, palette: palette, backgrounds: backgrounds)
            }
            CATransaction.commit()
        }

        if discardedChanged || appearanceKeyChanged {
            let targetOpacity: Float = isDiscarded ? 0.45 : 1.0
            let targetTransform = isDiscarded ? CATransform3DMakeScale(0.94, 0.94, 1) : CATransform3DIdentity
            if discardedChanged && !reduceMotion {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.22)
                CATransaction.setAnimationTimingFunction(pathTimingFunction())
                imageLayer.opacity = targetOpacity
                imageLayer.transform = targetTransform
                fallbackShapeLayer.opacity = targetOpacity
                fallbackShapeLayer.transform = targetTransform
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                imageLayer.opacity = targetOpacity
                imageLayer.transform = targetTransform
                fallbackShapeLayer.opacity = targetOpacity
                fallbackShapeLayer.transform = targetTransform
                CATransaction.commit()
            }
        }
    }

    private func applyResolvedImage(_ resolved: (key: String, image: NSImage)?, size: CGFloat, palette: ChromePalette, backgrounds: ClosedRange<Double>?) {
        if let resolved {
            let glyph: AdaptiveFavicon = {
                if let backgrounds, let classified, classified.key == resolved.key {
                    return AdaptiveFavicon.tint(classified.glyph, backgrounds: backgrounds)
                }
                return .original
            }()
            if glyph == .original {
                imageLayer.contents = resolved.image.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? resolved.image
            } else {
                imageLayer.contents = SidebarSymbolCache.tintedBitmapCGImage(
                    key: resolved.key,
                    source: resolved.image,
                    lightGlyph: glyph == .lightGlyph
                )
            }
        } else {
            let symbolName = lastURL == "vertical://settings" ? "gearshape" : "globe"
            if let cg = SidebarSymbolCache.tintedSymbolCGImage(
                name: symbolName,
                pointSize: size,
                weight: .regular,
                color: NSColor(palette.secondary)
            ) {
                imageLayer.contents = cg
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        classifyTask?.cancel()
        classifyTask = nil
        spinner?.stopAnimation(nil)
        spinner?.isHidden = true
    }
}

final class SidebarBadgeLayerView: NSView {
    override var isFlipped: Bool { true }

    private let bgLayer = CALayer()
    private let labelField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.addSublayer(bgLayer)
        labelField.isEditable = false
        labelField.isSelectable = false
        labelField.isBordered = false
        labelField.drawsBackground = false
        labelField.alignment = .center
        labelField.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        addSubview(labelField)
    }

    required init?(coder: NSCoder) { nil }

    func configure(badge: TabBadge?, url: String, palette: ChromePalette, usesSiteBadgeColor: Bool) -> CGSize {
        guard let badge else {
            isHidden = true
            return .zero
        }
        let siteColor: NSColor? = {
            guard usesSiteBadgeColor else { return nil }
            switch URL(string: url)?.host?.lowercased() {
            case "youtube.com", "www.youtube.com", "m.youtube.com":
                return NSColor(srgbRed: 0.74, green: 0, blue: 0, alpha: 1)
            default:
                return NSColor(palette.accent)
            }
        }()

        if badge.isDot {
            isHidden = false
            labelField.isHidden = true
            let size = CGSize(width: 7, height: 7)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bgLayer.frame = CGRect(origin: .zero, size: size)
            bgLayer.cornerRadius = 3.5
            let badgeCanvasColor = palette.isPureSurface ? nsCGColor(palette.canvas) : NSColor.windowBackgroundColor.cgColor
            if let siteColor {
                bgLayer.backgroundColor = siteColor.cgColor
                bgLayer.borderColor = badgeCanvasColor
                bgLayer.borderWidth = 1.5
            } else {
                bgLayer.backgroundColor = (palette.dark ? NSColor.white : NSColor.black).withAlphaComponent(0.86).cgColor
                bgLayer.borderColor = (palette.dark ? NSColor.white : NSColor.black).withAlphaComponent(0.28).cgColor
                bgLayer.borderWidth = 1.0
            }
            CATransaction.commit()
            return size
        } else if let count = badge.count, count > 0 {
            isHidden = false
            labelField.isHidden = false
            labelField.stringValue = badge.displayLabel
            let textSize = labelField.sizeThatFits(NSSize(width: 60, height: 18))
            let totalW = ceil(textSize.width) + 8
            let totalH = ceil(textSize.height) + 2
            labelField.frame = CGRect(x: 4, y: 1, width: ceil(textSize.width), height: ceil(textSize.height))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bgLayer.frame = CGRect(x: 0, y: 0, width: totalW, height: totalH)
            bgLayer.cornerRadius = totalH / 2
            let badgeCanvasColor = palette.isPureSurface ? nsCGColor(palette.canvas) : NSColor.windowBackgroundColor.cgColor
            if let siteColor {
                bgLayer.backgroundColor = siteColor.cgColor
                bgLayer.borderColor = badgeCanvasColor
                bgLayer.borderWidth = 1.25
                labelField.textColor = .white
            } else {
                bgLayer.backgroundColor = badgeCanvasColor
                bgLayer.borderColor = (palette.isPureSurface ? NSColor(palette.text) : NSColor.labelColor).withAlphaComponent(0.24).cgColor
                bgLayer.borderWidth = 1.0
                labelField.textColor = palette.isPureSurface ? NSColor(palette.text) : .labelColor
            }
            CATransaction.commit()
            return CGSize(width: totalW, height: totalH)
        } else {
            isHidden = true
            return .zero
        }
    }
}

// MARK: - Shared Hover Surface & Selection Pill

private final class SidebarSelectionPillView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    private let fillLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = false
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) { nil }

    func updateAppearance(palette: ChromePalette, cornerRadius: CGFloat, isFloatingRail: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        fillLayer.cornerRadius = cornerRadius
        fillLayer.cornerCurve = .continuous
        fillLayer.backgroundColor = nsCGColor(palette.selection)
        fillLayer.borderColor = nsCGColor(palette.selectionBorder)
        fillLayer.borderWidth = 1.0
        fillLayer.shadowColor = NSColor.black.cgColor
        fillLayer.shadowOpacity = isFloatingRail ? 0.12 : 0.15
        fillLayer.shadowRadius = isFloatingRail ? 1.5 : 3.0
        fillLayer.shadowOffset = CGSize(width: 0, height: isFloatingRail ? 1 : 2)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        CATransaction.commit()
    }

    func animateFrame(to target: CGRect, animated: Bool, duration: CFTimeInterval = 0.16) {
        if animated {
            let startFrame = layer?.presentation()?.frame ?? frame
            if startFrame != target {
                frame = startFrame
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = duration
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().frame = target
                }
            } else {
                frame = target
            }
        } else {
            layer?.removeAllAnimations()
            frame = target
        }
    }
}

private final class SidebarHoverGlassView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var glassView: NSView?
    private let fallbackLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.autoresizingMask = [.width, .height]
            addSubview(g)
            glassView = g
        }
        fallbackLayer.cornerCurve = .continuous
        layer?.addSublayer(fallbackLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        glassView?.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackLayer.frame = bounds
        CATransaction.commit()
    }

    func update(frame targetFrame: CGRect, cornerRadius: CGFloat, palette: ChromePalette, reduceTransparency: Bool, isActive: Bool, reduceMotion: Bool = false) {
        let wasHidden = isHidden
        isHidden = false
        if !wasHidden && !reduceMotion && frame != targetFrame && frame != .zero {
            let startFrame = layer?.presentation()?.frame ?? frame
            frame = startFrame
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().frame = targetFrame
            }
        } else {
            frame = targetFrame
            if wasHidden && !reduceMotion {
                alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().alphaValue = 1
                }
            } else {
                alphaValue = 1
            }
        }
        let useGlass = !reduceTransparency && !palette.isPureSurface && glassView != nil
        glassView?.isHidden = !useGlass
        if let glassView {
            glassView.frame = bounds
            glassView.layer?.cornerRadius = cornerRadius
            glassView.layer?.masksToBounds = true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackLayer.frame = bounds
        fallbackLayer.cornerRadius = cornerRadius
        if useGlass {
            fallbackLayer.backgroundColor = isActive ? nsCGColor(palette.selection.opacity(0.45)) : NSColor.clear.cgColor
            fallbackLayer.borderColor = isActive
                ? nsCGColor(palette.selectionBorder)
                : NSColor.white.withAlphaComponent(palette.dark ? 0.24 : 0.65).cgColor
            fallbackLayer.borderWidth = isActive ? 1.0 : 0.75
            fallbackLayer.shadowOpacity = 0
        } else if palette.isPureSurface {
            fallbackLayer.backgroundColor = nsCGColor(isActive ? palette.selection : palette.control)
            fallbackLayer.borderColor = nsCGColor(isActive ? palette.selectionBorder : palette.border)
            fallbackLayer.borderWidth = isActive ? 1.0 : 0.75
            fallbackLayer.shadowOpacity = 0
        } else {
            let fill: Color = isActive
                ? palette.selection
                : (reduceTransparency ? palette.control : (palette.dark ? Color.white.opacity(0.11) : Color.white.opacity(0.72)))
            fallbackLayer.backgroundColor = nsCGColor(fill)
            fallbackLayer.borderColor = isActive
                ? nsCGColor(palette.selectionBorder)
                : NSColor.white.withAlphaComponent(palette.dark ? 0.24 : 0.70).cgColor
            fallbackLayer.borderWidth = isActive ? 1.0 : 0.85
            fallbackLayer.shadowColor = NSColor.black.cgColor
            fallbackLayer.shadowOpacity = reduceTransparency ? 0 : (isActive ? 0.14 : (palette.dark ? 0.16 : 0.06))
            fallbackLayer.shadowRadius = isActive ? 3 : 2.5
            fallbackLayer.shadowOffset = CGSize(width: 0, height: isActive ? 2 : 1)
        }
        CATransaction.commit()
    }
}

private final class SidebarFolderBackdropView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var folderID: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { nil }

    func configure(spec: SidebarFolderBackdropSpec) {
        folderID = spec.folderID
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = spec.cornerRadius
        layer?.backgroundColor = spec.color.withAlphaComponent(spec.alpha).cgColor
        layer?.zPosition = CGFloat(spec.depth)
        CATransaction.commit()
    }
}

// MARK: - Cell Base & Reuse Cells

@MainActor
private enum SidebarTitleHeightCache {
    private static var cache: [Int: CGFloat] = [:]

    static func lineHeight(for field: NSTextField, fontSize: CGFloat, bold: Bool, fallbackWidth: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let key = Int((fontSize * 20).rounded()) * 2 + (bold ? 1 : 0)
        if let cached = cache[key] {
            return cached
        }
        let h = ceil(field.sizeThatFits(NSSize(width: fallbackWidth, height: maxHeight)).height)
        if cache.count < 24 {
            cache[key] = h
        }
        return h
    }
}

private class SidebarReusableRowView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    var rowID: String = ""
    var exitingGeneration: Int = 0
}

private final class SidebarTabCellView: SidebarReusableRowView {
    private let faviconView = SidebarFaviconLayerView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
    private let compactBadgeView = SidebarBadgeLayerView(frame: .zero)
    private let expandedBadgeView = SidebarBadgeLayerView(frame: .zero)
    private let titleField = NSTextField(labelWithString: "")
    private let moonLayer = CALayer()
    private let audioButtonLayer = CALayer()
    private let audioIconLayer = CALayer()
    private let pinBgLayer = CALayer()
    private let pinIconLayer = CALayer()
    private let closeBgLayer = CALayer()
    private let closeIconLayer = CALayer()
    private let insertionLayer = CALayer()

    private(set) var tabModel: TabModel?
    private(set) var indent: CGFloat = 0
    private(set) var isCompact: Bool = false
    private(set) var isFloatingRail: Bool = false
    private var compactAudioHitRect: CGRect = .zero
    private var expandedAudioHitRect: CGRect = .zero
    private var pinHitRect: CGRect = .zero
    private var closeHitRect: CGRect = .zero
    private var lastTitleFontSize: CGFloat = -1
    private var lastTitleBold: Bool?
    private var lastHoveredState = false
    private var lastPressedState = false
    private var lastPinnedState: Bool?
    private var lastTransformScale: CGFloat = 1.0
    private struct ConfigKey: Equatable {
        let tab: TabModel
        let indent: CGFloat
        let isActive: Bool
        let isHovered: Bool
        let isDraggingSource: Bool
        let dropEdge: TabDropEdge?
        let palette: ChromePalette
        let size: CGSize
        let isCompact: Bool
        let isFloatingRail: Bool
        let compactDensity: Bool
        let titleFontReduction: CGFloat
        let railIconSize: CGFloat
        let usesSiteBadgeColor: Bool
        let faviconBackground: ClosedRange<Double>?
    }
    private var lastConfigKey: ConfigKey?
    private var lastSnapshot: AppKitSidebarSnapshot?
    private var lastActive = false
    private var lastDraggingSource = false
    private var lastDropEdge: TabDropEdge?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true

        addSubview(faviconView)
        addSubview(compactBadgeView)
        addSubview(expandedBadgeView)

        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.cell?.truncatesLastVisibleLine = true
        addSubview(titleField)

        moonLayer.contentsGravity = .center
        moonLayer.contentsScale = 2
        layer?.addSublayer(moonLayer)

        layer?.addSublayer(audioButtonLayer)
        audioIconLayer.contentsGravity = .center
        audioIconLayer.contentsScale = 2
        layer?.addSublayer(audioIconLayer)

        pinBgLayer.cornerRadius = 6
        pinBgLayer.cornerCurve = .continuous
        layer?.addSublayer(pinBgLayer)
        pinIconLayer.contentsGravity = .center
        pinIconLayer.contentsScale = 2
        layer?.addSublayer(pinIconLayer)

        closeBgLayer.cornerRadius = 6
        closeBgLayer.cornerCurve = .continuous
        layer?.addSublayer(closeBgLayer)
        closeIconLayer.contentsGravity = .center
        closeIconLayer.contentsScale = 2
        layer?.addSublayer(closeIconLayer)

        insertionLayer.isHidden = true
        layer?.addSublayer(insertionLayer)
    }

    required init?(coder: NSCoder) { nil }

    func hoverTargetFrame() -> CGRect {
        if isCompact {
            return CGRect(x: indent, y: 0, width: max(0, bounds.width - indent), height: bounds.height)
        }
        return CGRect(x: indent, y: 0, width: max(0, bounds.width - indent), height: bounds.height)
    }

    func hoverCornerRadius() -> CGFloat { isCompact ? 7.5 : 8 }

    enum HitRegion {
        case body
        case audio
        case pin
        case close
    }

    func hitRegion(at localPoint: CGPoint, hovered: Bool) -> HitRegion {
        if !compactAudioHitRect.isEmpty && compactAudioHitRect.contains(localPoint) { return .audio }
        if !expandedAudioHitRect.isEmpty && expandedAudioHitRect.contains(localPoint) { return .audio }
        if hovered && !closeHitRect.isEmpty && closeHitRect.contains(localPoint) { return .close }
        if hovered && !pinHitRect.isEmpty && pinHitRect.contains(localPoint) { return .pin }
        return .body
    }

    func anchorGlobalRectInWindow() -> CGRect? {
        guard let window, let contentH = window.contentView?.bounds.height else { return nil }
        let winRect = convert(bounds, to: nil)
        return CGRect(x: winRect.minX, y: contentH - winRect.maxY, width: winRect.width, height: winRect.height)
    }

    func configure(
        rowID: String,
        tab: TabModel,
        indent: CGFloat,
        isActive: Bool,
        isHovered: Bool,
        isDraggingSource: Bool,
        dropEdge: TabDropEdge?,
        snapshot s: AppKitSidebarSnapshot
    ) {
        self.rowID = rowID
        self.tabModel = tab
        self.indent = indent
        self.isCompact = s.isCompact
        self.isFloatingRail = s.isFloatingRail
        self.lastSnapshot = s
        self.lastActive = isActive
        self.lastHoveredState = isHovered
        self.lastDraggingSource = isDraggingSource
        self.lastDropEdge = dropEdge

        let titleReduction = AppKitSidebarSnapshot.titleFontReduction(for: s.titleWidth)
        let key = ConfigKey(
            tab: tab,
            indent: indent,
            isActive: isActive,
            isHovered: isHovered,
            isDraggingSource: isDraggingSource,
            dropEdge: dropEdge,
            palette: s.palette,
            size: bounds.size,
            isCompact: s.isCompact,
            isFloatingRail: s.isFloatingRail,
            compactDensity: s.compactDensity,
            titleFontReduction: titleReduction,
            railIconSize: s.railIconSize,
            usesSiteBadgeColor: s.usesSiteBadgeColor,
            faviconBackground: s.faviconBackground
        )
        if key == lastConfigKey { return }
        lastConfigKey = key

        alphaValue = isDraggingSource ? 0.38 : 1.0
        toolTip = tab.title.isEmpty ? tr("Nueva pestaña") : tab.title

        let h = bounds.height
        let w = bounds.width
        let leftBase: CGFloat = s.isCompact ? (w - 24) / 2 : (indent + (s.isFloatingRail ? 13 : 8))
        let iconY = (h - 24) / 2
        faviconView.frame = CGRect(x: leftBase, y: iconY, width: 24, height: 24)
        faviconView.configure(
            favicon: tab.favicon,
            url: tab.url,
            size: s.isCompact ? s.railIconSize : 16,
            isDiscarded: tab.isDiscarded,
            isLoading: tab.isLoading,
            palette: s.palette,
            backgrounds: s.faviconBackground,
            reduceMotion: s.reduceMotion
        )

        compactAudioHitRect = .zero
        expandedAudioHitRect = .zero
        pinHitRect = .zero
        closeHitRect = .zero

        if s.isCompact {
            titleField.isHidden = true
            expandedBadgeView.isHidden = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            moonLayer.isHidden = true
            pinBgLayer.isHidden = true
            pinIconLayer.isHidden = true
            closeBgLayer.isHidden = true
            closeIconLayer.isHidden = true
            CATransaction.commit()

            if let badge = tab.badge {
                let sz = compactBadgeView.configure(badge: badge, url: tab.url, palette: s.palette, usesSiteBadgeColor: s.usesSiteBadgeColor)
                let off = badge.isDot ? CGSize(width: 4, height: -4) : CGSize(width: 8, height: -6)
                compactBadgeView.frame = CGRect(
                    x: faviconView.frame.maxX - sz.width + off.width,
                    y: faviconView.frame.minY + off.height,
                    width: sz.width,
                    height: sz.height
                )
            } else {
                compactBadgeView.isHidden = true
            }

            if tab.hasAudioPlaying || tab.isMuted {
                let sz: CGFloat = 12
                let rect = CGRect(x: faviconView.frame.maxX - sz + 4, y: faviconView.frame.maxY - sz + 4, width: sz, height: sz)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                audioButtonLayer.isHidden = false
                audioIconLayer.isHidden = false
                audioButtonLayer.frame = rect
                audioButtonLayer.cornerRadius = sz / 2
                audioButtonLayer.backgroundColor = s.palette.isPureSurface ? nsCGColor(s.palette.canvas) : NSColor.windowBackgroundColor.cgColor
                audioButtonLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.24).cgColor
                audioButtonLayer.borderWidth = 1.0
                audioIconLayer.frame = rect
                audioIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                    name: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    pointSize: 8,
                    weight: .bold,
                    color: s.palette.dark ? .white : .black
                )
                CATransaction.commit()
                compactAudioHitRect = rect.insetBy(dx: -4, dy: -4)
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                audioButtonLayer.isHidden = true
                audioIconLayer.isHidden = true
                CATransaction.commit()
            }
        } else {
            compactBadgeView.isHidden = true
            titleField.isHidden = false

            let titleStr = tab.title.isEmpty ? tr("Nueva pestaña") : tab.title
            titleField.stringValue = titleStr

            let standardFont: CGFloat = s.compactDensity ? 13 : 14
            let targetSize = standardFont - titleReduction
            if abs(targetSize - lastTitleFontSize) > 0.05 || lastTitleBold != isActive {
                titleField.font = NSFont.systemFont(ofSize: targetSize, weight: isActive ? .semibold : .medium)
                lastTitleFontSize = targetSize
                lastTitleBold = isActive
            }
            let titleNSColor: NSColor = tab.isDiscarded
                ? NSColor(s.palette.muted).withAlphaComponent(0.75)
                : NSColor(isActive || isHovered ? s.palette.text : s.palette.secondary)
            titleField.textColor = titleNSColor

            // Compute trailing controls layout right-to-left
            var rightX = w - (s.isFloatingRail ? 12 : 4)
            let btnY = (h - 20) / 2

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if isHovered {
                closeHitRect = CGRect(x: rightX - 20, y: btnY, width: 20, height: 20)
                closeIconLayer.isHidden = false
                closeBgLayer.isHidden = false
                closeIconLayer.frame = closeHitRect
                closeIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(name: "xmark", pointSize: 12, weight: .medium, color: NSColor(s.palette.secondary))
                closeBgLayer.frame = closeHitRect
                closeBgLayer.backgroundColor = NSColor.clear.cgColor
                rightX -= 22

                pinHitRect = CGRect(x: rightX - 20, y: btnY, width: 20, height: 20)
                pinIconLayer.isHidden = false
                pinBgLayer.isHidden = false
                pinIconLayer.frame = pinHitRect
                pinIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                    name: tab.isPinned ? "pin.slash" : "pin",
                    pointSize: 12,
                    weight: .medium,
                    color: NSColor(s.palette.secondary)
                )
                pinBgLayer.frame = pinHitRect
                pinBgLayer.backgroundColor = NSColor.clear.cgColor
                rightX -= 22
            } else {
                closeIconLayer.isHidden = true
                closeBgLayer.isHidden = true
                pinIconLayer.isHidden = true
                pinBgLayer.isHidden = true
            }

            if tab.hasAudioPlaying || tab.isMuted {
                let rect = CGRect(x: rightX - 20, y: btnY, width: 20, height: 20)
                expandedAudioHitRect = rect
                audioButtonLayer.isHidden = false
                audioIconLayer.isHidden = false
                audioIconLayer.frame = rect
                audioIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                    name: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    pointSize: 11,
                    weight: .regular,
                    color: s.palette.dark ? .white : .black
                )
                audioButtonLayer.frame = rect
                audioButtonLayer.cornerRadius = 10
                audioButtonLayer.backgroundColor = (s.palette.isPureSurface ? NSColor(s.palette.canvas) : NSColor.windowBackgroundColor).withAlphaComponent(0.70).cgColor
                audioButtonLayer.borderColor = (s.palette.dark ? NSColor.white : NSColor.black).withAlphaComponent(0.28).cgColor
                audioButtonLayer.borderWidth = 1.0
                rightX -= 22
            } else {
                audioButtonLayer.isHidden = true
                audioIconLayer.isHidden = true
            }

            if tab.isDiscarded && !isHovered {
                moonLayer.isHidden = false
                moonLayer.frame = CGRect(x: rightX - 16, y: (h - 14) / 2, width: 14, height: 14)
                moonLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(name: "moon.zzz", pointSize: 10, weight: .medium, color: NSColor(s.palette.muted))
                rightX -= 18
            } else {
                moonLayer.isHidden = true
            }
            CATransaction.commit()

            var badgeWidth: CGFloat = 0
            if let badge = tab.badge {
                let sz = expandedBadgeView.configure(badge: badge, url: tab.url, palette: s.palette, usesSiteBadgeColor: s.usesSiteBadgeColor)
                badgeWidth = sz.width
                if sz.width > 0 {
                    expandedBadgeView.frame = CGRect(x: max(faviconView.frame.maxX + 10, rightX - sz.width - 4),
                                                     y: (h - sz.height) / 2,
                                                     width: sz.width, height: sz.height)
                    rightX -= (sz.width + 6)
                }
            } else {
                expandedBadgeView.isHidden = true
            }

            let titleX = faviconView.frame.maxX + 10
            let titleMaxW = max(20, rightX - titleX - 4)
            let fitH = SidebarTitleHeightCache.lineHeight(
                for: titleField,
                fontSize: targetSize,
                bold: isActive,
                fallbackWidth: titleMaxW,
                maxHeight: h
            )
            if badgeWidth > 0 {
                let natW = min(titleMaxW, ceil(titleField.sizeThatFits(NSSize(width: 1000, height: h)).width))
                titleField.frame = CGRect(x: titleX, y: (h - fitH) / 2, width: natW, height: fitH)
                expandedBadgeView.frame.origin.x = min(rightX + 4, titleField.frame.maxX + 6)
            } else {
                titleField.frame = CGRect(x: titleX, y: (h - fitH) / 2, width: titleMaxW, height: fitH)
            }
        }

        // Drop edge indicator
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let dropEdge {
            insertionLayer.isHidden = false
            insertionLayer.backgroundColor = nsCGColor(s.palette.accent)
            insertionLayer.cornerRadius = 1
            let edgeY: CGFloat = dropEdge == .bottom ? (h - 2) : 0
            insertionLayer.frame = CGRect(x: indent, y: edgeY, width: max(0, w - indent), height: 2)
        } else {
            insertionLayer.isHidden = true
        }
        CATransaction.commit()

        updateTransform(isHovered: isHovered, isPressed: lastPressedState, isCompact: s.isCompact, reduceMotion: s.reduceMotion, isPinToggleChanged: lastPinnedState != nil && lastPinnedState != tab.isPinned, nextPinned: tab.isPinned)
        lastPinnedState = tab.isPinned
    }

    override func layout() {
        super.layout()
        guard let tabModel, let lastSnapshot else { return }
        if lastConfigKey?.size != bounds.size {
            configure(
                rowID: rowID,
                tab: tabModel,
                indent: indent,
                isActive: lastActive,
                isHovered: lastHoveredState,
                isDraggingSource: lastDraggingSource,
                dropEdge: lastDropEdge,
                snapshot: lastSnapshot
            )
        }
    }

    func setPressed(_ pressed: Bool, reduceMotion: Bool) {
        guard pressed != lastPressedState else { return }
        lastPressedState = pressed
        updateTransform(isHovered: lastHoveredState, isPressed: pressed, isCompact: isCompact, reduceMotion: reduceMotion, isPinToggleChanged: false, nextPinned: false)
    }

    private func updateTransform(isHovered: Bool, isPressed: Bool, isCompact: Bool, reduceMotion: Bool, isPinToggleChanged: Bool, nextPinned: Bool) {
        let targetScale: CGFloat = reduceMotion ? 1.0 : (isPressed && isCompact ? 0.93 : (isCompact && isHovered ? 1.05 : 1.0))
        if abs(targetScale - lastTransformScale) > 0.0001 {
            let fromT = layer?.presentation()?.transform ?? layer?.transform ?? CATransform3DIdentity
            let toT = centeredScaleTransform(targetScale, in: bounds.size)
            lastTransformScale = targetScale
            if reduceMotion {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.removeAnimation(forKey: "tabHoverScale")
                layer?.transform = toT
                CATransaction.commit()
            } else {
                let anim = swiftUISpringAnimation(
                    keyPath: "transform",
                    response: isPressed ? 0.24 : 0.26,
                    dampingFraction: isPressed ? 0.68 : 0.70,
                    from: fromT,
                    to: toT
                )
                layer?.transform = toT
                layer?.add(anim, forKey: "tabHoverScale")
            }
        }
        if isPinToggleChanged && !reduceMotion && !pinIconLayer.isHidden {
            let startDeg: CGFloat = nextPinned ? -18 : 14
            let rot = CABasicAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = startDeg * .pi / 180
            rot.toValue = 0
            rot.duration = 0.21
            rot.timingFunction = pathTimingFunction()
            pinIconLayer.add(rot, forKey: "pinTilt")
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    func qaGeometryIssue(expectedRowW: CGFloat, isCompact: Bool) -> String? {
        if abs(bounds.width - expectedRowW) > 1.5 {
            return "tab(\(rowID)) bounds.w=\(bounds.width) expected=\(expectedRowW)"
        }
        if !isCompact && (titleField.isHidden || titleField.frame.width < 80) {
            return "tab(\(rowID)) hidden=\(titleField.isHidden) titleField.w=\(titleField.frame.width) bounds.w=\(bounds.width)"
        }
        if isCompact && !titleField.isHidden {
            return "tab(\(rowID)) compact titleField should be hidden"
        }
        return nil
    }
    var qaHasActiveSpring: Bool {
        layer?.animation(forKey: "tabHoverScale") is CASpringAnimation
    }
    #endif

    override func prepareForReuse() {
        super.prepareForReuse()
        exitingGeneration = 0
        tabModel = nil
        lastConfigKey = nil
        lastSnapshot = nil
        lastPinnedState = nil
        lastHoveredState = false
        lastPressedState = false
        lastTransformScale = 1.0
        titleField.stringValue = ""
        layer?.removeAllAnimations()
        layer?.transform = CATransform3DIdentity
        faviconView.prepareForReuse()
        insertionLayer.isHidden = true
        alphaValue = 1.0
        // AppKit's -[NSView prepareForReuse] resets isHidden = false; keep retired cells hidden until dequeued.
        isHidden = true
    }
}

private final class SidebarFolderCellView: SidebarReusableRowView, NSTextFieldDelegate {
    private let bgLayer = CALayer()
    private let iconView = FolderIconLayerView(frame: CGRect(x: 0, y: 0, width: 16, height: 13))
    private let titleField = NSTextField(labelWithString: "")
    private let chevronLayer = CALayer()
    private var renameField: NSTextField?

    private(set) var folderModel: SidebarGroup?
    private(set) var indent: CGFloat = 0
    private var lastIsCompact = false
    private var lastIsFloatingRail = false
    private var lastRailIconSize: CGFloat = 18
    private var lastSelected = false
    private var lastIsEditing = false
    private var lastLaidOutSize: CGSize = .zero
    private var onCommitRename: ((String, String, Bool) -> Void)?
    private struct ConfigKey: Equatable {
        let folder: SidebarGroup
        let indent: CGFloat
        let selected: Bool
        let targeted: Bool
        let closedTint: NSColor?
        let isEditing: Bool
        let editingText: String
        let palette: ChromePalette
        let size: CGSize
        let isCompact: Bool
        let isFloatingRail: Bool
        let railIconSize: CGFloat
        let highContrast: Bool
    }
    private var lastConfigKey: ConfigKey?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        bgLayer.cornerCurve = .continuous
        layer?.addSublayer(bgLayer)

        addSubview(iconView)

        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.cell?.truncatesLastVisibleLine = true
        addSubview(titleField)

        chevronLayer.contentsGravity = .center
        chevronLayer.contentsScale = 2
        layer?.addSublayer(chevronLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let folder = folderModel, bounds.size != lastLaidOutSize else { return }
        layoutSubviewsForBounds(folder: folder)
    }

    private func layoutSubviewsForBounds(folder: SidebarGroup) {
        let h = bounds.height
        let w = bounds.width
        lastLaidOutSize = bounds.size
        let rowW = max(0, w - indent)
        let boxW: CGFloat = lastIsCompact ? 24 : 16

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bgLayer.frame = lastIsCompact
            ? CGRect(
                x: indent + (lastIsFloatingRail ? 15 : 13),
                y: 3,
                width: max(0, rowW - (lastIsFloatingRail ? 30 : 26)),
                height: max(0, h - 6)
            )
            : CGRect(x: indent, y: 0, width: rowW, height: h)
        CATransaction.commit()

        let iconX = lastIsCompact ? (indent + (rowW - iconView.frame.width) / 2) : (indent + 8 + (boxW - iconView.frame.width) / 2)
        iconView.frame.origin = CGPoint(x: iconX, y: (h - iconView.frame.height) / 2)

        if lastIsCompact {
            return
        } else if lastIsEditing, let field = renameField, !field.isHidden {
            let tx = indent + 8 + boxW + 8
            field.frame = CGRect(x: tx, y: (h - 18) / 2, width: max(40, w - tx - 8), height: 18)
        } else {
            let chevRect = CGRect(x: w - 8 - 10, y: (h - 10) / 2, width: 10, height: 10)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.frame = chevRect
            CATransaction.commit()
            let tx = indent + 8 + boxW + 8
            let maxW = max(12, chevRect.minX - tx - 4)
            let fitH = SidebarTitleHeightCache.lineHeight(
                for: titleField,
                fontSize: 12,
                bold: lastSelected,
                fallbackWidth: maxW,
                maxHeight: h
            )
            titleField.frame = CGRect(x: tx, y: (h - fitH) / 2, width: maxW, height: fitH)
        }
        lastLaidOutSize = bounds.size
    }

    func configure(
        rowID: String,
        folder: SidebarGroup,
        indent: CGFloat,
        selected: Bool,
        targeted: Bool,
        closedTint: NSColor?,
        isEditing: Bool,
        editingText: String,
        snapshot s: AppKitSidebarSnapshot,
        onCommitRename: @escaping (String, String, Bool) -> Void
    ) {
        self.rowID = rowID
        self.folderModel = folder
        self.indent = indent
        self.lastIsCompact = s.isCompact
        self.lastIsFloatingRail = s.isFloatingRail
        self.lastRailIconSize = s.railIconSize
        self.lastSelected = selected
        self.lastIsEditing = isEditing
        self.onCommitRename = onCommitRename

        let key = ConfigKey(
            folder: folder,
            indent: indent,
            selected: selected,
            targeted: targeted,
            closedTint: closedTint,
            isEditing: isEditing,
            editingText: isEditing ? editingText : "",
            palette: s.palette,
            size: bounds.size,
            isCompact: s.isCompact,
            isFloatingRail: s.isFloatingRail,
            railIconSize: s.railIconSize,
            highContrast: s.highContrast
        )
        if !isEditing && key == lastConfigKey { return }
        lastConfigKey = key

        toolTip = folder.name
        let h = bounds.height
        let w = bounds.width
        let rowW = max(0, w - indent)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bgRect = s.isCompact
            ? CGRect(
                x: indent + (s.isFloatingRail ? 15 : 13),
                y: 3,
                width: max(0, rowW - (s.isFloatingRail ? 30 : 26)),
                height: max(0, h - 6)
            )
            : CGRect(x: indent, y: 0, width: rowW, height: h)
        bgLayer.frame = bgRect
        bgLayer.cornerRadius = s.isCompact ? 7.5 : 5
        if targeted || selected {
            bgLayer.backgroundColor = NSColor(s.palette.control.opacity(targeted ? 0.65 : 0.35)).cgColor
        } else if let closedTint {
            bgLayer.backgroundColor = closedTint.cgColor
        } else {
            bgLayer.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()

        let iconSize: CGFloat = s.isCompact ? s.railIconSize - 2 : 13
        let folderColor = folder.color.flatMap { Color(hex: $0) }
        iconView.configure(
            isOpen: !folder.isCollapsed,
            folderColor: folderColor,
            palette: s.palette,
            size: iconSize,
            highContrast: s.highContrast,
            reduceMotion: s.reduceMotion
        )
        let boxW: CGFloat = s.isCompact ? 24 : 16
        let iconX = s.isCompact ? (indent + (rowW - iconView.frame.width) / 2) : (indent + 8 + (boxW - iconView.frame.width) / 2)
        iconView.frame.origin = CGPoint(x: iconX, y: (h - iconView.frame.height) / 2)

        if s.isCompact {
            titleField.isHidden = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.isHidden = true
            CATransaction.commit()
            renameField?.isHidden = true
        } else if isEditing {
            titleField.isHidden = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.isHidden = true
            CATransaction.commit()
            let field = ensureRenameField()
            field.isHidden = false
            field.textColor = NSColor(s.palette.text)
            let tx = indent + 8 + boxW + 8
            field.frame = CGRect(x: tx, y: (h - 18) / 2, width: max(40, w - tx - 8), height: 18)
            if field.stringValue != editingText && window?.firstResponder !== field.currentEditor() {
                field.stringValue = editingText
            }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, !field.isHidden, let win = self.window, win.firstResponder !== field.currentEditor() else { return }
                win.makeFirstResponder(field)
            }
        } else {
            renameField?.isHidden = true
            titleField.isHidden = false

            titleField.stringValue = folder.name
            titleField.font = NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
            titleField.textColor = NSColor(s.palette.text)

            let chevName = folder.isCollapsed ? "chevron.right" : "chevron.down"
            let chevRect = CGRect(x: w - 8 - 10, y: (h - 10) / 2, width: 10, height: 10)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.isHidden = false
            chevronLayer.frame = chevRect
            chevronLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                name: chevName,
                pointSize: 8,
                weight: .medium,
                color: .tertiaryLabelColor
            )
            CATransaction.commit()

            let tx = indent + 8 + boxW + 8
            let maxW = max(12, chevRect.minX - tx - 4)
            let fitH = SidebarTitleHeightCache.lineHeight(
                for: titleField,
                fontSize: 12,
                bold: selected,
                fallbackWidth: maxW,
                maxHeight: h
            )
            titleField.frame = CGRect(x: tx, y: (h - fitH) / 2, width: maxW, height: fitH)
        }
        lastLaidOutSize = bounds.size
    }

    private func ensureRenameField() -> NSTextField {
        if let renameField { return renameField }
        let f = NSTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        f.placeholderString = tr("Nombre")
        f.delegate = self
        addSubview(f)
        renameField = f
        return f
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        guard let folderID = folderModel?.id else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onCommitRename?(folderID, control.stringValue, true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCommitRename?(folderID, control.stringValue, false)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let folderID = folderModel?.id, let field = renameField, !field.isHidden, NSApp.keyWindow != nil else { return }
        onCommitRename?(folderID, field.stringValue, true)
    }

    #if VERTICAL_ISOLATED_BUILD
    func qaGeometryIssue(expectedRowW: CGFloat, isCompact: Bool) -> String? {
        if abs(bounds.width - expectedRowW) > 1.5 {
            return "folder(\(rowID)) bounds.w=\(bounds.width) expected=\(expectedRowW)"
        }
        if !isCompact && titleField.frame.width < 50 {
            return "folder(\(rowID)) titleField.w=\(titleField.frame.width)"
        }
        return nil
    }
    #endif

    override func prepareForReuse() {
        super.prepareForReuse()
        exitingGeneration = 0
        folderModel = nil
        lastConfigKey = nil
        lastLaidOutSize = .zero
        titleField.stringValue = ""
        renameField?.isHidden = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bgLayer.backgroundColor = nil
        chevronLayer.isHidden = true
        CATransaction.commit()
        layer?.removeAllAnimations()
        alphaValue = 1.0
        // AppKit's -[NSView prepareForReuse] resets isHidden = false; keep retired cells hidden until dequeued.
        isHidden = true
    }
}

private final class SidebarHeaderRowView: SidebarReusableRowView {
    private let chevronLayer = CALayer()
    private let leftLabel = NSTextField(labelWithString: "")
    private let rightLabel = NSTextField(labelWithString: "")
    private let insertionLayer = CALayer()
    private var clearHitRect: CGRect = .zero
    private var lastModeOpen: Bool?
    private var lastExtraTopPad: CGFloat = 0
    private var lastShowBottomMark = false
    private var lastShowTopMark = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        chevronLayer.contentsGravity = .center
        chevronLayer.contentsScale = 2
        layer?.addSublayer(chevronLayer)

        [leftLabel, rightLabel].forEach { l in
            l.isEditable = false
            l.isSelectable = false
            l.isBordered = false
            l.drawsBackground = false
            addSubview(l)
        }
        insertionLayer.isHidden = true
        layer?.addSublayer(insertionLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let isOpen = lastModeOpen else { return }
        let w = bounds.width
        let h = bounds.height
        if isOpen {
            let textY = lastExtraTopPad + 8
            let lf = leftLabel.sizeThatFits(NSSize(width: 140, height: 16))
            leftLabel.frame = CGRect(x: 8, y: textY, width: ceil(lf.width), height: ceil(lf.height))
            if !rightLabel.isHidden {
                let rf = rightLabel.sizeThatFits(NSSize(width: 90, height: 16))
                let rw = ceil(rf.width)
                let rx = w - 8 - 6 - rw
                rightLabel.frame = CGRect(x: rx, y: textY, width: rw, height: ceil(rf.height))
                clearHitRect = CGRect(x: rx - 6, y: textY - 4, width: rw + 12, height: ceil(rf.height) + 8)
            }
            if lastShowTopMark {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                insertionLayer.frame = CGRect(x: 0, y: 0, width: w, height: 2)
                CATransaction.commit()
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.frame = CGRect(x: 8, y: (h - 10) / 2, width: 10, height: 10)
            if lastShowBottomMark {
                insertionLayer.frame = CGRect(x: 0, y: h - 2, width: w, height: 2)
            }
            CATransaction.commit()
            let lf = leftLabel.sizeThatFits(NSSize(width: 140, height: h))
            leftLabel.frame = CGRect(x: 22, y: (h - lf.height) / 2, width: ceil(lf.width), height: ceil(lf.height))
            let rf = rightLabel.sizeThatFits(NSSize(width: 60, height: h))
            rightLabel.frame = CGRect(x: w - 8 - ceil(rf.width), y: (h - rf.height) / 2, width: ceil(rf.width), height: ceil(rf.height))
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    func qaGeometryIssue(expectedRowW: CGFloat, isCompact: Bool) -> String? {
        if abs(bounds.width - expectedRowW) > 1.5 {
            return "hdr(\(rowID)) bounds.w=\(bounds.width) expected=\(expectedRowW)"
        }
        if !isCompact && !rightLabel.isHidden && (leftLabel.frame.maxX + 4 > rightLabel.frame.minX) {
            return "hdr(\(rowID)) overlap leftMaxX=\(leftLabel.frame.maxX) rightMinX=\(rightLabel.frame.minX) w=\(bounds.width)"
        }
        return nil
    }
    #endif

    func isClearButtonHit(at point: CGPoint) -> Bool {
        !clearHitRect.isEmpty && clearHitRect.contains(point)
    }

    func configurePinned(count: Int, expanded: Bool, palette: ChromePalette, showBottomMark: Bool) {
        rowID = "hdr:pinned"
        lastModeOpen = false
        lastShowBottomMark = showBottomMark
        lastShowTopMark = false
        clearHitRect = .zero
        let h = bounds.height
        let w = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevronLayer.isHidden = false
        chevronLayer.frame = CGRect(x: 8, y: (h - 10) / 2, width: 10, height: 10)
        chevronLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
            name: expanded ? "chevron.down" : "chevron.right",
            pointSize: 9,
            weight: .semibold,
            color: NSColor(palette.muted)
        )
        CATransaction.commit()

        leftLabel.stringValue = tr("FIJADAS")
        leftLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        leftLabel.textColor = NSColor(palette.muted)
        let lf = leftLabel.sizeThatFits(NSSize(width: 140, height: h))
        leftLabel.frame = CGRect(x: 22, y: (h - lf.height) / 2, width: ceil(lf.width), height: ceil(lf.height))

        rightLabel.isHidden = false
        rightLabel.stringValue = count.formatted(.number.locale(AppLanguage.locale))
        rightLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        rightLabel.textColor = NSColor(palette.muted)
        let rf = rightLabel.sizeThatFits(NSSize(width: 60, height: h))
        rightLabel.frame = CGRect(x: w - 8 - ceil(rf.width), y: (h - rf.height) / 2, width: ceil(rf.width), height: ceil(rf.height))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insertionLayer.isHidden = !showBottomMark
        if showBottomMark {
            insertionLayer.backgroundColor = nsCGColor(palette.accent)
            insertionLayer.frame = CGRect(x: 0, y: h - 2, width: w, height: 2)
        }
        CATransaction.commit()
    }

    func configureOpen(hasOpenTabs: Bool, extraTopPad: CGFloat, palette: ChromePalette, showTopMark: Bool) {
        rowID = "hdr:open"
        lastModeOpen = true
        lastExtraTopPad = extraTopPad
        lastShowTopMark = showTopMark
        lastShowBottomMark = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevronLayer.isHidden = true
        CATransaction.commit()
        let w = bounds.width

        let textY = extraTopPad + 8
        leftLabel.stringValue = tr("ABIERTAS")
        leftLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        leftLabel.textColor = NSColor(palette.muted)
        let lf = leftLabel.sizeThatFits(NSSize(width: 140, height: 16))
        leftLabel.frame = CGRect(x: 8, y: textY, width: ceil(lf.width), height: ceil(lf.height))

        if hasOpenTabs {
            rightLabel.isHidden = false
            rightLabel.stringValue = tr("Limpiar")
            rightLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
            rightLabel.textColor = NSColor(palette.muted)
            let rf = rightLabel.sizeThatFits(NSSize(width: 90, height: 16))
            let rw = ceil(rf.width)
            let rx = w - 8 - 6 - rw
            rightLabel.frame = CGRect(x: rx, y: textY, width: rw, height: ceil(rf.height))
            clearHitRect = CGRect(x: rx - 6, y: textY - 4, width: rw + 12, height: ceil(rf.height) + 8)
            toolTip = tr("Limpiar pestañas no fijadas de este Espacio")
        } else {
            rightLabel.isHidden = true
            clearHitRect = .zero
            toolTip = nil
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insertionLayer.isHidden = !showTopMark
        if showTopMark {
            insertionLayer.backgroundColor = nsCGColor(palette.accent)
            insertionLayer.frame = CGRect(x: 0, y: 0, width: w, height: 2)
        }
        CATransaction.commit()
    }
}

private final class SidebarNewTabRowView: SidebarReusableRowView {
    private let bgLayer = CALayer()
    private let plusLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let insertionLayer = CALayer()
    private var lastSnapshot: AppKitSidebarSnapshot?
    private var lastShowBottomMark = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        bgLayer.cornerRadius = 8
        bgLayer.cornerCurve = .continuous
        bgLayer.borderWidth = 1
        layer?.addSublayer(bgLayer)

        plusLayer.contentsGravity = .center
        plusLayer.contentsScale = 2
        layer?.addSublayer(plusLayer)
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        addSubview(titleLabel)

        insertionLayer.isHidden = true
        layer?.addSublayer(insertionLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let s = lastSnapshot else { return }
        layoutGeometry(snapshot: s, showBottomMark: lastShowBottomMark)
    }

    private func layoutGeometry(snapshot s: AppKitSidebarSnapshot, showBottomMark: Bool) {
        let h = bounds.height
        let w = bounds.width

        let plusBoxW: CGFloat = 24
        let iconS: CGFloat = s.isCompact ? 18 : 16
        let plusFrame: CGRect = s.isCompact
            ? CGRect(x: (w - iconS) / 2, y: (h - iconS) / 2, width: iconS, height: iconS)
            : CGRect(x: (s.isFloatingRail ? 13 : 8) + (plusBoxW - iconS) / 2, y: (h - iconS) / 2, width: iconS, height: iconS)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if s.isCompact {
            let boxW: CGFloat = s.isFloatingRail ? 38 : 52
            bgLayer.frame = CGRect(x: (w - boxW) / 2, y: 0, width: boxW, height: h)
        } else {
            let insetX: CGFloat = s.isFloatingRail ? 7 : 0
            bgLayer.frame = CGRect(x: insetX, y: 0, width: max(0, w - insetX * 2), height: h)
        }
        plusLayer.frame = plusFrame
        if showBottomMark {
            insertionLayer.frame = CGRect(x: 0, y: h - 2, width: w, height: 2)
        }
        CATransaction.commit()

        if !s.isCompact {
            let lead: CGFloat = s.isFloatingRail ? 13 : 8
            let tf = titleLabel.sizeThatFits(NSSize(width: max(20, w - lead - plusBoxW - 14), height: h))
            titleLabel.frame = CGRect(x: lead + plusBoxW + 10, y: (h - ceil(tf.height)) / 2, width: ceil(tf.width), height: ceil(tf.height))
        }
    }

    func configure(snapshot s: AppKitSidebarSnapshot, showBottomMark: Bool) {
        rowID = "btn:newTab"
        lastSnapshot = s
        lastShowBottomMark = showBottomMark
        toolTip = s.newTabTooltip

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bgLayer.backgroundColor = nsCGColor(s.palette.isPureSurface ? s.palette.surface : s.palette.surface.opacity(0.4))
        let strokeColor: Color = s.palette.isPureSurface ? s.palette.border : (s.palette.dark ? s.palette.border.opacity(0.5) : (Color(hex: "#E5E7EB") ?? s.palette.border))
        bgLayer.borderColor = nsCGColor(strokeColor)

        plusLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
            name: "plus",
            pointSize: s.isCompact ? 16 : 14,
            weight: .regular,
            color: NSColor(s.palette.secondary)
        )

        insertionLayer.isHidden = !showBottomMark
        if showBottomMark {
            insertionLayer.backgroundColor = nsCGColor(s.palette.accent)
        }
        CATransaction.commit()

        if s.isCompact {
            titleLabel.isHidden = true
        } else {
            titleLabel.isHidden = false
            titleLabel.stringValue = tr("Nueva Pestaña")
            titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            titleLabel.textColor = NSColor(s.palette.secondary)
        }
        layoutGeometry(snapshot: s, showBottomMark: showBottomMark)
    }
}

private final class SidebarOpenEndView: SidebarReusableRowView {
    private let insertionLayer = CALayer()
    private var lastShowTopMark = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        insertionLayer.isHidden = true
        layer?.addSublayer(insertionLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if lastShowTopMark {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            insertionLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 2)
            CATransaction.commit()
        }
    }

    func configure(palette: ChromePalette, showTopMark: Bool) {
        rowID = "drop:openEnd"
        lastShowTopMark = showTopMark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insertionLayer.isHidden = !showTopMark
        if showTopMark {
            insertionLayer.backgroundColor = nsCGColor(palette.accent)
            insertionLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 2)
        }
        CATransaction.commit()
    }
}

// MARK: - Main Reusable AppKit Container

final class FlippedContainerNSView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
}

final class AppKitSidebarTreeNSView: NSView {
    #if VERTICAL_ISOLATED_BUILD
    static weak var qaLatestInstance: AppKitSidebarTreeNSView?
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    private var scrollViewFrameProvider: () -> CGRect
    private var snapshot: AppKitSidebarSnapshot
    private var callbacks: AppKitSidebarOutlineCallbacks
    private var currentLayout: SidebarTreeComputedLayout
    private var lastAppliedSpaceID: String
    private var animGeneration: Int = 0
    private var isRelayingOutForBounds = false

    // Content hierarchy: [backdrops -> selectionPill -> hoverGlass -> rows -> drag]
    private let contentContainer = FlippedContainerNSView()
    private let backdropContainer = FlippedContainerNSView()
    private let selectionPill = SidebarSelectionPillView(frame: .zero)
    private let hoverGlass = SidebarHoverGlassView(frame: .zero)
    private let rowsContainer = FlippedContainerNSView()

    // Active & exiting items keyed by ID
    private var activeTabCells: [String: SidebarTabCellView] = [:]
    private var activeFolderCells: [String: SidebarFolderCellView] = [:]
    private var activeHeaderCells: [String: SidebarHeaderRowView] = [:]
    private var activeNewTabCell: SidebarNewTabRowView?
    private var activeOpenEndCell: SidebarOpenEndView?
    private var activeBackdrops: [String: SidebarFolderBackdropView] = [:]
    private var exitingCells: [SidebarReusableRowView] = []
    private var exitingBackdrops: [SidebarFolderBackdropView] = []

    // Reuse pools
    private var tabCellPool: [SidebarTabCellView] = []
    private var folderCellPool: [SidebarFolderCellView] = []
    private var headerCellPool: [SidebarHeaderRowView] = []
    private var backdropPool: [SidebarFolderBackdropView] = []

    // Pointer / Hover / Drag tracking
    private var trackingArea: NSTrackingArea?
    private var hoveredRowID: String?
    private var pressedRowID: String?
    private var pressedWindowPoint: NSPoint = .zero
    private var pressedIsTab: Bool = false
    private var pressedFolderModel: SidebarGroup?
    private var draggingTabIDLocal: String?
    private var draggingFolderLocal: SidebarGroup?
    private var dragEscapeMonitor: Any?

    init(snapshot: AppKitSidebarSnapshot, callbacks: AppKitSidebarOutlineCallbacks, scrollViewFrameProvider: @escaping () -> CGRect = { .zero }) {
        self.snapshot = snapshot
        self.callbacks = callbacks
        self.scrollViewFrameProvider = scrollViewFrameProvider
        self.lastAppliedSpaceID = snapshot.spaceID
        self.currentLayout = SidebarTreeComputedLayout.build(for: snapshot, width: snapshot.containerWidth)
        super.init(frame: CGRect(x: 0, y: 0, width: snapshot.containerWidth, height: currentLayout.totalHeight))
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = false

        [contentContainer, backdropContainer, rowsContainer].forEach { v in
            v.wantsLayer = true
            v.layer?.isGeometryFlipped = true
            v.autoresizingMask = [.width, .height]
        }
        contentContainer.frame = bounds
        backdropContainer.frame = bounds
        rowsContainer.frame = bounds
        addSubview(contentContainer)
        contentContainer.addSubview(backdropContainer)
        contentContainer.addSubview(selectionPill)
        contentContainer.addSubview(hoverGlass)
        contentContainer.addSubview(rowsContainer)
        selectionPill.isHidden = true
        hoverGlass.isHidden = true

        reconcileLayout(from: nil, spaceChanged: false)
        #if VERTICAL_ISOLATED_BUILD
        Self.qaLatestInstance = self
        #endif
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        removeDragEscapeMonitor()
    }

    func preferredContentHeight(forWidth width: CGFloat) -> CGFloat {
        let w = max(1, width)
        if abs(currentLayout.width - w) <= 0.5 {
            return currentLayout.totalHeight
        }
        return SidebarTreeComputedLayout.build(for: snapshot, width: w).totalHeight
    }

    override func layout() {
        super.layout()
        guard !isRelayingOutForBounds, bounds.width > 1, abs(bounds.width - currentLayout.width) > 0.5 else { return }
        isRelayingOutForBounds = true
        defer { isRelayingOutForBounds = false }
        let oldLayout = currentLayout
        let nextLayout = SidebarTreeComputedLayout.build(for: snapshot, width: bounds.width)
        self.currentLayout = nextLayout
        if abs(oldLayout.totalHeight - nextLayout.totalHeight) > 0.5 {
            invalidateIntrinsicContentSize()
        }
        reconcileLayout(from: (snapshot, oldLayout), spaceChanged: false)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: currentLayout.totalHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Incremental Update & Animation

    func apply(snapshot next: AppKitSidebarSnapshot, callbacks nextCallbacks: AppKitSidebarOutlineCallbacks, scrollViewFrameProvider nextProvider: @escaping () -> CGRect) {
        let oldSnapshot = self.snapshot
        self.snapshot = next
        self.callbacks = nextCallbacks
        self.scrollViewFrameProvider = nextProvider
        #if VERTICAL_ISOLATED_BUILD
        if self.window != nil && (Self.qaLatestInstance?.window == nil || !next.isCompact || Self.qaLatestInstance == nil) {
            Self.qaLatestInstance = self
        }
        #endif

        let targetW = next.containerWidth > 1 ? next.containerWidth : (bounds.width > 1 ? bounds.width : 1)
        let widthChanged = abs(currentLayout.width - targetW) > 0.5
        if next.isContentEqual(to: oldSnapshot) && !widthChanged {
            return
        }

        if !widthChanged, next.isStructuralEqual(to: oldSnapshot) {
            applySelectionOnlyChange(from: oldSnapshot, to: next)
            return
        }

        let spaceChanged = next.spaceID != lastAppliedSpaceID
        if spaceChanged {
            lastAppliedSpaceID = next.spaceID
            hoveredRowID = nil
            hoverGlass.isHidden = true
        }

        let oldLayout = currentLayout
        let nextLayout = SidebarTreeComputedLayout.build(for: next, width: targetW)
        self.currentLayout = nextLayout

        if abs(oldLayout.totalHeight - nextLayout.totalHeight) > 0.5 {
            invalidateIntrinsicContentSize()
        }

        reconcileLayout(from: (oldSnapshot, oldLayout), spaceChanged: spaceChanged)
    }

    private func applySelectionOnlyChange(from oldSnapshot: AppKitSidebarSnapshot, to next: AppKitSidebarSnapshot) {
        let changedTabIDs = [oldSnapshot.activeTabID, next.activeTabID]
        var nextPillRect: CGRect?
        for tid in Set(changedTabIDs) {
            let rowID = "tab:\(tid)"
            guard let cell = activeTabCells[rowID],
                  let row = currentLayout.rows.first(where: { $0.id == rowID }),
                  case .tab(let tab, _, let indent, _) = row.kind else { continue }
            let isActive = (tid == next.activeTabID)
            let isHovered = (hoveredRowID == rowID) && (next.draggingTabID == nil)
            let dropEdge: TabDropEdge? = {
                if case .tab(let hitID, _) = next.activeDropZone, hitID == tab.id { return next.activeTabEdge }
                return nil
            }()
            cell.configure(
                rowID: rowID,
                tab: tab,
                indent: indent,
                isActive: isActive,
                isHovered: isHovered,
                isDraggingSource: next.draggingTabID == tab.id,
                dropEdge: dropEdge,
                snapshot: next
            )
            if isActive {
                nextPillRect = sidebarRowSurfaceRect(
                    rowFrame: row.frame,
                    indent: indent,
                    isCompact: next.isCompact,
                    isFloatingRail: next.isFloatingRail
                )
            }
        }

        let changedFolderIDs = oldSnapshot.projection.activeFolderIDs.symmetricDifference(next.projection.activeFolderIDs)
        for fid in changedFolderIDs {
            let rowID = "folder:\(fid)"
            guard let cell = activeFolderCells[rowID],
                  let row = currentLayout.rows.first(where: { $0.id == rowID }),
                  case .folder(let folder, _, _, let indent, let closedTint) = row.kind else { continue }
            let targeted = next.draggingFolderID != folder.id && next.activeDropZone == .group(folder.id)
            cell.configure(
                rowID: rowID,
                folder: folder,
                indent: indent,
                selected: next.projection.activeFolderIDs.contains(fid),
                targeted: targeted,
                closedTint: closedTint,
                isEditing: next.editingFolderID == fid,
                editingText: next.editingFolderText,
                snapshot: next,
                onCommitRename: { [weak self] id, name, save in self?.callbacks.onFinishRenaming(id, name, save) }
            )
        }

        if let nextPillRect {
            let wasHidden = selectionPill.isHidden
            selectionPill.updateAppearance(palette: next.palette, cornerRadius: next.isCompact ? 7.5 : 8, isFloatingRail: next.isFloatingRail)
            selectionPill.isHidden = false
            let animate = !wasHidden && !next.reduceMotion && next.draggingTabID == nil
            selectionPill.animateFrame(to: nextPillRect, animated: animate)
        } else {
            selectionPill.isHidden = true
        }
    }

    private func reconcileLayout(from previous: (AppKitSidebarSnapshot, SidebarTreeComputedLayout)?, spaceChanged: Bool) {
        let reduceMotion = snapshot.reduceMotion
        animGeneration &+= 1
        let gen = animGeneration

        let folderRevealChanged: Set<String> = {
            guard !spaceChanged, let prev = previous else { return [] }
            var changed = Set<String>()
            for (fid, collapsed) in currentLayout.folderCollapsedState {
                if let oldCollapsed = prev.1.folderCollapsedState[fid], oldCollapsed != collapsed {
                    changed.insert(fid)
                }
            }
            return changed
        }()

        let oldRowFrames: [String: CGRect] = Dictionary(uniqueKeysWithValues: (previous?.1.rows ?? []).map { ($0.id, $0.frame) })
        let oldBackdropFrames: [String: CGRect] = Dictionary(uniqueKeysWithValues: (previous?.1.backdrops ?? []).map { ($0.folderID, $0.frame) })

        var nextTabCells: [String: SidebarTabCellView] = [:]
        var nextFolderCells: [String: SidebarFolderCellView] = [:]
        var nextHeaderCells: [String: SidebarHeaderRowView] = [:]
        var nextBackdrops: [String: SidebarFolderBackdropView] = [:]

        let isPureHorizontalResize = previous.map { prev in
            prev.0.isCompact != snapshot.isCompact || abs(prev.1.width - currentLayout.width) > 0.5
        } ?? false
        let modeChanged = previous.map { $0.0.isCompact != snapshot.isCompact } ?? false

        func purgeAllExiting() {
            for c in exitingCells {
                c.layer?.removeAllAnimations()
                if let t = c as? SidebarTabCellView {
                    t.prepareForReuse()
                    tabCellPool.append(t)
                } else if let f = c as? SidebarFolderCellView {
                    f.prepareForReuse()
                    folderCellPool.append(f)
                } else if let h = c as? SidebarHeaderRowView {
                    headerCellPool.append(h)
                }
                c.isHidden = true
            }
            exitingCells.removeAll(keepingCapacity: true)
            for b in exitingBackdrops {
                b.layer?.removeAllAnimations()
                b.isHidden = true
                b.alphaValue = 1.0
                backdropPool.append(b)
            }
            exitingBackdrops.removeAll(keepingCapacity: true)
        }

        // Pre-retire previous space cells to pools so incoming space reuses existing views immediately
        if spaceChanged {
            purgeAllExiting()
            for (_, c) in activeTabCells {
                c.prepareForReuse()
                c.isHidden = true
                tabCellPool.append(c)
            }
            activeTabCells.removeAll(keepingCapacity: true)
            for (_, c) in activeFolderCells {
                c.prepareForReuse()
                c.isHidden = true
                folderCellPool.append(c)
            }
            activeFolderCells.removeAll(keepingCapacity: true)
            for (_, c) in activeHeaderCells {
                c.isHidden = true
                headerCellPool.append(c)
            }
            activeHeaderCells.removeAll(keepingCapacity: true)
            for (_, b) in activeBackdrops {
                b.isHidden = true
                backdropPool.append(b)
            }
            activeBackdrops.removeAll(keepingCapacity: true)
        } else if modeChanged {
            purgeAllExiting()
        }

        // Helper for space transition container slide
        if spaceChanged && !reduceMotion {
            let forward = snapshot.spaceTransitionDirection >= 0
            let shift = max(120, currentLayout.width)
            let startX: CGFloat = forward ? shift : -shift
            contentContainer.layer?.removeAnimation(forKey: "spaceSlide")
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = startX
            slide.toValue = 0
            slide.duration = 0.24
            slide.timingFunction = pathTimingFunction()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.24
            fade.timingFunction = pathTimingFunction()
            contentContainer.layer?.add(slide, forKey: "spaceSlide")
            contentContainer.layer?.add(fade, forKey: "spaceFade")
        }

        // Reconcile Backdrops
        for spec in currentLayout.backdrops {
            let view: SidebarFolderBackdropView
            let isNew: Bool
            if let existing = activeBackdrops.removeValue(forKey: spec.folderID) {
                view = existing
                isNew = false
            } else if let idx = exitingBackdrops.firstIndex(where: { $0.folderID == spec.folderID }) {
                view = exitingBackdrops.remove(at: idx)
                view.layer?.removeAllAnimations()
                view.alphaValue = 1.0
                isNew = false
            } else {
                view = backdropPool.popLast() ?? SidebarFolderBackdropView(frame: spec.frame)
                backdropContainer.addSubview(view)
                isNew = true
            }
            view.configure(spec: spec)
            view.isHidden = false
            if isNew || spaceChanged {
                view.frame = spec.frame
                if !spaceChanged && !reduceMotion && folderRevealChanged.contains(spec.folderID) {
                    view.alphaValue = 0
                    if let folderRowFrame = currentLayout.rows.first(where: { $0.id == "folder:\(spec.folderID)" })?.frame {
                        view.frame = CGRect(x: spec.frame.minX, y: spec.frame.minY, width: spec.frame.width, height: folderRowFrame.height)
                    }
                } else {
                    view.alphaValue = 1
                }
            }
            nextBackdrops[spec.folderID] = view
        }

        // Handle removed backdrops
        for (fid, oldBackdrop) in activeBackdrops {
            if !spaceChanged && !reduceMotion && folderRevealChanged.contains(fid),
               let collapsedRow = currentLayout.rows.first(where: { $0.id == "folder:\(fid)" }) {
                exitingBackdrops.append(oldBackdrop)
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = pathTimingFunction()
                    oldBackdrop.animator().frame = CGRect(
                        x: oldBackdrop.frame.minX,
                        y: collapsedRow.frame.minY,
                        width: oldBackdrop.frame.width,
                        height: collapsedRow.frame.height
                    )
                    oldBackdrop.animator().alphaValue = 0
                }, completionHandler: { [weak self, weak oldBackdrop] in
                    guard let self, let oldBackdrop, self.exitingBackdrops.contains(where: { $0 === oldBackdrop }) else { return }
                    self.exitingBackdrops.removeAll { $0 === oldBackdrop }
                    oldBackdrop.isHidden = true
                    self.backdropPool.append(oldBackdrop)
                })
            } else {
                oldBackdrop.isHidden = true
                backdropPool.append(oldBackdrop)
            }
        }
        activeBackdrops = nextBackdrops

        // Reconcile Rows
        var insertedRows: [(SidebarReusableRowView, CGRect)] = []
        var shiftedRows: [(SidebarReusableRowView, CGRect)] = []
        var activeTabTargetRect: CGRect?
        var hoverTargetInfo: (frame: CGRect, radius: CGFloat, active: Bool)?

        for row in currentLayout.rows {
            let revealedByFolderToggle = row.ancestorFolderIDs.contains { folderRevealChanged.contains($0) }
            switch row.kind {
            case .pinnedHeader(let count, let expanded):
                let cell = dequeueOrAdoptHeader(id: row.id, frame: row.frame, existing: &activeHeaderCells)
                cell.frame.size = row.frame.size
                cell.configurePinned(
                    count: count,
                    expanded: expanded,
                    palette: snapshot.palette,
                    showBottomMark: snapshot.activeDropZone == .pinnedSection
                )
                nextHeaderCells[row.id] = cell
                classifyRowMotion(cell: cell, target: row.frame, oldFrame: oldRowFrames[row.id], revealedByFolder: revealedByFolderToggle, spaceChanged: spaceChanged, inserted: &insertedRows, shifted: &shiftedRows)

            case .openHeader(let hasOpenTabs, let extraTopPad):
                let cell = dequeueOrAdoptHeader(id: row.id, frame: row.frame, existing: &activeHeaderCells)
                cell.frame.size = row.frame.size
                let showTop: Bool = {
                    if snapshot.projection.pinnedAtRoot.isEmpty, snapshot.activeDropZone == .pinnedSection { return true }
                    return false
                }()
                cell.configureOpen(hasOpenTabs: hasOpenTabs, extraTopPad: extraTopPad, palette: snapshot.palette, showTopMark: showTop)
                nextHeaderCells[row.id] = cell
                classifyRowMotion(cell: cell, target: row.frame, oldFrame: oldRowFrames[row.id], revealedByFolder: revealedByFolderToggle, spaceChanged: spaceChanged, inserted: &insertedRows, shifted: &shiftedRows)

            case .newTab:
                let cell = activeNewTabCell ?? SidebarNewTabRowView(frame: row.frame)
                if activeNewTabCell == nil {
                    rowsContainer.addSubview(cell)
                    activeNewTabCell = cell
                }
                cell.isHidden = false
                if spaceChanged || oldRowFrames[row.id] == nil {
                    cell.frame = row.frame
                } else {
                    cell.frame.size = row.frame.size
                }
                cell.configure(snapshot: snapshot, showBottomMark: snapshot.activeDropZone == .openTop)
                if !spaceChanged, let oldF = oldRowFrames[row.id], abs(oldF.minY - row.frame.minY) > 0.5 || abs(oldF.width - row.frame.width) > 0.5 {
                    shiftedRows.append((cell, row.frame))
                } else {
                    cell.frame = row.frame
                }

            case .folder(let folder, _, let selected, let indent, let closedTint):
                let cell = dequeueOrAdoptFolder(id: row.id, frame: row.frame, existing: &activeFolderCells)
                cell.frame.size = row.frame.size
                let targeted = snapshot.draggingFolderID != folder.id && snapshot.activeDropZone == .group(folder.id)
                let isEditing = snapshot.editingFolderID == folder.id
                cell.configure(
                    rowID: row.id,
                    folder: folder,
                    indent: indent,
                    selected: selected,
                    targeted: targeted,
                    closedTint: closedTint,
                    isEditing: isEditing,
                    editingText: snapshot.editingFolderText,
                    snapshot: snapshot,
                    onCommitRename: { [weak self] id, name, save in
                        self?.callbacks.onFinishRenaming(id, name, save)
                    }
                )
                nextFolderCells[row.id] = cell
                classifyRowMotion(cell: cell, target: row.frame, oldFrame: oldRowFrames[row.id], revealedByFolder: revealedByFolderToggle, spaceChanged: spaceChanged, inserted: &insertedRows, shifted: &shiftedRows)

            case .tab(let tab, _, let indent, let isActive):
                let cell = dequeueOrAdoptTab(id: row.id, frame: row.frame, existing: &activeTabCells)
                let isHovered = (hoveredRowID == row.id) && (snapshot.draggingTabID == nil)
                let dropEdge: TabDropEdge? = {
                    if case .tab(let hitID, _) = snapshot.activeDropZone, hitID == tab.id {
                        return snapshot.activeTabEdge
                    }
                    return nil
                }()
                cell.frame.size = row.frame.size
                cell.configure(
                    rowID: row.id,
                    tab: tab,
                    indent: indent,
                    isActive: isActive,
                    isHovered: isHovered,
                    isDraggingSource: snapshot.draggingTabID == tab.id,
                    dropEdge: dropEdge,
                    snapshot: snapshot
                )
                nextTabCells[row.id] = cell
                classifyRowMotion(cell: cell, target: row.frame, oldFrame: oldRowFrames[row.id], revealedByFolder: revealedByFolderToggle, spaceChanged: spaceChanged, inserted: &insertedRows, shifted: &shiftedRows)

                let pillRect = sidebarRowSurfaceRect(
                    rowFrame: row.frame,
                    indent: indent,
                    isCompact: snapshot.isCompact,
                    isFloatingRail: snapshot.isFloatingRail
                )
                if isActive {
                    activeTabTargetRect = pillRect
                }
                if isHovered {
                    hoverTargetInfo = (pillRect, cell.hoverCornerRadius(), isActive)
                }

            case .openEnd:
                let cell = activeOpenEndCell ?? SidebarOpenEndView(frame: row.frame)
                if activeOpenEndCell == nil {
                    rowsContainer.addSubview(cell)
                    activeOpenEndCell = cell
                }
                cell.isHidden = false
                if spaceChanged || oldRowFrames[row.id] == nil {
                    cell.frame = row.frame
                } else {
                    cell.frame.size = row.frame.size
                }
                cell.configure(palette: snapshot.palette, showTopMark: snapshot.activeDropZone == .openEnd)
                if !spaceChanged, let oldF = oldRowFrames[row.id], abs(oldF.minY - row.frame.minY) > 0.5 || abs(oldF.width - row.frame.width) > 0.5 {
                    shiftedRows.append((cell, row.frame))
                } else {
                    cell.frame = row.frame
                }
            }
        }

        // Any cells remaining in old maps were removed
        var collapseExiting: [SidebarReusableRowView] = []
        func retireRemoved<C: SidebarReusableRowView>(_ map: inout [String: C], into pool: inout [C], kindAllowsAnim: Bool) {
            for (_, oldCell) in map {
                let wasHiddenByCollapse = kindAllowsAnim && !spaceChanged && !reduceMotion && !folderRevealChanged.isEmpty
                if wasHiddenByCollapse {
                    oldCell.exitingGeneration = gen
                    exitingCells.append(oldCell)
                    collapseExiting.append(oldCell)
                } else {
                    oldCell.isHidden = true
                    pool.append(oldCell)
                }
            }
        }
        retireRemoved(&activeTabCells, into: &tabCellPool, kindAllowsAnim: true)
        retireRemoved(&activeFolderCells, into: &folderCellPool, kindAllowsAnim: true)
        retireRemoved(&activeHeaderCells, into: &headerCellPool, kindAllowsAnim: false)

        activeTabCells = nextTabCells
        activeFolderCells = nextFolderCells
        activeHeaderCells = nextHeaderCells

        if currentLayout.rows.contains(where: { $0.id == "btn:newTab" }) == false {
            activeNewTabCell?.isHidden = true
        }
        if currentLayout.rows.contains(where: { $0.id == "drop:openEnd" }) == false {
            activeOpenEndCell?.isHidden = true
        }

        // Update selection pill (matchedGeometryEffect equivalent)
        if let pillTarget = activeTabTargetRect {
            let corner: CGFloat = snapshot.isCompact ? 7.5 : 8
            selectionPill.updateAppearance(palette: snapshot.palette, cornerRadius: corner, isFloatingRail: snapshot.isFloatingRail)
            let wasHidden = selectionPill.isHidden
            selectionPill.isHidden = false
            let animate = !wasHidden && !spaceChanged && !reduceMotion && snapshot.draggingTabID == nil
            selectionPill.animateFrame(to: pillTarget, animated: animate)
        } else {
            selectionPill.isHidden = true
        }

        // Shared single hover glass surface
        if let hoverTargetInfo, !snapshot.isCompact {
            hoverGlass.update(
                frame: hoverTargetInfo.frame,
                cornerRadius: hoverTargetInfo.radius,
                palette: snapshot.palette,
                reduceTransparency: snapshot.reduceTransparency,
                isActive: hoverTargetInfo.active,
                reduceMotion: reduceMotion
            )
        } else {
            hoverGlass.isHidden = true
        }

        // Animate folder expand/collapse & row shifts (220ms cubic-bezier(.22, 1, .36, 1)), plus reorder/pin vertical shifts
        let hasAnimatedChanges = !reduceMotion && !spaceChanged && !isPureHorizontalResize && (
            !insertedRows.isEmpty || !collapseExiting.isEmpty || !shiftedRows.isEmpty
        )
        if hasAnimatedChanges {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = pathTimingFunction()
                for (view, target) in insertedRows {
                    view.animator().frame = target
                    view.animator().alphaValue = 1.0
                }
                for (view, target) in shiftedRows {
                    view.animator().frame = target
                }
                for view in collapseExiting {
                    view.animator().frame = view.frame.offsetBy(dx: 0, dy: -4)
                    view.animator().alphaValue = 0.0
                }
                for (fid, view) in activeBackdrops {
                    let targetSpecFrame = currentLayout.backdrops.first(where: { $0.folderID == fid })?.frame ?? view.frame
                    if oldBackdropFrames[fid] == nil || oldBackdropFrames[fid] != targetSpecFrame || view.frame != targetSpecFrame {
                        view.animator().frame = targetSpecFrame
                        view.animator().alphaValue = 1.0
                    }
                }
            }, completionHandler: { [weak self, collapseExiting, gen] in
                guard let self else { return }
                let existingIDs = Set(self.exitingCells.map(ObjectIdentifier.init))
                var recycledIDs: Set<ObjectIdentifier> = []
                for cell in collapseExiting {
                    let objID = ObjectIdentifier(cell)
                    guard cell.exitingGeneration == gen, existingIDs.contains(objID) else { continue }
                    recycledIDs.insert(objID)
                    if let t = cell as? SidebarTabCellView {
                        t.prepareForReuse()
                        self.tabCellPool.append(t)
                    } else if let f = cell as? SidebarFolderCellView {
                        f.prepareForReuse()
                        self.folderCellPool.append(f)
                    } else if let h = cell as? SidebarHeaderRowView {
                        self.headerCellPool.append(h)
                    }
                    cell.isHidden = true
                }
                if !recycledIDs.isEmpty {
                    self.exitingCells.removeAll { recycledIDs.contains(ObjectIdentifier($0)) }
                }
            })
        } else {
            for (view, target) in insertedRows {
                view.frame = target
                view.alphaValue = 1.0
            }
            for (view, target) in shiftedRows {
                view.frame = target
            }
            for (fid, view) in activeBackdrops {
                let targetSpecFrame = currentLayout.backdrops.first(where: { $0.folderID == fid })?.frame ?? view.frame
                view.frame = targetSpecFrame
                view.alphaValue = 1.0
            }
            var recycledIDs: Set<ObjectIdentifier> = []
            for view in collapseExiting {
                recycledIDs.insert(ObjectIdentifier(view))
                if let t = view as? SidebarTabCellView {
                    t.prepareForReuse()
                    tabCellPool.append(t)
                } else if let f = view as? SidebarFolderCellView {
                    f.prepareForReuse()
                    folderCellPool.append(f)
                } else if let h = view as? SidebarHeaderRowView {
                    headerCellPool.append(h)
                }
                view.isHidden = true
            }
            if !recycledIDs.isEmpty {
                exitingCells.removeAll { recycledIDs.contains(ObjectIdentifier($0)) }
            }
        }
    }

    private func classifyRowMotion(
        cell: SidebarReusableRowView,
        target: CGRect,
        oldFrame: CGRect?,
        revealedByFolder: Bool,
        spaceChanged: Bool,
        inserted: inout [(SidebarReusableRowView, CGRect)],
        shifted: inout [(SidebarReusableRowView, CGRect)]
    ) {
        if spaceChanged {
            cell.frame = target
            cell.alphaValue = (cell as? SidebarTabCellView)?.tabModel.map { snapshot.draggingTabID == $0.id ? 0.38 : 1.0 } ?? 1.0
        } else if oldFrame == nil && revealedByFolder && !snapshot.reduceMotion {
            cell.frame = target.offsetBy(dx: 0, dy: -4)
            cell.alphaValue = 0.0
            inserted.append((cell, target))
        } else if let oldFrame, (abs(oldFrame.minY - target.minY) > 0.5 || abs(oldFrame.width - target.width) > 0.5 || abs(oldFrame.minX - target.minX) > 0.5) {
            shifted.append((cell, target))
        } else {
            cell.frame = target
        }
    }

    private func dequeueOrAdoptTab(id: String, frame: CGRect, existing: inout [String: SidebarTabCellView]) -> SidebarTabCellView {
        if let cell = existing.removeValue(forKey: id) {
            cell.isHidden = false
            return cell
        }
        if let idx = exitingCells.firstIndex(where: { $0.rowID == id }), let reused = exitingCells.remove(at: idx) as? SidebarTabCellView {
            reused.exitingGeneration = 0
            let curFrame = reused.layer?.presentation()?.frame ?? reused.frame
            reused.layer?.removeAllAnimations()
            reused.frame = curFrame
            reused.alphaValue = 1.0
            reused.isHidden = false
            return reused
        }
        let cell = tabCellPool.popLast() ?? SidebarTabCellView(frame: frame)
        cell.prepareForReuse()
        cell.frame = frame
        cell.isHidden = false
        if cell.superview !== rowsContainer { rowsContainer.addSubview(cell) }
        return cell
    }

    private func dequeueOrAdoptFolder(id: String, frame: CGRect, existing: inout [String: SidebarFolderCellView]) -> SidebarFolderCellView {
        if let cell = existing.removeValue(forKey: id) {
            cell.isHidden = false
            return cell
        }
        if let idx = exitingCells.firstIndex(where: { $0.rowID == id }), let reused = exitingCells.remove(at: idx) as? SidebarFolderCellView {
            reused.exitingGeneration = 0
            let curFrame = reused.layer?.presentation()?.frame ?? reused.frame
            reused.layer?.removeAllAnimations()
            reused.frame = curFrame
            reused.alphaValue = 1.0
            reused.isHidden = false
            return reused
        }
        let cell = folderCellPool.popLast() ?? SidebarFolderCellView(frame: frame)
        cell.prepareForReuse()
        cell.frame = frame
        cell.isHidden = false
        if cell.superview !== rowsContainer { rowsContainer.addSubview(cell) }
        return cell
    }

    private func dequeueOrAdoptHeader(id: String, frame: CGRect, existing: inout [String: SidebarHeaderRowView]) -> SidebarHeaderRowView {
        if let cell = existing.removeValue(forKey: id) {
            cell.isHidden = false
            return cell
        }
        let cell = headerCellPool.popLast() ?? SidebarHeaderRowView(frame: frame)
        cell.frame = frame
        cell.isHidden = false
        if cell.superview !== rowsContainer { rowsContainer.addSubview(cell) }
        return cell
    }

    // MARK: - Pointer, Hover, Drag & Drop, Context Menu

    private func rowAt(localPoint: CGPoint) -> SidebarTreeRowLayout? {
        currentLayout.rows.first(where: { $0.frame.contains(localPoint) })
    }

    private func liveScrollViewFrame() -> CGRect {
        let live = scrollViewFrameProvider()
        return live.isEmpty ? snapshot.scrollViewFrameInSidebar : live
    }

    private func sidebarPoint(fromWindowPoint winPt: NSPoint) -> CGPoint {
        appKitSidebarPoint(fromWindowPoint: winPt, view: self, scrollViewFrameInSidebar: liveScrollViewFrame())
    }

    private func localPoint(fromSidebarPoint sidebarPt: CGPoint) -> CGPoint {
        guard let scrollView = enclosingScrollView else {
            return sidebarPt
        }
        let sv = liveScrollViewFrame()
        let relX = sidebarPt.x - sv.minX
        let relY = sidebarPt.y - sv.minY
        let topLeftLocal = scrollView.isFlipped ? scrollView.bounds.origin : CGPoint(x: scrollView.bounds.minX, y: scrollView.bounds.maxY)
        let scrollTopLeftWin = scrollView.convert(topLeftLocal, to: nil)
        let appkitWinPt = NSPoint(x: scrollTopLeftWin.x + relX, y: scrollTopLeftWin.y - relY)
        return convert(appkitWinPt, from: nil)
    }

    func hitTestDropZone(atSidebarPoint pointInSidebar: CGPoint, draggedID: String, isFolderDrag: Bool) -> (SidebarDropZoneID, TabDropEdge)? {
        let localPt = localPoint(fromSidebarPoint: pointInSidebar)
        guard localPt.x >= -8 && localPt.x <= bounds.width + 8 else { return nil }
        guard let row = currentLayout.rows.first(where: { localPt.y >= $0.frame.minY && localPt.y <= $0.frame.maxY }) else {
            if let endRow = currentLayout.rows.last(where: { $0.id == "drop:openEnd" }), localPt.y >= endRow.frame.minY {
                return (.openEnd, .top)
            }
            return nil
        }

        if isFolderDrag {
            switch row.kind {
            case .folder(let folder, _, _, _, _):
                if !snapshot.groups.folderPath(to: folder.id).contains(where: { $0.id == draggedID }) {
                    return (.group(folder.id), .top)
                }
                return nil
            case .openEnd:
                return (.openEnd, .top)
            default:
                return nil
            }
        }

        switch row.kind {
        case .tab(let tab, _, _, _):
            guard tab.id != draggedID else { return nil }
            let edge: TabDropEdge = localPt.y >= row.frame.midY ? .bottom : .top
            return (.tab(id: tab.id, pinned: tab.isPinned), edge)
        case .folder(let folder, _, _, _, _):
            return (.group(folder.id), .top)
        case .pinnedHeader:
            return (.pinnedSection, .top)
        case .openHeader:
            return (snapshot.projection.pinnedAtRoot.isEmpty ? .pinnedSection : .openTop, .top)
        case .newTab:
            return (.openTop, .top)
        case .openEnd:
            return (.openEnd, .top)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateHover(at: pt)
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(at: nil)
    }

    private func updateHover(at localPt: CGPoint?) {
        let nextRow: SidebarTreeRowLayout? = localPt.flatMap { rowAt(localPoint: $0) }
        let nextID: String? = nextRow.flatMap { row in
            if case .tab = row.kind { return row.id }
            return nil
        }
        guard nextID != hoveredRowID else { return }

        if let prevID = hoveredRowID, let prevCell = activeTabCells[prevID], let prevTab = prevCell.tabModel {
            callbacks.onCancelHoverPreview(prevTab.id)
            updateTabCellHoverVisual(prevCell, hovered: false)
        }

        hoveredRowID = nextID
        if let nextID, let nextCell = activeTabCells[nextID], let nextTab = nextCell.tabModel {
            updateTabCellHoverVisual(nextCell, hovered: true)
            if !snapshot.isCompact {
                hoverGlass.update(
                    frame: sidebarRowSurfaceRect(
                        rowFrame: nextCell.frame,
                        indent: nextCell.indent,
                        isCompact: snapshot.isCompact,
                        isFloatingRail: snapshot.isFloatingRail
                    ),
                    cornerRadius: nextCell.hoverCornerRadius(),
                    palette: snapshot.palette,
                    reduceTransparency: snapshot.reduceTransparency,
                    isActive: snapshot.activeTabID == nextTab.id,
                    reduceMotion: snapshot.reduceMotion
                )
            } else {
                hoverGlass.isHidden = true
            }
            if let anchor = nextCell.anchorGlobalRectInWindow() {
                callbacks.onRequestHoverPreview(nextTab.id, anchor)
            }
        } else {
            hoverGlass.isHidden = true
        }
    }

    private func updateTabCellHoverVisual(_ cell: SidebarTabCellView, hovered: Bool) {
        guard let tab = cell.tabModel else { return }
        let dropEdge: TabDropEdge? = {
            if case .tab(let id, _) = snapshot.activeDropZone, id == tab.id { return snapshot.activeTabEdge }
            return nil
        }()
        cell.configure(
            rowID: cell.rowID,
            tab: tab,
            indent: cell.indent,
            isActive: snapshot.activeTabID == tab.id,
            isHovered: hovered,
            isDraggingSource: snapshot.draggingTabID == tab.id,
            dropEdge: dropEdge,
            snapshot: snapshot
        )
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pressedWindowPoint = event.locationInWindow
        pressedRowID = nil
        pressedIsTab = false
        pressedFolderModel = nil
        draggingTabIDLocal = nil
        draggingFolderLocal = nil

        guard let row = rowAt(localPoint: pt) else { return }
        pressedRowID = row.id
        switch row.kind {
        case .tab:
            pressedIsTab = true
            activeTabCells[row.id]?.setPressed(true, reduceMotion: snapshot.reduceMotion)
        case .folder(let folder, _, _, _, _):
            pressedFolderModel = folder
        default:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let winPt = event.locationInWindow
        let dist = hypot(winPt.x - pressedWindowPoint.x, winPt.y - pressedWindowPoint.y)
        guard dist >= 5 else { return }

        if pressedIsTab, let pressedRowID, let cell = activeTabCells[pressedRowID], let tab = cell.tabModel {
            if draggingTabIDLocal == nil {
                draggingTabIDLocal = tab.id
                cell.setPressed(false, reduceMotion: snapshot.reduceMotion)
                callbacks.onCancelHoverPreview(tab.id)
                installDragEscapeMonitor()
            }
            let sbPt = sidebarPoint(fromWindowPoint: winPt)
            callbacks.onSidebarDragChanged(tab.id, sbPt)
        } else if let folder = pressedFolderModel {
            if draggingFolderLocal == nil {
                draggingFolderLocal = folder
                installDragEscapeMonitor()
            }
            let sbPt = sidebarPoint(fromWindowPoint: winPt)
            callbacks.onSidebarFolderDragChanged(folder.id, sbPt)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let pid = pressedRowID {
            activeTabCells[pid]?.setPressed(false, reduceMotion: snapshot.reduceMotion)
        }
        defer {
            pressedRowID = nil
            pressedIsTab = false
            pressedFolderModel = nil
            draggingTabIDLocal = nil
            draggingFolderLocal = nil
            removeDragEscapeMonitor()
        }

        if let draggingTabIDLocal {
            let sbPt = sidebarPoint(fromWindowPoint: event.locationInWindow)
            callbacks.onSidebarDragChanged(draggingTabIDLocal, sbPt)
            callbacks.onSidebarDragEnded(draggingTabIDLocal)
            return
        }
        if let draggingFolderLocal {
            let sbPt = sidebarPoint(fromWindowPoint: event.locationInWindow)
            callbacks.onSidebarFolderDragEnded(draggingFolderLocal, sbPt)
            return
        }

        let pt = convert(event.locationInWindow, from: nil)
        guard let pressedRowID, let row = rowAt(localPoint: pt), row.id == pressedRowID else { return }

        switch row.kind {
        case .pinnedHeader:
            callbacks.onTogglePinnedExpanded()
        case .openHeader:
            if let cell = activeHeaderCells[row.id] {
                let localPt = convert(pt, to: cell)
                if cell.isClearButtonHit(at: localPt) {
                    callbacks.onClearTabs()
                }
            }
        case .newTab:
            callbacks.onNewTab()
        case .folder(let folder, _, _, _, _):
            if snapshot.editingFolderID != folder.id {
                callbacks.onToggleGroup(folder.id)
            }
        case .tab(let tab, _, _, _):
            if let cell = activeTabCells[row.id] {
                let localPt = convert(pt, to: cell)
                switch cell.hitRegion(at: localPt, hovered: hoveredRowID == row.id) {
                case .audio: callbacks.onToggleMute(tab.id)
                case .pin: callbacks.onPinTab(tab.id)
                case .close: callbacks.onCloseTab(tab.id)
                case .body: callbacks.onSelectTab(tab.id)
                }
            }
        case .openEnd:
            break
        }
    }

    private func installDragEscapeMonitor() {
        guard dragEscapeMonitor == nil else { return }
        dragEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.draggingTabIDLocal = nil
                self?.draggingFolderLocal = nil
                self?.callbacks.onSidebarDragCancelled()
                self?.removeDragEscapeMonitor()
                return nil
            }
            return event
        }
    }

    private func removeDragEscapeMonitor() {
        if let dragEscapeMonitor { NSEvent.removeMonitor(dragEscapeMonitor) }
        dragEscapeMonitor = nil
    }

    // MARK: - Native NSMenu Context Menus

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let row = rowAt(localPoint: pt) else { return nil }
        switch row.kind {
        case .tab(let tab, _, _, _):
            return buildTabMenu(for: tab)
        case .folder(let folder, _, _, _, _):
            return buildFolderMenu(for: folder)
        case .newTab:
            guard !snapshot.privateBrowsing else { return nil }
            let menu = NSMenu()
            menu.addItem(makeMenuItem(tr("Crear grupo…")) { [weak self] in
                if let id = self?.callbacks.onCreateGroup("group", nil),
                   let folder = self?.snapshot.groups.first(where: { $0.id == id }),
                   self?.snapshot.isCompact == false {
                    self?.callbacks.onBeginRenaming(folder)
                }
            })
            menu.addItem(makeMenuItem(tr("Crear carpeta…")) { [weak self] in
                if let id = self?.callbacks.onCreateGroup("folder", nil),
                   let folder = self?.snapshot.groups.first(where: { $0.id == id }),
                   self?.snapshot.isCompact == false {
                    self?.callbacks.onBeginRenaming(folder)
                }
            })
            menu.addItem(.separator())
            menu.addItem(makeMenuItem(tr("Group Tabs by Domain")) { [weak self] in self?.callbacks.onAutoGroupTabs() })
            menu.addItem(makeMenuItem(tr("Open Tab Archive")) { [weak self] in self?.callbacks.onOpenTabArchive() })
            return menu
        default:
            return nil
        }
    }

    private func buildTabMenu(for tab: TabModel) -> NSMenu {
        let menu = NSMenu()
        let windowID = snapshot.tabDragWindowID
        if let url = URL(string: tab.url), ["http", "https"].contains(url.scheme ?? "") {
            menu.addItem(makeMenuItem(tr("Rename Tab…")) { [weak self] in self?.callbacks.onRenameTab(tab.id) })
            menu.addItem(makeMenuItem(tr("Abrir en Glance")) { [weak self] in self?.callbacks.onPreview(tab.url, false) })
            menu.addItem(makeMenuItem(tr("Abrir en Float")) { [weak self] in self?.callbacks.onPreview(tab.url, true) })
        }
        menu.addItem(makeMenuItem(tr("Duplicar pestaña")) { [weak self] in self?.callbacks.onDuplicate(tab.id) })
        menu.addItem(makeMenuItem(tab.isPinned ? tr("Desfijar pestaña") : tr("Fijar pestaña")) { [weak self] in self?.callbacks.onPinTab(tab.id) })
        if tab.hasAudioPlaying || tab.isMuted {
            menu.addItem(makeMenuItem(tab.isMuted ? tr("Activar sonido de la pestaña") : tr("Silenciar pestaña")) { [weak self] in
                self?.callbacks.onToggleMute(tab.id)
            })
        }
        if !["vertical://newtab", "vertical://settings", "vertical://cards"].contains(tab.url) {
            let action = SidebarHibernationAction(windowID: windowID, spaceID: tab.spaceId,
                                                  tabID: tab.id, hibernate: !tab.isDiscarded)
            menu.addItem(makeMenuItem(tr(tab.isDiscarded ? "Wake Tab" : "Hibernar pestaña")) { action.post() })
        }
        let allowedGroups = (!snapshot.privateBrowsing && tab.url != "vertical://settings") ? snapshot.groups : []
        if !allowedGroups.isEmpty {
            let sub = NSMenu()
            for group in allowedGroups where group.id != tab.groupID {
                let path = allowedGroups.folderPath(to: group.id).map(\.name).joined(separator: " / ")
                sub.addItem(makeMenuItem(path) { [weak self] in self?.callbacks.onMoveToGroup(tab.id, group.id) })
            }
            if tab.groupID != nil {
                sub.addItem(makeMenuItem(tr("Sacar de la carpeta o grupo")) { [weak self] in self?.callbacks.onMoveToGroup(tab.id, nil) })
            }
            let item = NSMenuItem(title: tr("Mover a carpeta o grupo"), action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }
        if snapshot.spaces.count > 1 {
            let sub = NSMenu()
            for space in snapshot.spaces where space.id != tab.spaceId {
                sub.addItem(makeMenuItem(space.name) { [weak self] in self?.callbacks.onMoveToSpace(tab.id, space.id) })
            }
            let item = NSMenuItem(title: tr("Mover a Espacio"), action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }
        menu.addItem(makeMenuItem(tr("Añadir a favoritos")) { [weak self] in self?.callbacks.onSaveFavorite(tab.id) })
        menu.addItem(makeMenuItem(tr("Cerrar pestaña")) { [weak self] in self?.callbacks.onCloseTab(tab.id) })
        return menu
    }

    private func buildFolderMenu(for folder: SidebarGroup) -> NSMenu {
        let menu = NSMenu()
        if !snapshot.isCompact {
            menu.addItem(makeMenuItem(tr("Renombrar")) { [weak self] in self?.callbacks.onBeginRenaming(folder) })
            menu.addItem(makeMenuItem(tr("Nueva subcarpeta")) { [weak self] in
                if folder.isCollapsed { self?.callbacks.onToggleGroup(folder.id) }
                if let id = self?.callbacks.onCreateGroup("folder", folder.id),
                   let created = self?.snapshot.groups.first(where: { $0.id == id }) {
                    self?.callbacks.onBeginRenaming(created)
                }
            })
        }
        let moveSub = NSMenu()
        moveSub.addItem(makeMenuItem(tr("Nivel principal")) { [weak self] in self?.callbacks.onMoveGroup(folder.id, nil) })
        for candidate in snapshot.groups where !snapshot.groups.folderPath(to: candidate.id).contains(where: { $0.id == folder.id }) {
            let path = snapshot.groups.folderPath(to: candidate.id).map(\.name).joined(separator: " / ")
            moveSub.addItem(makeMenuItem(path) { [weak self] in self?.callbacks.onMoveGroup(folder.id, candidate.id) })
        }
        let moveItem = NSMenuItem(title: tr("Mover a carpeta"), action: nil, keyEquivalent: "")
        moveItem.submenu = moveSub
        menu.addItem(moveItem)

        let colorSub = NSMenu()
        let defItem = makeMenuItem(tr("Predeterminado")) { [weak self] in self?.callbacks.onSetGroupColor(folder.id, nil) }
        if folder.color == nil { defItem.state = .on }
        colorSub.addItem(defItem)
        colorSub.addItem(.separator())
        for c in SidebarGroup.folderColorPalette {
            let title = folder.color?.uppercased() == c.hex.uppercased() ? "✓ \(c.name)" : c.name
            let ci = makeMenuItem(title) { [weak self] in self?.callbacks.onSetGroupColor(folder.id, c.hex) }
            ci.image = SidebarFolderSwatch.image(hex: c.hex)
            colorSub.addItem(ci)
        }
        let colorItem = NSMenuItem(title: tr("Color de carpeta"), action: nil, keyEquivalent: "")
        colorItem.submenu = colorSub
        menu.addItem(colorItem)

        menu.addItem(makeMenuItem(tr("Copiar todos los enlaces")) { [weak self] in self?.callbacks.onCopyGroupLinks(folder.id) })
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(tr("Eliminar carpeta o grupo")) { [weak self] in self?.callbacks.onDeleteGroup(folder.id) })
        return menu
    }

    private final class ClosureMenuItem: NSMenuItem {
        private let handler: () -> Void
        init(title: String, handler: @escaping () -> Void) {
            self.handler = handler
            super.init(title: title, action: #selector(trigger), keyEquivalent: "")
            self.target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc private func trigger() { handler() }
    }

    private func makeMenuItem(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title, handler: handler)
    }

    // MARK: - Accessibility (VoiceOver)

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityChildren() -> [Any]? {
        currentLayout.rows.compactMap { row -> NSAccessibilityElement? in
            switch row.kind {
            case .tab(let tab, _, _, _):
                let el = SidebarActionAccessibilityElement(
                    parent: self,
                    role: .button,
                    label: tab.title.isEmpty ? tr("Nueva pestaña") : tab.title,
                    value: nil,
                    frameInParent: row.frame
                ) { [weak self] in self?.callbacks.onSelectTab(tab.id) }
                return el
            case .folder(let folder, _, _, _, _):
                let el = SidebarActionAccessibilityElement(
                    parent: self,
                    role: .button,
                    label: folder.name,
                    value: folder.isCollapsed ? tr("Contraída") : tr("Expandida"),
                    frameInParent: row.frame
                ) { [weak self] in self?.callbacks.onToggleGroup(folder.id) }
                return el
            case .newTab:
                return SidebarActionAccessibilityElement(
                    parent: self,
                    role: .button,
                    label: tr("Nueva pestaña"),
                    value: nil,
                    frameInParent: row.frame
                ) { [weak self] in self?.callbacks.onNewTab() }
            default:
                return nil
            }
        }
    }
}

final class SidebarActionAccessibilityElement: NSAccessibilityElement {
    private weak var parentView: NSView?
    private let frameInParent: CGRect
    private let onPress: () -> Void

    init(parent: NSView, role: NSAccessibility.Role, label: String, value: Any?, frameInParent: CGRect, onPress: @escaping () -> Void) {
        self.parentView = parent
        self.frameInParent = frameInParent
        self.onPress = onPress
        super.init()
        setAccessibilityParent(parent)
        setAccessibilityRole(role)
        setAccessibilityLabel(label)
        if let value { setAccessibilityValue(value) }
    }

    override func accessibilityFrame() -> NSRect {
        guard let parentView else { return .zero }
        let inWindow = parentView.convert(frameInParent, to: nil)
        return parentView.window?.convertToScreen(inWindow) ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

#if VERTICAL_ISOLATED_BUILD
extension AppKitSidebarTreeNSView {
    var qaDebugState: (rows: Int, activeTabs: Int, pooledTabs: Int, activeFolders: Int, pooledFolders: Int, height: CGFloat, a11yCount: Int, spaceID: String) {
        (
            currentLayout.rows.count,
            activeTabCells.count,
            tabCellPool.count,
            activeFolderCells.count,
            folderCellPool.count,
            currentLayout.totalHeight,
            accessibilityChildren()?.count ?? 0,
            lastAppliedSpaceID
        )
    }

    func qaRowCenter(id: String) -> CGPoint? {
        currentLayout.rows.first(where: { $0.id == id }).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
    }

    func qaContextMenu(rowID: String) -> NSMenu? {
        guard let row = currentLayout.rows.first(where: { $0.id == rowID }) else { return nil }
        switch row.kind {
        case .tab(let tab, _, _, _): return buildTabMenu(for: tab)
        case .folder(let folder, _, _, _, _): return buildFolderMenu(for: folder)
        case .newTab:
            guard !snapshot.privateBrowsing else { return nil }
            let menu = NSMenu()
            menu.addItem(makeMenuItem(tr("Crear grupo…")) {})
            menu.addItem(makeMenuItem(tr("Crear carpeta…")) {})
            return menu
        default: return nil
        }
    }

    func qaTriggerRowClick(id: String) {
        guard let row = currentLayout.rows.first(where: { $0.id == id }) else { return }
        switch row.kind {
        case .pinnedHeader: callbacks.onTogglePinnedExpanded()
        case .newTab: callbacks.onNewTab()
        case .folder(let f, _, _, _, _): callbacks.onToggleGroup(f.id)
        case .tab(let t, _, _, _): callbacks.onSelectTab(t.id)
        case .openHeader, .openEnd: break
        }
    }

    func qaInspectGeometry() -> (issues: [String], containerWidth: CGFloat, pillWidth: CGFloat?, backdropWidths: [CGFloat]) {
        var issues: [String] = []
        let expectedW = snapshot.containerWidth > 1 ? snapshot.containerWidth : bounds.width
        if abs(bounds.width - expectedW) > 1.5 {
            issues.append("tree.bounds.w=\(bounds.width) expected=\(expectedW)")
        }
        for (_, cell) in activeHeaderCells {
            if let err = cell.qaGeometryIssue(expectedRowW: expectedW, isCompact: snapshot.isCompact) { issues.append(err) }
        }
        for (_, cell) in activeTabCells {
            if let err = cell.qaGeometryIssue(expectedRowW: expectedW, isCompact: snapshot.isCompact) { issues.append(err) }
        }
        for (_, cell) in activeFolderCells {
            if let err = cell.qaGeometryIssue(expectedRowW: expectedW, isCompact: snapshot.isCompact) { issues.append(err) }
        }
        for spec in currentLayout.backdrops {
            if let bv = activeBackdrops[spec.folderID], abs(bv.frame.width - spec.frame.width) > 1.5 {
                issues.append("backdrop(\(spec.folderID)) view.w=\(bv.frame.width) spec.w=\(spec.frame.width)")
            }
        }
        let pillW: CGFloat? = selectionPill.isHidden ? nil : selectionPill.frame.width
        return (issues, currentLayout.width, pillW, currentLayout.backdrops.map(\.frame.width))
    }

    func qaSimulateRealMouseDrag(fromRowID: String, toRowID: String, toEdgeFraction: CGFloat = 0.8) -> Bool {
        guard let window,
              let srcRow = currentLayout.rows.first(where: { $0.id == fromRowID }),
              let dstRow = currentLayout.rows.first(where: { $0.id == toRowID }) else { return false }
        let startLocal = NSPoint(x: srcRow.frame.midX, y: srcRow.frame.midY)
        let endLocal = NSPoint(x: dstRow.frame.midX, y: dstRow.frame.minY + dstRow.frame.height * toEdgeFraction)
        let startWin = convert(startLocal, to: nil)
        let endWin = convert(endLocal, to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: startWin, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9101, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: endWin, modifierFlags: [], timestamp: t + 0.1, windowNumber: window.windowNumber, context: nil, eventNumber: 9109, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        for step in 1...6 {
            let f = CGFloat(step) / 6.0
            let pt = NSPoint(x: startWin.x + (endWin.x - startWin.x) * f, y: startWin.y + (endWin.y - startWin.y) * f)
            if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: pt, modifierFlags: [], timestamp: t + 0.01 * Double(step), windowNumber: window.windowNumber, context: nil, eventNumber: 9101 + step, clickCount: 1, pressure: 1) {
                mouseDragged(with: drag)
            }
        }
        mouseUp(with: up)
        return true
    }

    func qaCheckTabPressSpring(rowID: String) -> Bool {
        guard let window, let row = currentLayout.rows.first(where: { $0.id == rowID }), let cell = activeTabCells[rowID] else { return false }
        let winPt = convert(NSPoint(x: row.frame.midX, y: row.frame.midY), to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9201, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: t + 0.05, windowNumber: window.windowNumber, context: nil, eventNumber: 9202, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        let hasPressSpring = cell.qaHasActiveSpring
        mouseUp(with: up)
        return hasPressSpring
    }

    func qaSimulateRealRowClick(rowID: String) -> Bool {
        guard let window, let row = currentLayout.rows.first(where: { $0.id == rowID }) else { return false }
        let winPt = convert(NSPoint(x: row.frame.midX, y: row.frame.midY), to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9211, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: t + 0.03, windowNumber: window.windowNumber, context: nil, eventNumber: 9212, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        mouseUp(with: up)
        return true
    }

    func qaDumpVisibleCells() -> [String] {
        var out: [String] = []
        for sub in rowsContainer.subviews where !sub.isHidden {
            let rid = (sub as? SidebarReusableRowView)?.rowID ?? "?"
            let f = sub.frame
            let op = sub.layer?.opacity ?? Float(sub.alphaValue)
            let pop = sub.layer?.presentation()?.opacity ?? op
            let isExiting = exitingCells.contains(where: { $0 === sub })
            let extra: String
            if let t = sub as? SidebarTabCellView {
                extra = "tab(\(t.tabModel?.title ?? "nil"))"
            } else if let fl = sub as? SidebarFolderCellView {
                extra = "folder(\(fl.folderModel?.name ?? "nil"),c=\(fl.folderModel?.isCollapsed ?? false))"
            } else {
                extra = String(describing: type(of: sub))
            }
            out.append("\(extra) id=\(rid) y=\(String(format: "%.1f", f.minY)) h=\(String(format: "%.1f", f.height)) a=\(String(format: "%.2f", sub.alphaValue)) pop=\(String(format: "%.2f", pop)) ex=\(isExiting)")
        }
        return out
    }

    func qaGhostIssues(allowInFlightExiting: Bool) -> [String] {
        var issues: [String] = []
        let activeViews: [ObjectIdentifier] = (
            activeTabCells.values.map(ObjectIdentifier.init)
            + activeFolderCells.values.map(ObjectIdentifier.init)
            + activeHeaderCells.values.map(ObjectIdentifier.init)
            + (activeNewTabCell.map { [ObjectIdentifier($0)] } ?? [])
            + (activeOpenEndCell.map { [ObjectIdentifier($0)] } ?? [])
        )
        let activeSet = Set(activeViews)
        for sub in rowsContainer.subviews where !sub.isHidden {
            let oid = ObjectIdentifier(sub)
            if activeSet.contains(oid) { continue }
            let isExiting = exitingCells.contains(where: { $0 === sub })
            if !allowInFlightExiting || !isExiting {
                let rid = (sub as? SidebarReusableRowView)?.rowID ?? "?"
                issues.append("ghostRow(\(type(of: sub)), id=\(rid), ex=\(isExiting), a=\(sub.alphaValue))")
            }
        }
        let activeBackSet = Set(activeBackdrops.values.map(ObjectIdentifier.init))
        for b in backdropContainer.subviews where !b.isHidden {
            let oid = ObjectIdentifier(b)
            if activeBackSet.contains(oid) { continue }
            let isExiting = exitingBackdrops.contains(where: { $0 === b })
            if !allowInFlightExiting || !isExiting {
                issues.append("ghostBackdrop(id=\((b as? SidebarFolderBackdropView)?.folderID ?? "?"), ex=\(isExiting), a=\(b.alphaValue))")
            }
        }
        if !allowInFlightExiting && (!exitingCells.isEmpty || !exitingBackdrops.isEmpty) {
            issues.append("staleExiting(cells=\(exitingCells.count), backdrops=\(exitingBackdrops.count))")
        }
        return issues
    }

    func qaRowIDAt(localPoint pt: CGPoint) -> String? {
        rowAt(localPoint: pt)?.id
    }
}
#endif
