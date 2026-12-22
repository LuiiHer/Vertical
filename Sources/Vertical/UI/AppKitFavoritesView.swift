import AppKit
import SwiftUI

struct AppKitFavoritesCallbacks {
    var onSelectFavorite: (String) -> Void
    var onPreview: (String, Bool) -> Void
    var onRemoveFavorite: (String) -> Void
    var onToggleMute: (String) -> Void
    var onDragChanged: (String, CGPoint) -> Void
    var onDragEnded: (String, CGPoint) -> Void
    var onDragCancelled: () -> Void
    var onMoveFavorite: (String, Int) -> Void
}

struct AppKitFavoritesSnapshot: Equatable {
    let favorites: [TabModel]
    let windowID: UUID
    let width: CGFloat
    let compact: Bool
    let columns: Int
    let tileWidth: CGFloat
    let tileHeight: CGFloat
    let gap: CGFloat
    let gridWidth: CGFloat
    let faviconSize: CGFloat
    let activeTabFavoriteURL: String?
    let loadedFavoriteURLs: Set<String>
    let palette: ChromePalette
    let isDropTargeted: Bool
    let preview: TabModel?
    let insertion: Int?
    let canReorder: Bool
    let usesSiteBadgeColor: Bool
    let faviconBackground: ClosedRange<Double>?
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let scrollViewFrameInSidebar: CGRect

    func isContentEqual(to other: Self) -> Bool {
        favorites == other.favorites
            && abs(width - other.width) < 0.1
            && compact == other.compact
            && columns == other.columns
            && abs(tileWidth - other.tileWidth) < 0.1
            && abs(tileHeight - other.tileHeight) < 0.1
            && abs(gap - other.gap) < 0.1
            && abs(gridWidth - other.gridWidth) < 0.1
            && abs(faviconSize - other.faviconSize) < 0.1
            && activeTabFavoriteURL == other.activeTabFavoriteURL
            && loadedFavoriteURLs == other.loadedFavoriteURLs
            && palette == other.palette
            && isDropTargeted == other.isDropTargeted
            && preview == other.preview
            && insertion == other.insertion
            && canReorder == other.canReorder
            && usesSiteBadgeColor == other.usesSiteBadgeColor
            && faviconBackground == other.faviconBackground
            && reduceMotion == other.reduceMotion
            && reduceTransparency == other.reduceTransparency
    }

    var arrangedFavorites: [TabModel] {
        guard let preview, let insertion else { return favorites }
        var arranged = favorites.filter { $0.id != preview.id }
        arranged.insert(preview, at: min(insertion, arranged.endIndex))
        return arranged
    }

    var actualTileHeight: CGFloat {
        compact ? max(36, faviconSize + 16) : tileHeight
    }

    var computedHeight: CGFloat {
        let items = arrangedFavorites
        if items.isEmpty {
            return isDropTargeted ? 26 : 16
        }
        let rows = (items.count + columns - 1) / max(1, columns)
        return 8 + CGFloat(rows) * actualTileHeight + CGFloat(max(0, rows - 1)) * gap
    }
}

struct AppKitFavoritesRepresentable: NSViewRepresentable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot.isContentEqual(to: rhs.snapshot)
            && lhs.snapshot.scrollViewFrameInSidebar == rhs.snapshot.scrollViewFrameInSidebar
    }

    let snapshot: AppKitFavoritesSnapshot
    let callbacks: AppKitFavoritesCallbacks
    let scrollViewFrameProvider: () -> CGRect

    func makeNSView(context: Context) -> AppKitFavoritesNSView {
        AppKitFavoritesNSView(snapshot: snapshot, callbacks: callbacks, scrollViewFrameProvider: scrollViewFrameProvider)
    }

    func updateNSView(_ nsView: AppKitFavoritesNSView, context: Context) {
        nsView.apply(snapshot: snapshot, callbacks: callbacks, scrollViewFrameProvider: scrollViewFrameProvider)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppKitFavoritesNSView, context: Context) -> CGSize? {
        CGSize(width: snapshot.width, height: nsView.preferredHeight)
    }
}

