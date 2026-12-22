import AppKit
import SwiftUI

struct AppKitSpacesCallbacks {
    var onSelectSpace: (String) -> Void
    var onEditSpaces: () -> Void
    var onNewTab: () -> Void
    var onNewFolder: () -> Void
    var onCreateSpace: () -> Void
}

struct AppKitSpacesSnapshot: Equatable {
    let spaces: [SpaceModel]
    let activeSpaceId: String
    let isCompact: Bool
    let palette: ChromePalette
    let dropTargetSpaceId: String?
    let privateBrowsing: Bool
    let reduceMotion: Bool
    let containerWidth: CGFloat
    let sidebarGlobalOrigin: CGPoint
}

struct AppKitSpacesRepresentable: NSViewRepresentable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    let snapshot: AppKitSpacesSnapshot
    let callbacks: AppKitSpacesCallbacks
    let bindDropHitTester: (@escaping (CGPoint) -> String?) -> Void

    func makeNSView(context: Context) -> AppKitSpacesNSView {
        let view = AppKitSpacesNSView(snapshot: snapshot, callbacks: callbacks)
        bindDropHitTester { [weak view] ptInSidebar in
            view?.hitTestSpaceDropID(atSidebarPoint: ptInSidebar)
        }
        return view
    }

    func updateNSView(_ nsView: AppKitSpacesNSView, context: Context) {
        nsView.apply(snapshot: snapshot, callbacks: callbacks)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppKitSpacesNSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? snapshot.containerWidth, height: 38)
    }
}

final class AppKitSpacesNSView: NSView {
    #if VERTICAL_ISOLATED_BUILD
    static weak var qaLatestInstance: AppKitSpacesNSView?
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    private var snapshot: AppKitSpacesSnapshot
    private var callbacks: AppKitSpacesCallbacks

    private let scrollView = NSScrollView()
    private let dotsDocument = FlippedContainerNSView()
    private var dotLayers: [String: CALayer] = [:]
    private var dropHighlightLayers: [String: CALayer] = [:]
    private let activeRingLayer = CAShapeLayer()
    private var dotSlots: [(id: String, slotRect: CGRect)] = []

    private let createBgLayer = CALayer()
    private let createIconLayer = CALayer()
    private var createRect: CGRect = .zero
    private var hoveredID: String?
    private var pressedID: String?
    private var lastDotScales: [String: CGFloat] = [:]
    private var lastCreateScale: CGFloat = 1.0
    private var trackingArea: NSTrackingArea?

    init(snapshot: AppKitSpacesSnapshot, callbacks: AppKitSpacesCallbacks) {
        self.snapshot = snapshot
        self.callbacks = callbacks
        super.init(frame: CGRect(x: 0, y: 0, width: max(1, snapshot.containerWidth), height: 38))
        wantsLayer = true
        layer?.isGeometryFlipped = true

        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = dotsDocument
        addSubview(scrollView)

        dotsDocument.wantsLayer = true
        dotsDocument.layer?.isGeometryFlipped = true

        activeRingLayer.fillColor = nil
        activeRingLayer.strokeColor = NSColor.white.withAlphaComponent(0.4).cgColor
        activeRingLayer.lineWidth = 1.5
        activeRingLayer.isHidden = true
        dotsDocument.layer?.addSublayer(activeRingLayer)

        createBgLayer.cornerRadius = 6
        createBgLayer.cornerCurve = .continuous
        createBgLayer.isHidden = true
        layer?.addSublayer(createBgLayer)

        createIconLayer.contentsGravity = .center
        createIconLayer.contentsScale = 2
        createIconLayer.isHidden = true
        layer?.addSublayer(createIconLayer)

        rebuildDots(previous: nil)
        #if VERTICAL_ISOLATED_BUILD
        Self.qaLatestInstance = self
        #endif
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 38)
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

    override func layout() {
        super.layout()
        layoutScrollGeometry(animatedRing: false)
    }

    func apply(snapshot next: AppKitSpacesSnapshot, callbacks nextCallbacks: AppKitSpacesCallbacks) {
        let old = self.snapshot
        self.snapshot = next
        self.callbacks = nextCallbacks
        #if VERTICAL_ISOLATED_BUILD
        if !next.isCompact || Self.qaLatestInstance == nil || Self.qaLatestInstance?.window == nil {
            Self.qaLatestInstance = self
        }
        #endif
        if next == old { return }
        rebuildDots(previous: old)
    }