// MARK: - Tile View (Zero NSHostingView)

private final class FavoriteTileNSView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    private let surfaceLayer = CALayer()
    private let hoverBorderGrad = CAGradientLayer()
    private let hoverBorderMask = CAShapeLayer()
    private let gapDashLayer = CAShapeLayer()
    private let faviconView = SidebarFaviconLayerView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
    private let badgeView = SidebarBadgeLayerView(frame: .zero)
    private let audioBgLayer = CALayer()
    private let audioIconLayer = CALayer()

    private(set) var favoriteModel: TabModel?
    private(set) var isGap: Bool = false
    private(set) var itemIndex: Int?
    private(set) var totalCount: Int = 0
    private var audioHitRect: CGRect = .zero

    private struct ConfigKey: Equatable {
        let favorite: TabModel
        let isCompact: Bool
        let faviconSize: CGFloat
        let active: Bool
        let isHovered: Bool
        let isGap: Bool
        let palette: ChromePalette
        let reduceTransparency: Bool
        let usesSiteBadgeColor: Bool
        let faviconBackground: ClosedRange<Double>?
        let size: CGSize
    }
    private var lastConfigKey: ConfigKey?
    private var lastHovered = false
    private var lastActive = false
    private var isPressed = false
    private var lastIsCompact = false
    private var lastTransformScale: CGFloat = 1.0
    private var lastLaidOutSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = false

        surfaceLayer.cornerCurve = .continuous
        surfaceLayer.masksToBounds = false
        layer?.addSublayer(surfaceLayer)

        hoverBorderGrad.startPoint = CGPoint(x: 0.5, y: 0)
        hoverBorderGrad.endPoint = CGPoint(x: 0.5, y: 1)
        hoverBorderMask.fillColor = nil
        hoverBorderMask.lineWidth = 0.85
        hoverBorderGrad.mask = hoverBorderMask
        layer?.addSublayer(hoverBorderGrad)

        gapDashLayer.fillColor = nil
        gapDashLayer.lineWidth = 1
        gapDashLayer.lineDashPattern = [4, 3]
        gapDashLayer.isHidden = true
        layer?.addSublayer(gapDashLayer)

        addSubview(faviconView)
        addSubview(badgeView)

        audioIconLayer.contentsGravity = .center
        audioIconLayer.contentsScale = 2
        layer?.addSublayer(audioBgLayer)
        layer?.addSublayer(audioIconLayer)
    }

    required init?(coder: NSCoder) { nil }

    func isAudioHit(at localPoint: CGPoint) -> Bool {
        !audioHitRect.isEmpty && audioHitRect.contains(localPoint)
    }

    func configure(
        favorite: TabModel,
        isCompact: Bool,
        faviconSize: CGFloat,
        active: Bool,
        isHovered: Bool,
        isGap: Bool,
        itemIndex: Int?,
        totalCount: Int,
        snapshot s: AppKitFavoritesSnapshot
    ) {
        self.favoriteModel = favorite
        self.isGap = isGap
        self.itemIndex = itemIndex
        self.totalCount = totalCount
        self.toolTip = favorite.title

        let key = ConfigKey(
            favorite: favorite,
            isCompact: isCompact,
            faviconSize: faviconSize,
            active: active,
            isHovered: isHovered,
            isGap: isGap,
            palette: s.palette,
            reduceTransparency: s.reduceTransparency,
            usesSiteBadgeColor: s.usesSiteBadgeColor,
            faviconBackground: s.faviconBackground,
            size: bounds.size
        )
        if key == lastConfigKey { return }
        let hoverChanged = (isHovered != lastHovered) && lastConfigKey != nil
        let activeChanged = (active != lastActive) && lastConfigKey != nil
        let sizeChanged = lastConfigKey == nil || lastLaidOutSize != bounds.size
        lastConfigKey = key
        lastHovered = isHovered
        lastActive = active
        lastIsCompact = isCompact
        lastLaidOutSize = bounds.size

        let w = bounds.width
        let h = bounds.height

        let glassWidth = faviconSize + 14
        let glassRadius = max(6, (faviconSize / 21.0) * 8.0)
        let cornerRadius: CGFloat = isCompact ? glassRadius : 9
        let boxRect: CGRect = isCompact
            ? CGRect(x: (w - glassWidth) / 2, y: (h - glassWidth) / 2, width: glassWidth, height: glassWidth)
            : bounds

        // Apply surface geometry immediately without flying in from zero, while crossfading active (0.16s) / hover (0.17s) like SwiftUI
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.frame = boxRect
        surfaceLayer.cornerRadius = cornerRadius
        hoverBorderGrad.frame = boxRect
        hoverBorderMask.frame = CGRect(origin: .zero, size: boxRect.size)
        hoverBorderMask.path = CGPath(roundedRect: CGRect(origin: .zero, size: boxRect.size).insetBy(dx: 0.425, dy: 0.425),
                                      cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        if isGap {
            gapDashLayer.isHidden = false
            gapDashLayer.frame = bounds
            gapDashLayer.strokeColor = nsCGColor(s.palette.accent)
            gapDashLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 9, cornerHeight: 9, transform: nil)
        } else {
            gapDashLayer.isHidden = true
        }
        CATransaction.commit()

        CATransaction.begin()
        if !sizeChanged && !s.reduceMotion && (activeChanged || hoverChanged) {
            CATransaction.setAnimationDuration(activeChanged ? 0.16 : 0.17)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        if active {
            surfaceLayer.backgroundColor = nsCGColor(s.palette.selection)
            surfaceLayer.borderColor = nsCGColor(s.palette.selectionBorder)
            surfaceLayer.borderWidth = 1.0
            surfaceLayer.shadowColor = NSColor.black.cgColor
            surfaceLayer.shadowOpacity = 0.14
            surfaceLayer.shadowRadius = 3.0
            surfaceLayer.shadowOffset = CGSize(width: 0, height: 2)
            hoverBorderGrad.isHidden = true
        } else if isHovered && !s.reduceTransparency && !s.palette.isPureSurface {
            surfaceLayer.backgroundColor = nsCGColor(s.palette.dark ? Color.white.opacity(0.11) : Color.white.opacity(0.72))
            surfaceLayer.borderWidth = 0
            surfaceLayer.shadowColor = NSColor.black.cgColor
            surfaceLayer.shadowOpacity = s.palette.dark ? 0.16 : 0.06
            surfaceLayer.shadowRadius = 2.5
            surfaceLayer.shadowOffset = CGSize(width: 0, height: 1)

            hoverBorderGrad.isHidden = false
            hoverBorderGrad.colors = [
                NSColor.white.withAlphaComponent(s.palette.dark ? 0.24 : 0.80).cgColor,
                NSColor.white.withAlphaComponent(s.palette.dark ? 0.06 : 0.22).cgColor
            ]
        } else if isHovered {
            surfaceLayer.backgroundColor = nsCGColor(s.palette.control)
            surfaceLayer.borderColor = s.palette.isPureSurface ? nsCGColor(s.palette.border) : NSColor.clear.cgColor
            surfaceLayer.borderWidth = s.palette.isPureSurface ? 1.0 : 0
            surfaceLayer.shadowOpacity = 0
            hoverBorderGrad.isHidden = true
        } else {
            let baseFill: Color = isCompact ? .clear : s.palette.surface
            let baseBorder: Color = isCompact ? .clear : s.palette.border
            surfaceLayer.backgroundColor = nsCGColor(baseFill)
            surfaceLayer.borderColor = nsCGColor(baseBorder)
            surfaceLayer.borderWidth = isCompact ? 0 : 1.0
            surfaceLayer.shadowOpacity = 0
            hoverBorderGrad.isHidden = true
        }
        CATransaction.commit()

        let targetAlpha: CGFloat = isGap ? 0.17 : 1.0
        if abs(alphaValue - targetAlpha) > 0.01 { alphaValue = targetAlpha }

        let favRect = CGRect(x: (w - 24) / 2, y: (h - 24) / 2, width: 24, height: 24)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        faviconView.frame = favRect
        CATransaction.commit()
        faviconView.configure(
            favicon: favorite.favicon,
            url: favorite.url,
            size: faviconSize,
            fallbackSize: isCompact ? 16 : 15,
            isDiscarded: favorite.isDiscarded,
            isLoading: favorite.isLoading,
            palette: s.palette,
            backgrounds: s.faviconBackground,
            reduceMotion: s.reduceMotion
        )

        if let badge = favorite.badge {
            let sz = badgeView.configure(badge: badge, url: favorite.url, palette: s.palette, usesSiteBadgeColor: s.usesSiteBadgeColor)
            let off = badge.isDot ? CGSize(width: 4, height: -4) : CGSize(width: 8, height: -6)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            badgeView.frame = CGRect(
                x: favRect.maxX - sz.width + off.width,
                y: favRect.minY + off.height,
                width: sz.width,
                height: sz.height
            )
            CATransaction.commit()
        } else {
            badgeView.isHidden = true
        }

        if favorite.audioTabID != nil && (favorite.hasAudioPlaying || favorite.isMuted) {
            let sz: CGFloat = 12
            let centerX = w / 2 + 12
            let centerY = h / 2 + 12
            let iconRect = CGRect(x: centerX - sz / 2, y: centerY - sz / 2, width: sz, height: sz)
            audioHitRect = CGRect(x: centerX - 11, y: centerY - 11, width: 22, height: 22)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            audioBgLayer.isHidden = false
            audioIconLayer.isHidden = false
            audioBgLayer.frame = iconRect
            audioBgLayer.cornerRadius = sz / 2
            audioBgLayer.backgroundColor = s.palette.isPureSurface ? nsCGColor(s.palette.canvas) : NSColor.windowBackgroundColor.cgColor
            audioBgLayer.borderColor = (s.palette.dark ? NSColor.white : NSColor.black).withAlphaComponent(0.28).cgColor
            audioBgLayer.borderWidth = 1.0
            audioIconLayer.frame = iconRect
            audioIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                name: favorite.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                pointSize: 8,
                weight: .bold,
                color: s.palette.dark ? .white : .black
            )
            CATransaction.commit()
        } else {
            audioHitRect = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            audioBgLayer.isHidden = true
            audioIconLayer.isHidden = true
            CATransaction.commit()
        }

        updateTransformScale(pressed: isPressed, hovered: isHovered, isCompact: isCompact, reduceMotion: s.reduceMotion, response: 0.26, damping: 0.70)
    }

    func setPressed(_ pressed: Bool, reduceMotion: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        updateTransformScale(pressed: pressed, hovered: lastHovered, isCompact: lastIsCompact, reduceMotion: reduceMotion, response: 0.24, damping: 0.68)
    }

    private func updateTransformScale(pressed: Bool, hovered: Bool, isCompact: Bool, reduceMotion: Bool, response: CFTimeInterval, damping: CGFloat) {
        let targetScale: CGFloat = pressed ? 0.93 : (hovered ? (isCompact ? 1.06 : 1.02) : 1.0)
        guard abs(targetScale - lastTransformScale) > 0.0001 else { return }
        let hadPrior = lastConfigKey != nil
        lastTransformScale = targetScale
        guard let rootLayer = layer else { return }
        let toT = centeredScaleTransform(targetScale, in: bounds.size)
        if hadPrior && !reduceMotion {
            let fromT = (rootLayer.presentation()?.value(forKeyPath: "transform") as? CATransform3D) ?? rootLayer.transform
            let anim = swiftUISpringAnimation(
                keyPath: "transform",
                response: response,
                dampingFraction: damping,
                from: fromT,
                to: toT
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rootLayer.transform = toT
            CATransaction.commit()
            rootLayer.add(anim, forKey: "tileSpringScale")
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rootLayer.transform = toT
            CATransaction.commit()
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    var qaHasActiveSpring: Bool {
        layer?.animation(forKey: "tileSpringScale") is CASpringAnimation
    }
    #endif

    override func prepareForReuse() {
        super.prepareForReuse()
        favoriteModel = nil
        lastConfigKey = nil
        lastHovered = false
        lastActive = false
        isPressed = false
        lastTransformScale = 1.0
        lastLaidOutSize = .zero
        faviconView.prepareForReuse()
        alphaValue = 1.0
        layer?.removeAllAnimations()
        layer?.transform = CATransform3DIdentity
        isHidden = true
    }
}

// MARK: - Favorites Grid Container

final class AppKitFavoritesNSView: NSView {
    #if VERTICAL_ISOLATED_BUILD
    static weak var qaLatestInstance: AppKitFavoritesNSView?
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    private var snapshot: AppKitFavoritesSnapshot
    private var callbacks: AppKitFavoritesCallbacks
    private var scrollViewFrameProvider: () -> CGRect
    private var tileFrames: [String: CGRect] = [:]
    private var activeTiles: [String: FavoriteTileNSView] = [:]
    private var tilePool: [FavoriteTileNSView] = []
    private let dropTargetDashLayer = CAShapeLayer()
    private var trackingArea: NSTrackingArea?
    private var hoveredID: String?
    private var pressedTileID: String?
    private var pressedWindowPoint: NSPoint = .zero
    private var draggingTileID: String?
    private var dragEscapeMonitor: Any?

    init(snapshot: AppKitFavoritesSnapshot, callbacks: AppKitFavoritesCallbacks, scrollViewFrameProvider: @escaping () -> CGRect) {
        self.snapshot = snapshot
        self.callbacks = callbacks
        self.scrollViewFrameProvider = scrollViewFrameProvider
        super.init(frame: CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.computedHeight))
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = false

        dropTargetDashLayer.fillColor = nil
        dropTargetDashLayer.lineWidth = 1
        dropTargetDashLayer.lineDashPattern = [4]
        dropTargetDashLayer.isHidden = true
        layer?.addSublayer(dropTargetDashLayer)

        reconcile(from: nil)
        #if VERTICAL_ISOLATED_BUILD
        Self.qaLatestInstance = self
        #endif
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        removeDragEscapeMonitor()
    }

    var preferredHeight: CGFloat { snapshot.computedHeight }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: snapshot.computedHeight)
    }

    override func layout() {
        super.layout()
        if bounds.width > 1 && abs(bounds.width - snapshot.width) > 0.5 {
            reconcile(from: snapshot)
        }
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

    func apply(snapshot next: AppKitFavoritesSnapshot, callbacks nextCallbacks: AppKitFavoritesCallbacks, scrollViewFrameProvider nextProvider: @escaping () -> CGRect) {
        let old = self.snapshot
        self.snapshot = next
        self.callbacks = nextCallbacks
        self.scrollViewFrameProvider = nextProvider
        #if VERTICAL_ISOLATED_BUILD
        if !next.compact || Self.qaLatestInstance == nil || Self.qaLatestInstance?.window == nil {
            Self.qaLatestInstance = self
        }
        #endif
        if next.isContentEqual(to: old) { return }
        if abs(old.computedHeight - next.computedHeight) > 0.5 {
            invalidateIntrinsicContentSize()
        }
        reconcile(from: old)
    }

    private func reconcile(from old: AppKitFavoritesSnapshot?) {
        let items = snapshot.arrangedFavorites
        let oldFrames = tileFrames
        var nextTiles: [String: FavoriteTileNSView] = [:]
        var nextFrames: [String: CGRect] = [:]
        var animatedMoves: [(FavoriteTileNSView, CGRect)] = []

        let activeURL = snapshot.activeTabFavoriteURL?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let indicesByID: [String: Int] = (snapshot.canReorder && snapshot.preview == nil)
            ? Dictionary(snapshot.favorites.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            : [:]

        let tileW = snapshot.tileWidth
        let tileH = snapshot.actualTileHeight
        let cols = max(1, snapshot.columns)
        let gap = snapshot.gap
        let containerW = snapshot.width > 1 ? snapshot.width : bounds.width
        let gridLeft = (containerW - snapshot.gridWidth) / 2
        let verticalPad: CGFloat = items.isEmpty ? 0 : 4

        let shouldAnimateInsertion = !snapshot.reduceMotion && old != nil && (
            old?.insertion != snapshot.insertion || old?.favorites.map(\.id) != snapshot.favorites.map(\.id)
        )

        for (idx, fav) in items.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let target = CGRect(
                x: gridLeft + CGFloat(col) * (tileW + gap),
                y: verticalPad + CGFloat(row) * (tileH + gap),
                width: tileW,
                height: tileH
            )
            nextFrames[fav.id] = target

            let tile: FavoriteTileNSView
            if let existing = activeTiles.removeValue(forKey: fav.id) {
                tile = existing
            } else {
                tile = tilePool.popLast() ?? FavoriteTileNSView(frame: target)
                tile.prepareForReuse()
                tile.frame = target
                if tile.superview !== self { addSubview(tile) }
            }
            tile.isHidden = false
            tile.frame.size = target.size

            let normalizedURL = fav.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let gapItem = (fav.id == snapshot.preview?.id)
            tile.configure(
                favorite: fav,
                isCompact: snapshot.compact,
                faviconSize: snapshot.faviconSize,
                active: activeURL == normalizedURL,
                isHovered: hoveredID == fav.id && !gapItem,
                isGap: gapItem,
                itemIndex: indicesByID[fav.id],
                totalCount: snapshot.favorites.count,
                snapshot: snapshot
            )

            if shouldAnimateInsertion, let prevF = oldFrames[fav.id], prevF.origin != target.origin {
                animatedMoves.append((tile, target))
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tile.frame = target
                CATransaction.commit()
            }
            nextTiles[fav.id] = tile
        }

        for (_, unused) in activeTiles {
            unused.prepareForReuse()
            unused.isHidden = true
            tilePool.append(unused)
        }
        activeTiles = nextTiles
        tileFrames = nextFrames

        if !animatedMoves.isEmpty {
            for (tile, target) in animatedMoves {
                let startPos = tile.layer?.presentation()?.position ?? tile.layer?.position ?? CGPoint(x: tile.frame.midX, y: tile.frame.midY)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tile.frame = target
                CATransaction.commit()
                let endPos = tile.layer?.position ?? CGPoint(x: target.midX, y: target.midY)
                let spring = swiftUISpringAnimation(
                    keyPath: "position",
                    response: 0.25,
                    dampingFraction: 0.82,
                    from: NSValue(point: startPos),
                    to: NSValue(point: endPos)
                )
                tile.layer?.add(spring, forKey: "favoriteReorder")
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if snapshot.isDropTargeted && snapshot.preview == nil {
            dropTargetDashLayer.isHidden = false
            let r = CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.computedHeight)
            dropTargetDashLayer.frame = r
            dropTargetDashLayer.strokeColor = nsCGColor(snapshot.palette.accent)
            dropTargetDashLayer.path = CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 7, cornerHeight: 7, transform: nil)
        } else {
            dropTargetDashLayer.isHidden = true
        }
        CATransaction.commit()
    }

    // MARK: - Pointer, Drag & Drop, Context Menu

    private func tileID(at localPoint: CGPoint) -> String? {
        tileFrames.first(where: { $0.value.contains(localPoint) })?.key
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateHover(id: tileID(at: pt))
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(id: nil)
    }

    private func updateHover(id: String?) {
        guard id != hoveredID else { return }
        let prev = hoveredID
        hoveredID = id
        for tid in [prev, id].compactMap({ $0 }) {
            if let tile = activeTiles[tid], let fav = tile.favoriteModel {
                let normalizedURL = fav.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let activeURL = snapshot.activeTabFavoriteURL?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                tile.configure(
                    favorite: fav,
                    isCompact: snapshot.compact,
                    faviconSize: snapshot.faviconSize,
                    active: activeURL == normalizedURL,
                    isHovered: hoveredID == tid && !tile.isGap,
                    isGap: tile.isGap,
                    itemIndex: tile.itemIndex,
                    totalCount: tile.totalCount,
                    snapshot: snapshot
                )
            }
        }
    }

    private func liveScrollViewFrame() -> CGRect {
        let live = scrollViewFrameProvider()
        return live.isEmpty ? snapshot.scrollViewFrameInSidebar : live
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pressedWindowPoint = event.locationInWindow
        let hit = tileID(at: pt)
        pressedTileID = hit
        draggingTileID = nil
        if let hit {
            activeTiles[hit]?.setPressed(true, reduceMotion: snapshot.reduceMotion)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard snapshot.canReorder, let tid = pressedTileID else { return }
        let winPt = event.locationInWindow
        guard hypot(winPt.x - pressedWindowPoint.x, winPt.y - pressedWindowPoint.y) >= 5 else { return }
        if draggingTileID == nil {
            draggingTileID = tid
            activeTiles[tid]?.setPressed(false, reduceMotion: snapshot.reduceMotion)
            installDragEscapeMonitor()
        }
        let sbPt = appKitSidebarPoint(fromWindowPoint: winPt, view: self, scrollViewFrameInSidebar: liveScrollViewFrame())
        callbacks.onDragChanged(tid, sbPt)
    }

    override func mouseUp(with event: NSEvent) {
        if let pid = pressedTileID {
            activeTiles[pid]?.setPressed(false, reduceMotion: snapshot.reduceMotion)
        }
        defer {
            pressedTileID = nil
            draggingTileID = nil
            removeDragEscapeMonitor()
        }
        if let draggingTileID {
            let sbPt = appKitSidebarPoint(fromWindowPoint: event.locationInWindow, view: self, scrollViewFrameInSidebar: liveScrollViewFrame())
            callbacks.onDragEnded(draggingTileID, sbPt)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        guard let pid = pressedTileID, let hit = tileID(at: pt), hit == pid,
              let tile = activeTiles[pid], let fav = tile.favoriteModel, !tile.isGap else { return }
        let local = convert(pt, to: tile)
        if tile.isAudioHit(at: local), let audioTabID = fav.audioTabID {
            callbacks.onToggleMute(audioTabID)
        } else {
            callbacks.onSelectFavorite(fav.url)
        }
    }

    private func installDragEscapeMonitor() {
        guard dragEscapeMonitor == nil else { return }
        dragEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.draggingTileID = nil
                self?.callbacks.onDragCancelled()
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

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let tid = tileID(at: pt), let tile = activeTiles[tid], let fav = tile.favoriteModel else { return nil }
        return buildMenu(for: fav, index: tile.itemIndex)
    }

    func buildMenu(for fav: TabModel, index: Int?) -> NSMenu {
        let menu = NSMenu()
        if let index {
            if index > 0 {
                menu.addItem(makeMenuItem(tr("Mover favorito antes")) { [weak self] in self?.callbacks.onMoveFavorite(fav.id, index - 1) })
            }
            if index + 1 < snapshot.favorites.count {
                menu.addItem(makeMenuItem(tr("Mover favorito después")) { [weak self] in self?.callbacks.onMoveFavorite(fav.id, index + 1) })
            }
        }
        menu.addItem(makeMenuItem(tr("Abrir en Glance")) { [weak self] in self?.callbacks.onPreview(fav.url, false) })
        menu.addItem(makeMenuItem(tr("Abrir en Float")) { [weak self] in self?.callbacks.onPreview(fav.url, true) })

        let normalized = fav.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isLoaded = snapshot.loadedFavoriteURLs.contains(fav.url) || snapshot.loadedFavoriteURLs.contains(normalized)
        if let tabID = fav.audioTabID, fav.isDiscarded || isLoaded {
            let action = SidebarHibernationAction(windowID: snapshot.windowID, spaceID: fav.spaceId,
                                                  tabID: tabID, hibernate: !fav.isDiscarded)
            menu.addItem(makeMenuItem(tr(fav.isDiscarded ? "Wake Tab" : "Hibernar pestaña")) { action.post() })
        }
        menu.addItem(makeMenuItem(tr("Quitar de favoritos")) { [weak self] in self?.callbacks.onRemoveFavorite(fav.id) })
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

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityChildren() -> [Any]? {
        snapshot.arrangedFavorites.compactMap { fav -> NSAccessibilityElement? in
            guard fav.id != snapshot.preview?.id, let frame = tileFrames[fav.id] else { return nil }
            return SidebarActionAccessibilityElement(
                parent: self,
                role: .button,
                label: fav.title,
                value: nil,
                frameInParent: frame
            ) { [weak self] in self?.callbacks.onSelectFavorite(fav.url) }
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    // MARK: - QA Helpers

    var qaDebugState: (count: Int, pooled: Int, height: CGFloat, a11yCount: Int, insertion: Int?) {
        (activeTiles.count, tilePool.count, preferredHeight, accessibilityChildren()?.count ?? 0, snapshot.insertion)
    }

    func qaGridMargins(in root: NSView, rail: CGRect) -> (left: CGFloat, right: CGFloat)? {
        guard let clip = enclosingScrollView?.contentView,
              let first = snapshot.arrangedFavorites.first, let firstFrame = tileFrames[first.id],
              snapshot.arrangedFavorites.count >= snapshot.columns else { return nil }
        let last = snapshot.arrangedFavorites[snapshot.columns - 1]
        guard let lastFrame = tileFrames[last.id] else { return nil }
        let grid = convert(firstFrame.union(lastFrame), to: root)
        let viewport = clip.convert(clip.bounds, to: root).intersection(rail)
        guard grid.minX >= viewport.minX, grid.maxX <= viewport.maxX else { return nil }
        return (grid.minX - rail.minX, rail.maxX - grid.maxX)
    }

    func qaContextMenu(favoriteID: String) -> NSMenu? {
        guard let fav = snapshot.favorites.first(where: { $0.id == favoriteID }) else { return nil }
        let idx = snapshot.canReorder ? snapshot.favorites.firstIndex(where: { $0.id == favoriteID }) : nil
        return buildMenu(for: fav, index: idx)
    }

    func qaSimulateRealMouseDrag(fromIndex: Int, toIndex: Int) -> Bool {
        let items = snapshot.favorites
        guard let window, items.indices.contains(fromIndex), items.indices.contains(toIndex),
              let srcF = tileFrames[items[fromIndex].id],
              let dstF = tileFrames[items[toIndex].id] else { return false }
        let startWin = convert(NSPoint(x: srcF.midX, y: srcF.midY), to: nil)
        let endWin = convert(NSPoint(x: dstF.midX + (toIndex > fromIndex ? dstF.width * 0.25 : -dstF.width * 0.25), y: dstF.midY), to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: startWin, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9301, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: endWin, modifierFlags: [], timestamp: t + 0.1, windowNumber: window.windowNumber, context: nil, eventNumber: 9309, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        for step in 1...6 {
            let f = CGFloat(step) / 6.0
            let pt = NSPoint(x: startWin.x + (endWin.x - startWin.x) * f, y: startWin.y + (endWin.y - startWin.y) * f)
            if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: pt, modifierFlags: [], timestamp: t + 0.01 * Double(step), windowNumber: window.windowNumber, context: nil, eventNumber: 9301 + step, clickCount: 1, pressure: 1) {
                mouseDragged(with: drag)
            }
        }
        mouseUp(with: up)
        return true
    }

    func qaCheckTilePressSpring(index: Int) -> Bool {
        let items = snapshot.favorites
        guard let window, items.indices.contains(index),
              let tileF = tileFrames[items[index].id],
              let tile = activeTiles[items[index].id] else { return false }
        let winPt = convert(NSPoint(x: tileF.midX, y: tileF.midY), to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9401, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: t + 0.05, windowNumber: window.windowNumber, context: nil, eventNumber: 9402, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        let ok = tile.qaHasActiveSpring
        mouseUp(with: up)
        return ok
    }
    #endif
}