    private func rebuildDots(previous: AppKitSpacesSnapshot?) {
        let validIDs = Set(snapshot.spaces.map(\.id))
        for (id, layer) in dotLayers where !validIDs.contains(id) {
            layer.removeFromSuperlayer()
            dotLayers.removeValue(forKey: id)
        }
        for (id, layer) in dropHighlightLayers where !validIDs.contains(id) {
            layer.removeFromSuperlayer()
            dropHighlightLayers.removeValue(forKey: id)
        }
        layoutScrollGeometry(animatedRing: previous != nil && !snapshot.reduceMotion && !snapshot.isCompact && previous?.activeSpaceId != snapshot.activeSpaceId)
    }

    private func layoutScrollGeometry(animatedRing: Bool) {
        let w = snapshot.containerWidth > 1 ? snapshot.containerWidth : bounds.width
        let h: CGFloat = 38
        let sidePad: CGFloat = snapshot.isCompact ? 2 : 12
        let spacing: CGFloat = 8

        let scrollX: CGFloat
        let scrollW: CGFloat
        if snapshot.isCompact {
            scrollX = sidePad
            scrollW = max(1, w - sidePad * 2)
            createRect = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            createBgLayer.isHidden = true
            createIconLayer.isHidden = true
            CATransaction.commit()
        } else {
            let leadingSpacerW: CGFloat = 28
            let trailingBtnW: CGFloat = 28
            scrollX = sidePad + leadingSpacerW + spacing
            scrollW = max(1, w - sidePad * 2 - leadingSpacerW - trailingBtnW - spacing * 2)
            createRect = CGRect(x: w - sidePad - trailingBtnW, y: (h - 28) / 2, width: trailingBtnW, height: 28)

            let createHovered = (hoveredID == "create")
            let createPressed = (pressedID == "create")
            let createScale: CGFloat = createPressed ? 0.93 : (createHovered ? 1.05 : 1.0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            createBgLayer.isHidden = false
            createBgLayer.frame = createRect
            createBgLayer.backgroundColor = (createHovered ? NSColor(snapshot.palette.control) : NSColor.clear).cgColor
            createIconLayer.isHidden = false
            createIconLayer.frame = createRect
            createIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                name: "plus",
                pointSize: 13,
                weight: .medium,
                color: NSColor(snapshot.palette.text)
            )
            CATransaction.commit()
            if abs(createScale - lastCreateScale) > 0.0001 {
                let wasPress = createPressed || lastCreateScale < 0.99
                lastCreateScale = createScale
                let toT = centeredScaleTransform(createScale, in: createRect.size)
                if !snapshot.reduceMotion {
                    for l in [createBgLayer, createIconLayer] {
                        let fromT = (l.presentation()?.value(forKeyPath: "transform") as? CATransform3D) ?? l.transform
                        let anim = swiftUISpringAnimation(
                            keyPath: "transform",
                            response: wasPress ? 0.24 : 0.26,
                            dampingFraction: wasPress ? 0.68 : 0.70,
                            from: fromT,
                            to: toT
                        )
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        l.transform = toT
                        CATransaction.commit()
                        l.add(anim, forKey: "spaceBtnSpring")
                    }
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    createBgLayer.transform = toT
                    createIconLayer.transform = toT
                    CATransaction.commit()
                }
            }
        }

        scrollView.frame = CGRect(x: scrollX, y: 0, width: scrollW, height: h)

        let slotW: CGFloat = snapshot.isCompact ? 14 : 22
        let slotH: CGFloat = 28
        let totalDotsW = CGFloat(snapshot.spaces.count) * slotW + 4
        let docW = max(scrollW, totalDotsW)
        dotsDocument.frame = CGRect(x: 0, y: 0, width: docW, height: h)
        let startX = max(2, (docW - CGFloat(snapshot.spaces.count) * slotW) / 2)
        let dotY = (h - slotH) / 2

        var newSlots: [(id: String, slotRect: CGRect)] = []
        var activeRingTarget: CGRect?

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (idx, space) in snapshot.spaces.enumerated() {
            let slotRect = CGRect(x: startX + CGFloat(idx) * slotW, y: dotY, width: slotW, height: slotH)
            newSlots.append((space.id, slotRect))
            let active = (space.id == snapshot.activeSpaceId)
            let hovered = (hoveredID == space.id)
            let pressed = (pressedID == space.id)
            let diam: CGFloat = active ? 7 : 6
            let targetScale: CGFloat = pressed ? 0.93 : (hovered ? 1.05 : 1.0)
            let circleRect = CGRect(x: slotRect.midX - diam / 2, y: slotRect.midY - diam / 2, width: diam, height: diam)

            let dLayer: CALayer
            let isNewDot: Bool
            if let existing = dotLayers[space.id] {
                dLayer = existing
                isNewDot = false
            } else {
                let l = CALayer()
                dotsDocument.layer?.addSublayer(l)
                dotLayers[space.id] = l
                dLayer = l
                isNewDot = true
            }
            dLayer.frame = circleRect
            dLayer.cornerRadius = diam / 2
            dLayer.backgroundColor = nsCGColor(space.swiftUIColor)
            dLayer.opacity = active ? 1.0 : 0.55

            let prevScale = lastDotScales[space.id] ?? 1.0
            if abs(targetScale - prevScale) > 0.0001 {
                let wasPress = pressed || prevScale < 0.99
                lastDotScales[space.id] = targetScale
                let toT = CATransform3DMakeScale(targetScale, targetScale, 1)
                if !isNewDot && !snapshot.reduceMotion {
                    let fromT = (dLayer.presentation()?.value(forKeyPath: "transform") as? CATransform3D) ?? dLayer.transform
                    let anim = swiftUISpringAnimation(
                        keyPath: "transform",
                        response: wasPress ? 0.24 : 0.26,
                        dampingFraction: wasPress ? 0.68 : 0.70,
                        from: fromT,
                        to: toT
                    )
                    dLayer.transform = toT
                    dLayer.add(anim, forKey: "spaceDotSpring")
                } else {
                    dLayer.transform = toT
                }
            }

            let dropLayer: CALayer
            if let existing = dropHighlightLayers[space.id] {
                dropLayer = existing
            } else {
                let l = CALayer()
                l.cornerRadius = 6
                l.cornerCurve = .continuous
                l.borderWidth = 1
                dotsDocument.layer?.addSublayer(l)
                dropHighlightLayers[space.id] = l
                dropLayer = l
            }
            if snapshot.dropTargetSpaceId == space.id {
                dropLayer.isHidden = false
                dropLayer.frame = slotRect
                dropLayer.borderColor = nsCGColor(snapshot.palette.accent)
            } else {
                dropLayer.isHidden = true
            }

            if active {
                activeRingTarget = CGRect(x: slotRect.midX - (diam / 2 + 2), y: slotRect.midY - (diam / 2 + 2), width: diam + 4, height: diam + 4)
            }
        }
        CATransaction.commit()
        dotSlots = newSlots

        if let activeRingTarget {
            let ringPath = CGPath(ellipseIn: CGRect(origin: .zero, size: activeRingTarget.size), transform: nil)
            if animatedRing && !activeRingLayer.isHidden {
                let startFrame = activeRingLayer.presentation()?.frame ?? activeRingLayer.frame
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                activeRingLayer.frame = startFrame
                CATransaction.commit()
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.24)
                CATransaction.setAnimationTimingFunction(pathTimingFunction())
                activeRingLayer.isHidden = false
                activeRingLayer.frame = activeRingTarget
                activeRingLayer.path = ringPath
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                activeRingLayer.isHidden = false
                activeRingLayer.frame = activeRingTarget
                activeRingLayer.path = ringPath
                CATransaction.commit()
            }
            // Center active space dot in scroll viewport if overflowed
            if docW > scrollW + 1, let activeSlot = dotSlots.first(where: { $0.id == snapshot.activeSpaceId })?.slotRect {
                let targetOriginX = min(max(0, activeSlot.midX - scrollW / 2), docW - scrollW)
                scrollView.contentView.scroll(to: NSPoint(x: targetOriginX, y: 0))
            }
        } else {
            activeRingLayer.isHidden = true
        }
    }

    // MARK: - Pointer, Drag Drop Zone & Creation Menu

    func hitTestSpaceDropID(atSidebarPoint sbPt: CGPoint) -> String? {
        guard let window, let contentH = window.contentView?.bounds.height else { return nil }
        let globalX = snapshot.sidebarGlobalOrigin.x + sbPt.x
        let globalY = snapshot.sidebarGlobalOrigin.y + sbPt.y
        let winPt = NSPoint(x: globalX, y: contentH - globalY)
        let localPt = convert(winPt, from: nil)
        guard bounds.contains(localPt) else { return nil }
        let inDoc = convert(localPt, to: dotsDocument)
        return dotSlots.first(where: { $0.slotRect.contains(inDoc) })?.id
    }

    private func hitTarget(at localPt: CGPoint) -> String? {
        if !createRect.isEmpty && createRect.contains(localPt) { return "create" }
        let inDoc = convert(localPt, to: dotsDocument)
        return dotSlots.first(where: { $0.slotRect.contains(inDoc) })?.id
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = hitTarget(at: pt)
        if next != hoveredID {
            hoveredID = next
            if let next, next != "create", let space = snapshot.spaces.first(where: { $0.id == next }) {
                toolTip = space.name
            } else if next == "create" {
                toolTip = tr("Crear")
            } else {
                toolTip = nil
            }
            layoutScrollGeometry(animatedRing: false)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredID != nil {
            hoveredID = nil
            toolTip = nil
            layoutScrollGeometry(animatedRing: false)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pressedID = hitTarget(at: pt)
        if pressedID != nil {
            layoutScrollGeometry(animatedRing: false)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let pid = pressedID
        if pressedID != nil {
            pressedID = nil
            layoutScrollGeometry(animatedRing: false)
        }
        guard let target = hitTarget(at: pt), (pid == nil || pid == target) else { return }
        if target == "create" {
            let menu = buildCreationMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: createRect.minX, y: createRect.maxY + 4), in: self)
        } else {
            callbacks.onSelectSpace(target)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let target = hitTarget(at: pt), target != "create" else { return nil }
        return buildSpaceMenu()
    }

    func buildCreationMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(tr("Nueva pestaña")) { [weak self] in self?.callbacks.onNewTab() })
        if !snapshot.privateBrowsing {
            menu.addItem(makeMenuItem(tr("Nueva carpeta")) { [weak self] in self?.callbacks.onNewFolder() })
            menu.addItem(makeMenuItem(tr("Crear nuevo Espacio")) { [weak self] in self?.callbacks.onCreateSpace() })
        }
        return menu
    }

    func buildSpaceMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(tr("Personalizar espacio")) { [weak self] in self?.callbacks.onEditSpaces() })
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
        var items: [NSAccessibilityElement] = dotSlots.compactMap { slot in
            guard let space = snapshot.spaces.first(where: { $0.id == slot.id }) else { return nil }
            let frameInSelf = dotsDocument.convert(slot.slotRect, to: self)
            let el = SidebarActionAccessibilityElement(
                parent: self,
                role: .button,
                label: space.name,
                value: nil,
                frameInParent: frameInSelf
            ) { [weak self] in self?.callbacks.onSelectSpace(space.id) }
            el.setAccessibilitySelected(space.id == snapshot.activeSpaceId)
            return el
        }
        if !createRect.isEmpty {
            items.append(SidebarActionAccessibilityElement(
                parent: self,
                role: .button,
                label: tr("Crear"),
                value: nil,
                frameInParent: createRect
            ) { [weak self] in
                guard let self else { return }
                let m = self.buildCreationMenu()
                m.popUp(positioning: nil, at: NSPoint(x: self.createRect.minX, y: self.createRect.maxY + 4), in: self)
            })
        }
        return items
    }

    #if VERTICAL_ISOLATED_BUILD
    // MARK: - QA Helpers

    var qaDebugState: (dotCount: Int, activeSpaceId: String, a11yCount: Int, hasCreateBtn: Bool) {
        (dotSlots.count, snapshot.activeSpaceId, accessibilityChildren()?.count ?? 0, !createRect.isEmpty)
    }

    func qaCheckDotPressSpring(spaceIndex: Int) -> Bool {
        guard let window, dotSlots.indices.contains(spaceIndex) else { return false }
        let slot = dotSlots[spaceIndex]
        let ptInSelf = dotsDocument.convert(NSPoint(x: slot.slotRect.midX, y: slot.slotRect.midY), to: self)
        let winPt = convert(ptInSelf, to: nil)
        let t = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 9501, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: t + 0.05, windowNumber: window.windowNumber, context: nil, eventNumber: 9502, clickCount: 1, pressure: 0) else { return false }
        mouseDown(with: down)
        let ok = dotLayers[slot.id]?.animation(forKey: "spaceDotSpring") is CASpringAnimation
        mouseUp(with: up)
        return ok
    }
    #endif
}

// MARK: - Space Header View (Exp D)

struct AppKitSpaceHeaderSnapshot: Equatable {
    let space: SpaceModel?
    let symbolName: String?
    let spaceTransitionDirection: Int
    let palette: ChromePalette
    let reduceMotion: Bool
    let width: CGFloat
}

struct AppKitSpaceHeaderRepresentable: NSViewRepresentable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    let snapshot: AppKitSpaceHeaderSnapshot
    let onEditSpaces: () -> Void

    func makeNSView(context: Context) -> AppKitSpaceHeaderNSView {
        AppKitSpaceHeaderNSView(snapshot: snapshot, onEditSpaces: onEditSpaces)
    }

    func updateNSView(_ nsView: AppKitSpaceHeaderNSView, context: Context) {
        nsView.apply(snapshot: snapshot, onEditSpaces: onEditSpaces)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppKitSpaceHeaderNSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? snapshot.width, height: 32)
    }
}

final class AppKitSpaceHeaderNSView: NSView {
    #if VERTICAL_ISOLATED_BUILD
    static weak var qaLatestInstance: AppKitSpaceHeaderNSView?
    #endif
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    private var snapshot: AppKitSpaceHeaderSnapshot
    private var onEditSpaces: () -> Void
    private let slideContainer = FlippedContainerNSView()
    private let iconLayer = CALayer()
    private let emojiField = NSTextField(labelWithString: "")
    private let nameField = NSTextField(labelWithString: "")
    private let editBgLayer = CALayer()
    private let editIconLayer = CALayer()
    private var editRect: CGRect = .zero
    private var editHovered = false
    private var lastLaidOutWidth: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    init(snapshot: AppKitSpaceHeaderSnapshot, onEditSpaces: @escaping () -> Void) {
        self.snapshot = snapshot
        self.onEditSpaces = onEditSpaces
        super.init(frame: CGRect(x: 0, y: 0, width: max(1, snapshot.width), height: 32))
        #if VERTICAL_ISOLATED_BUILD
        Self.qaLatestInstance = self
        #endif
        wantsLayer = true
        layer?.isGeometryFlipped = true

        slideContainer.wantsLayer = true
        slideContainer.layer?.isGeometryFlipped = true
        slideContainer.autoresizingMask = [.width, .height]
        slideContainer.frame = bounds
        addSubview(slideContainer)

        iconLayer.contentsGravity = .center
        iconLayer.contentsScale = 2
        slideContainer.layer?.addSublayer(iconLayer)

        [emojiField, nameField].forEach { f in
            f.isEditable = false
            f.isSelectable = false
            f.isBordered = false
            f.drawsBackground = false
            f.lineBreakMode = .byTruncatingTail
            f.maximumNumberOfLines = 1
            f.cell?.truncatesLastVisibleLine = true
            slideContainer.addSubview(f)
        }
        emojiField.font = NSFont.systemFont(ofSize: 14)
        nameField.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)

        editBgLayer.cornerRadius = 6
        editBgLayer.cornerCurve = .continuous
        slideContainer.layer?.addSublayer(editBgLayer)
        editIconLayer.contentsGravity = .center
        editIconLayer.contentsScale = 2
        slideContainer.layer?.addSublayer(editIconLayer)

        configure(spaceChanged: false)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 32)
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastLaidOutWidth) > 0.5 {
            configure(spaceChanged: false)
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

    func apply(snapshot next: AppKitSpaceHeaderSnapshot, onEditSpaces nextEdit: @escaping () -> Void) {
        let old = self.snapshot
        self.snapshot = next
        self.onEditSpaces = nextEdit
        if next == old { return }
        configure(spaceChanged: next.space?.id != old.space?.id)
    }

    private func configure(spaceChanged: Bool) {
        guard let space = snapshot.space else {
            slideContainer.isHidden = true
            return
        }
        slideContainer.isHidden = false
        let w = bounds.width > 1 ? bounds.width : snapshot.width
        lastLaidOutWidth = bounds.width > 1 ? bounds.width : snapshot.width
        let topPad: CGFloat = 8
        let rowH: CGFloat = 20
        let cy = topPad + rowH / 2

        if spaceChanged && !snapshot.reduceMotion {
            let forward = snapshot.spaceTransitionDirection >= 0
            let shift = max(80, w)
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = forward ? shift : -shift
            slide.toValue = 0
            slide.duration = 0.24
            slide.timingFunction = pathTimingFunction()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.24
            fade.timingFunction = pathTimingFunction()
            slideContainer.layer?.add(slide, forKey: "hdrSlide")
            slideContainer.layer?.add(fade, forKey: "hdrFade")
        }

        editRect = CGRect(x: w - 12 - 20, y: topPad, width: 20, height: 20)
        toolTip = nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var textX: CGFloat = 12
        if let symbol = snapshot.symbolName {
            emojiField.isHidden = true
            iconLayer.isHidden = false
            let iconRect = CGRect(x: 12, y: cy - 8, width: 16, height: 16)
            iconLayer.frame = iconRect
            iconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
                name: symbol,
                pointSize: 14,
                weight: .regular,
                color: NSColor(space.swiftUIColor)
            )
            textX = iconRect.maxX + 8
        } else {
            iconLayer.isHidden = true
            emojiField.isHidden = false
            emojiField.stringValue = space.icon
            let ef = emojiField.sizeThatFits(NSSize(width: 40, height: rowH))
            emojiField.frame = CGRect(x: 12, y: cy - ceil(ef.height) / 2, width: ceil(ef.width), height: ceil(ef.height))
            textX = emojiField.frame.maxX + 8
        }

        editBgLayer.frame = editRect
        editBgLayer.backgroundColor = editHovered ? NSColor(snapshot.palette.control).cgColor : NSColor.clear.cgColor
        editIconLayer.frame = editRect
        editIconLayer.contents = SidebarSymbolCache.tintedSymbolCGImage(
            name: "pencil",
            pointSize: 12,
            weight: .medium,
            color: NSColor(editHovered ? snapshot.palette.text : snapshot.palette.secondary)
        )
        CATransaction.commit()

        nameField.stringValue = space.name
        nameField.textColor = NSColor(snapshot.palette.text)
        let maxNameW = max(16, editRect.minX - textX - 8)
        let nf = nameField.sizeThatFits(NSSize(width: maxNameW, height: rowH))
        nameField.frame = CGRect(x: textX, y: cy - ceil(nf.height) / 2, width: min(maxNameW, ceil(nf.width)), height: ceil(nf.height))
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let inside = editRect.contains(pt)
        if inside != editHovered {
            editHovered = inside
            toolTip = inside ? tr("Personalizar espacio") : nil
            configure(spaceChanged: false)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if editHovered {
            editHovered = false
            toolTip = nil
            configure(spaceChanged: false)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if editRect.contains(pt) { onEditSpaces() }
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityChildren() -> [Any]? {
        guard let space = snapshot.space else { return [] }
        return [
            SidebarActionAccessibilityElement(
                parent: self,
                role: .staticText,
                label: space.name,
                value: nil,
                frameInParent: nameField.frame
            ) {},
            SidebarActionAccessibilityElement(
                parent: self,
                role: .button,
                label: tr("Personalizar espacio"),
                value: nil,
                frameInParent: editRect
            ) { [weak self] in self?.onEditSpaces() }
        ]
    }

    #if VERTICAL_ISOLATED_BUILD
    var qaDebugState: (spaceName: String, a11yCount: Int, editWidth: CGFloat) {
        (nameField.stringValue, accessibilityChildren()?.count ?? 0, editRect.width)
    }
    #endif
}
