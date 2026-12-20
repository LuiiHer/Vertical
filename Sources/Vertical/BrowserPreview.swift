import WebKitAudioSPI
import AppKit
import WebKit

enum LinkContextAction {
    case newTab
    case backgroundTab
    case newWindow
    case privateWindow
    case peek
    case float
    case copyLink
    case downloadURL
}

enum PageContextAction {
    case back
    case forward
    case reload
    case savePage
    case exportPDF
    case printPage
    case viewSource
    case openInspector
    case safariInspectorGuide
    case siteTweaks
    case hidePageElement
    case openImageNewTab(URL)
    case openImageBackground(URL)
    case openImageNewWindow(URL)
    case downloadImage(URL)
    case saveImageAs(URL)
    case copyImageURL(URL)
    case setDesktopWallpaper(URL)
    case searchWeb(String)
    case openMediaNewTab(URL)
    case togglePictureInPicture
}

struct WebContextSnapshot {
    var linkURL: URL?
    var imageURL: URL?
    var mediaURL: URL?
    var mediaKind: String?
    var selectedText: String = ""
    var isEditable: Bool = false
    var updatedAt: Date = Date()
}

protocol PageInputHost: AnyObject {
    func isDisplayingPage(_ view: NSView) -> Bool
}

final class VerticalWebView: WKWebView {
    var nativeAudioObservation: VerticalAudioObservation?
    var nativeAudible = false
    var hasPictureInPicture = false
    var sharesOpenerContentController = false

    var contextMenuLink: (url: URL, at: Date)?
    var contextSnapshot: WebContextSnapshot?
    var isPeekEnabled: () -> Bool = { true }
    var isFloatEnabled: () -> Bool = { true }
    var hasAppliedSiteTweaks = false
    var canEditSiteTweaks: () -> Bool = { false }
    var isDeveloperModeEnabled: () -> Bool = { false }
    var onContextLinkAction: ((LinkContextAction, URL) -> Void)?
    var onPageContextAction: ((PageContextAction) -> Void)?

    private struct MenuTarget {
        let action: LinkContextAction
        let url: URL
    }
    private final class MenuBox: NSObject {
        let target: MenuTarget
        init(_ target: MenuTarget) { self.target = target }
    }
    private final class PageMenuBox: NSObject {
        let action: PageContextAction
        init(_ action: PageContextAction) { self.action = action }
    }

    private func removeMenuItems(in menu: NSMenu, identifiers: Set<String>) {
        for idx in stride(from: menu.items.count - 1, through: 0, by: -1) {
            if let id = menu.items[idx].identifier?.rawValue, identifiers.contains(id) {
                menu.removeItem(at: idx)
            }
        }
    }

    private func localizeNativeWebKitMenuItems(_ menu: NSMenu) {
        let map: [String: String] = [
            "WKMenuItemIdentifierCopy": tr("Copiar"),
            "WKMenuItemIdentifierPaste": tr("Pegar"),
            "WKMenuItemIdentifierCopyLink": tr("Copiar dirección del enlace"),
            "WKMenuItemIdentifierCopyLinkWithHighlight": tr("Copiar enlace con resaltado"),
            "WKMenuItemIdentifierCopyImage": tr("Copiar imagen"),
            "WKMenuItemIdentifierCopyImageLocation": tr("Copiar dirección de la imagen"),
            "WKMenuItemIdentifierCopyMediaLink": tr("Copiar dirección del medio"),
            "WKMenuItemIdentifierDownloadMedia": tr("Descargar medio"),
            "WKMenuItemIdentifierOpenFrameInNewWindow": tr("Abrir marco en una ventana nueva"),
            "WKMenuItemIdentifierOpenMediaInNewWindow": tr("Abrir medio en una ventana nueva"),
            "WKMenuItemIdentifierInspectElement": tr("Inspeccionar elemento")
        ]
        for item in menu.items {
            if let id = item.identifier?.rawValue, let title = map[id] {
                item.title = title
            }
        }
    }

    private func cleanupMenuSeparators(_ menu: NSMenu) {
        for idx in stride(from: menu.items.count - 1, through: 0, by: -1) {
            guard menu.items[idx].isSeparatorItem else { continue }
            let isFirst = idx == 0
            let isLast = idx == menu.items.count - 1
            let prevIsSep = idx > 0 && menu.items[idx - 1].isSeparatorItem
            if isFirst || isLast || prevIsSep {
                menu.removeItem(at: idx)
            }
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        defer {
            localizeNativeWebKitMenuItems(menu)
            cleanupMenuSeparators(menu)
        }
        let snapshot = contextSnapshot.flatMap { Date().timeIntervalSince($0.updatedAt) < 2.0 ? $0 : nil }
        let linkURL = (contextMenuLink.flatMap { Date().timeIntervalSince($0.at) < 2.0 ? $0.url : nil }) ?? snapshot?.linkURL

        if let url = linkURL {
            let copyLinkID = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopyLink")
            let hasNativeCopyLink = menu.items.contains { $0.identifier == copyLinkID }

            // Remove WebKit's default link open/download items to avoid semantic duplicates
            // and mixed OS-language entries; Vertical routes these into its own windows/downloads.
            removeMenuItems(in: menu, identifiers: [
                "WKMenuItemIdentifierOpenLinkInNewWindow",
                "WKMenuItemIdentifierDownloadLinkedFile"
            ])

            var custom: [NSMenuItem] = []
            func makeItem(_ title: String, action: LinkContextAction, id: String) -> NSMenuItem {
                let item = NSMenuItem(title: title, action: #selector(handleContextLinkMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = MenuBox(MenuTarget(action: action, url: url))
                item.identifier = NSUserInterfaceItemIdentifier(id)
                return item
            }

            custom.append(makeItem(tr("Abrir enlace en una pestaña nueva"), action: .newTab, id: "VerticalMenuOpenLinkInNewTab"))
            custom.append(makeItem(tr("Abrir enlace en segundo plano"), action: .backgroundTab, id: "VerticalMenuOpenLinkInBackground"))
            custom.append(makeItem(tr("Abrir enlace en una ventana nueva"), action: .newWindow, id: "VerticalMenuOpenLinkInNewWindow"))
            custom.append(makeItem(tr("Abrir enlace en una ventana privada"), action: .privateWindow, id: "VerticalMenuOpenLinkInPrivateWindow"))
            if isPeekEnabled() {
                custom.append(makeItem(tr("Abrir enlace en Glance"), action: .peek, id: "VerticalMenuOpenLinkInPeek"))
            }
            if isFloatEnabled() {
                custom.append(makeItem(tr("Abrir enlace en Float"), action: .float, id: "VerticalMenuOpenLinkInFloat"))
            }
            custom.append(makeItem(tr("Descargar archivo enlazado"), action: .downloadURL, id: "VerticalMenuDownloadLinkedFile"))
            if !hasNativeCopyLink {
                custom.append(makeItem(tr("Copiar dirección del enlace"), action: .copyLink, id: "VerticalMenuCopyLinkAddress"))
            }

            var insertIndex = 0
            for item in custom {
                menu.insertItem(item, at: insertIndex)
                insertIndex += 1
            }
            if menu.items.count > insertIndex, !menu.items[insertIndex].isSeparatorItem {
                menu.insertItem(.separator(), at: insertIndex)
            }
        }

        func makePageItem(_ title: String, action: PageContextAction, id: String, enabled: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(handlePageContextMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = PageMenuBox(action)
            item.identifier = NSUserInterfaceItemIdentifier(id)
            item.isEnabled = enabled
            return item
        }

        defer {
            if canEditSiteTweaks() {
                menu.addItem(.separator())
                menu.addItem(makePageItem(tr("Site Tweaks…"), action: .siteTweaks, id: "VerticalSiteTweaks"))
                menu.addItem(makePageItem(tr("Hide an Element…"), action: .hidePageElement, id: "VerticalHideElement"))
            }
        }

        // Image context (e.g., <img>, Figma previews, etc.) - preserve native Copy Image / Copy Subject / Look Up
        if let imageURL = snapshot?.imageURL {
            // Remove WebKit's open/download/copy-location duplicates so Vertical items are canonical & UI-localized.
            removeMenuItems(in: menu, identifiers: [
                "WKMenuItemIdentifierOpenImageInNewWindow",
                "WKMenuItemIdentifierDownloadImage",
                "WKMenuItemIdentifierCopyImageLocation"
            ])
            var imgItems: [NSMenuItem] = []
            imgItems.append(makePageItem(tr("Abrir imagen en una pestaña nueva"), action: .openImageNewTab(imageURL), id: "VerticalMenuOpenImageNewTab"))
            imgItems.append(makePageItem(tr("Abrir imagen en segundo plano"), action: .openImageBackground(imageURL), id: "VerticalMenuOpenImageBackground"))
            imgItems.append(makePageItem(tr("Abrir imagen en una ventana nueva"), action: .openImageNewWindow(imageURL), id: "VerticalMenuOpenImageNewWindow"))
            if SecuritySanitizers.isContextImageDownloadURL(imageURL) {
                imgItems.append(makePageItem(tr("Descargar imagen"), action: .downloadImage(imageURL), id: "VerticalMenuDownloadImage"))
                imgItems.append(makePageItem(tr("Guardar imagen como…"), action: .saveImageAs(imageURL), id: "VerticalMenuSaveImageAs"))
            }
            imgItems.append(makePageItem(tr("Copiar dirección de la imagen"), action: .copyImageURL(imageURL), id: "VerticalMenuCopyImageURL"))
            if imageURL.scheme?.lowercased().hasPrefix("http") == true {
                imgItems.append(makePageItem(tr("Usar imagen como fondo de escritorio…"), action: .setDesktopWallpaper(imageURL), id: "VerticalMenuSetWallpaper"))
            }
            var idx = linkURL == nil ? 0 : menu.items.count
            if linkURL != nil && !menu.items.isEmpty && menu.items.last?.isSeparatorItem != true {
                menu.addItem(.separator())
                idx = menu.items.count
            }
            for item in imgItems {
                menu.insertItem(item, at: idx)
                idx += 1
            }
            if linkURL == nil, menu.items.count > idx, !menu.items[idx].isSeparatorItem {
                menu.insertItem(.separator(), at: idx)
            }
            return
        }

        guard linkURL == nil else { return }

        // Editable form field: preserve native Cut/Copy/Paste, Spelling, Bitwarden & site items
        if snapshot?.isEditable == true {
            return
        }

        // Text selection context: add web search using user's configured search engine
        if let sel = snapshot?.selectedText, !sel.isEmpty {
            removeMenuItems(in: menu, identifiers: ["WKMenuItemIdentifierSearchWeb"])
            let clipped = sel.count > 36 ? String(sel.prefix(36)) + "…" : sel
            let item = makePageItem(tr("Buscar «%@» en la web", clipped), action: .searchWeb(sel), id: "VerticalMenuSearchSelection")
            menu.insertItem(item, at: 0)
            if menu.items.count > 1, !menu.items[1].isSeparatorItem {
                menu.insertItem(.separator(), at: 1)
            }
            return
        }

        // Media context (video/audio)
        if let mediaURL = snapshot?.mediaURL {
            if snapshot?.mediaKind == "video" {
                removeMenuItems(in: menu, identifiers: ["WKMenuItemIdentifierTogglePictureInPicture"])
            }
            var mediaItems: [NSMenuItem] = [
                makePageItem(tr("Abrir medio en una pestaña nueva"), action: .openMediaNewTab(mediaURL), id: "VerticalMenuOpenMediaNewTab")
            ]
            if snapshot?.mediaKind == "video" {
                mediaItems.append(makePageItem(tr("Picture in Picture"), action: .togglePictureInPicture, id: "VerticalMenuTogglePiP"))
            }
            var idx = 0
            for item in mediaItems {
                menu.insertItem(item, at: idx)
                idx += 1
            }
            if menu.items.count > idx, !menu.items[idx].isSeparatorItem {
                menu.insertItem(.separator(), at: idx)
            }
            return
        }

        // Empty page background context: replace WebKit's OS-localized navigation items with Vertical's UI-localized ones.
        removeMenuItems(in: menu, identifiers: [
            "WKMenuItemIdentifierGoBack",
            "WKMenuItemIdentifierGoForward",
            "WKMenuItemIdentifierReload"
        ])
        var pageItems: [NSMenuItem] = [
            makePageItem(tr("Atrás"), action: .back, id: "VerticalMenuGoBack", enabled: canGoBack),
            makePageItem(tr("Adelante"), action: .forward, id: "VerticalMenuGoForward", enabled: canGoForward),
            makePageItem(tr("Recargar"), action: .reload, id: "VerticalMenuReload")
        ]
        pageItems.append(.separator())
        let isPDF = url?.pathExtension.lowercased() == "pdf"
        pageItems.append(makePageItem(isPDF ? tr("Guardar PDF…") : tr("Guardar página como archivo web (.webarchive)…"), action: .savePage, id: "VerticalMenuSavePage"))
        pageItems.append(makePageItem(tr("Exportar página como PDF…"), action: .exportPDF, id: "VerticalMenuExportPDF"))
        pageItems.append(makePageItem(tr("Print…"), action: .printPage, id: "VerticalMenuPrint"))
        pageItems.append(.separator())
        pageItems.append(makePageItem(tr("Ver código fuente"), action: .viewSource, id: "VerticalMenuViewSource"))
        if isDeveloperModeEnabled() {
            pageItems.append(makePageItem(tr("Abrir Inspector web"), action: .openInspector, id: "VerticalMenuOpenInspector"))
        }

        var idx = 0
        for item in pageItems {
            menu.insertItem(item, at: idx)
            idx += 1
        }
        if menu.items.count > idx, !menu.items[idx].isSeparatorItem {
            menu.insertItem(.separator(), at: idx)
        }
    }

    @objc private func handleContextLinkMenu(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? MenuBox else { return }
        onContextLinkAction?(box.target.action, box.target.url)
    }

    @objc private func handlePageContextMenu(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? PageMenuBox else { return }
        onPageContextAction?(box.action)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    var acceptsPageInput: Bool {
        guard let superview, let window, !window.isMiniaturized, !isHiddenOrHasHiddenAncestor else {
            return false
        }
        var current: NSView? = self
        while let view = current {
            if view.alphaValue <= 0 { return false }
            current = view.superview
        }
        if let host = superview as? PageInputHost {
            return host.isDisplayingPage(self)
        }
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsPageInput else { return nil }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsPageInput else { return [] }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsPageInput else { return [] }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard acceptsPageInput else { return false }
        return super.performDragOperation(sender)
    }

}

final class PreviewLinkHandler: NSObject, WKScriptMessageHandler {
    static let world = WKContentWorld.world(name: "VerticalLinkPreview")
    static let name = "verticalPreviewLink"

    private let open: (WKScriptMessage) -> Void

    init(open: @escaping (WKScriptMessage) -> Void) { self.open = open }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        open(message)
    }

    private static let linkScript = WKUserScript(source: """
        (() => {
        if (window.__verticalPreviewLinkInstalled) return;
        window.__verticalPreviewLinkInstalled = true;
        let hadContextLink = false;

        document.addEventListener('click', event => {
            if (!event.isTrusted || event.button !== 0 || event.metaKey || event.ctrlKey ||
                (!event.shiftKey && !event.altKey)) return;
            const link = event.target instanceof Element ? event.target.closest('a[href]') : null;
            if (!link || link.hasAttribute('download') || !/^https?:$/i.test(link.protocol)) return;
            if (event.shiftKey) {
                event.preventDefault();
                event.stopImmediatePropagation();
                window.webkit.messageHandlers.verticalPreviewLink.postMessage({ action: 'peek', url: link.href });
            } else if (event.altKey) {
                event.preventDefault();
                event.stopImmediatePropagation();
                window.webkit.messageHandlers.verticalPreviewLink.postMessage({ action: 'littleArc', url: link.href });
            }
        }, true);

        document.addEventListener('contextmenu', event => {
            const target = event.target instanceof Element ? event.target : null;
            const link = target ? target.closest('a[href]') : null;
            const linkUrl = (link && /^https?:$/i.test(link.protocol)) ? link.href : null;
            const img = target ? (target.tagName === 'IMG' ? target : target.closest('img')) : null;
            const imgSrc = img ? (img.currentSrc || img.src || '') : '';
            const imageUrl = /^(https?|data|blob):/i.test(imgSrc) ? imgSrc : null;
            const media = target ? target.closest('video, audio') : null;
            const mediaSrc = media ? (media.currentSrc || media.src || '') : '';
            const mediaUrl = /^https?:/i.test(mediaSrc) ? mediaSrc : null;
            const mediaKind = media ? media.tagName.toLowerCase() : null;
            const isEditable = !!(target && (target.isContentEditable || target.closest('input, textarea, [contenteditable=""], [contenteditable="true"]')));
            const selectedText = !isEditable ? String(window.getSelection()?.toString() || '').trim().slice(0, 240) : '';

            if (linkUrl) {
                hadContextLink = true;
                window.webkit.messageHandlers.verticalPreviewLink.postMessage({ action: 'contextLink', url: linkUrl });
            } else if (hadContextLink) {
                hadContextLink = false;
                window.webkit.messageHandlers.verticalPreviewLink.postMessage({ action: 'contextLinkClear' });
            }
            window.webkit.messageHandlers.verticalPreviewLink.postMessage({
                action: 'contextSnapshot',
                linkUrl: linkUrl,
                imageUrl: imageUrl,
                mediaUrl: mediaUrl,
                mediaKind: mediaKind,
                selectedText: selectedText,
                isEditable: isEditable
            });
        }, true);

        document.addEventListener('dragstart', event => {
            const link = event.target instanceof Element ? event.target.closest('a[href]') : null;
            if (!link || !/^https?:$/i.test(link.protocol)) return;
            try {
                event.dataTransfer.setData('text/uri-list', link.href);
                event.dataTransfer.setData('text/plain', link.href);
            } catch {}
        }, true);

        document.addEventListener('drop', event => {
            const target = event.target instanceof Element ? event.target : null;
            if (target && target.closest('input, textarea, [contenteditable=""], [contenteditable="true"]')) return;
            const raw = event.dataTransfer?.getData('text/uri-list') || '';
            const firstLine = raw.split(/\\r?\\n/).find(l => l.trim() && !l.trim().startsWith('#')) || '';
            if (firstLine && /^https?:\\/\\//i.test(firstLine.trim())) {
                event.preventDefault();
                window.webkit.messageHandlers.verticalPreviewLink.postMessage({ action: 'peek', url: firstLine.trim() });
            }
        }, true);
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    static func install(in web: WKWebView, open: @escaping (WKScriptMessage) -> Void) {
        let controller = web.configuration.userContentController
        controller.add(PreviewLinkHandler(open: open), contentWorld: world, name: name)
        controller.addUserScript(linkScript)
    }
}

final class PreviewInteractionPanel: NSPanel {
    var onUserInteraction: ((NSEvent) -> Void)?
    weak var pageWebView: WKWebView?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let inPage = pageWebView.map { contentView?.hitTest(event.locationInWindow)?.isDescendant(of: $0) == true } ?? false
            isMovableByWindowBackground = !inPage
            onUserInteraction?(event)
        case .leftMouseUp:
            onUserInteraction?(event)
            super.sendEvent(event)
            isMovableByWindowBackground = true
            return
        case .keyDown:
            onUserInteraction?(event)
        default:
            break
        }
        super.sendEvent(event)
    }
}

final class BrowserPreview: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    let web: WKWebView
    let initialURL: URL
    let spaceID: String
    var promote: ((String?) -> Void)?
    var openInFloat: (() -> Void)?
    var onNavigateRaw: ((String) -> Void)?
    var onPageInteraction: ((WKWebView) -> Void)?
    var closed: (() -> Void)?
    private(set) var window: NSWindow?
    private(set) var popover: NSPopover?
    private(set) var urlField: NSTextField?
    private(set) var backButton: NSButton?
    private(set) var forwardButton: NSButton?
    private(set) var reloadButton: NSButton?
    private(set) var openTabButton: NSButton?
    private(set) var openFloatButton: NSButton?
    private(set) var closeButton: NSButton?
    private(set) var dimView: NSView?
    private var promoting = false
    private var handingOffToFloat = false
    private var didNotifyClosed = false
    private var observations: [NSKeyValueObservation] = []

    init(web: WKWebView, url: URL, spaceID: String = "") {
        self.web = web
        initialURL = url
        self.spaceID = spaceID
    }

    deinit {
        observations.forEach { $0.invalidate() }
    }

    func showPeek(in anchor: NSView, privateBrowsing: Bool, spaceColor: NSColor? = nil) {
        installDimOverlay(in: anchor)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let targetWidth = min(820, max(720, anchor.bounds.width - 40))
        let targetHeight = min(620, max(520, anchor.bounds.height - 50))
        let size = NSSize(width: targetWidth, height: targetHeight)
        popover.contentSize = size
        let controller = content(title: privateBrowsing ? tr("Glance privado") : tr("Glance"),
                                 spaces: [], size: size, isFloat: false, spaceColor: spaceColor)
        popover.contentViewController = controller
        popover.delegate = self
        self.popover = popover
        popover.show(relativeTo: NSRect(x: anchor.bounds.midX, y: anchor.bounds.maxY - 16, width: 1, height: 1),
                     of: anchor, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.popover?.contentViewController?.view.window?.makeKey()
            self.web.becomeFirstResponder()
        }
    }

    func showLittleWindow(spaces: [(id: String, name: String)], focusAddressBar: Bool = false, spaceColor: NSColor? = nil) {
        let size = NSSize(width: 780, height: 550)
        let panel = PreviewInteractionPanel(contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.pageWebView = web
        panel.onUserInteraction = { [weak self, weak panel] event in
            guard let self, let panel else { return }
            let isInPage: Bool
            if event.type == .keyDown {
                isInPage = (panel.firstResponder as? NSView)?.isDescendant(of: self.web) == true
            } else {
                isInPage = panel.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: self.web) == true
            }
            if isInPage {
                self.onPageInteraction?(self.web)
            }
        }
        let window: NSPanel = panel
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.title = tr("Vertical Alpha — Float")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 440, height: 320)
        window.contentViewController = content(title: tr("Float"), spaces: spaces, size: size, isFloat: true, spaceColor: spaceColor)
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        if focusAddressBar {
            DispatchQueue.main.async { [weak self] in
                guard let self, let field = self.urlField else { return }
                self.window?.makeFirstResponder(field)
                field.selectText(nil)
            }
        }
    }

    private func installDimOverlay(in anchor: NSView) {
        dimView?.removeFromSuperview()
        let overlay = NSView(frame: anchor.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        anchor.addSubview(overlay)
        dimView = overlay
    }

    private func removeDimOverlay() {
        dimView?.removeFromSuperview()
        dimView = nil
    }

    private func makeIconButton(symbol: String, fallback: String, label: String,
                                action: Selector, keyEquivalent: String = "") -> NSButton {
        let button: NSButton
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) {
            button = NSButton(image: image, target: self, action: action)
        } else {
            button = NSButton(title: fallback, target: self, action: action)
        }
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .regular
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.keyEquivalent = keyEquivalent
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    private func makeSpaceAccentDot(color: NSColor?) -> NSView {
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = (color ?? NSColor.controlAccentColor).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8)
        ])
        return dot
    }

    private func makeSurfaceView(isFloat: Bool) -> NSView {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let effect = NSVisualEffectView()
            effect.material = isFloat ? .headerView : .popover
            effect.blendingMode = .withinWindow
            effect.state = .followsWindowActiveState
            return effect
        }
        let solid = NSView()
        solid.wantsLayer = true
        solid.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        return solid
    }

    private func content(title: String, spaces: [(id: String, name: String)],
                         size: NSSize = NSSize(width: 780, height: 550), isFloat: Bool,
                         spaceColor: NSColor? = nil) -> NSViewController {
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        if !isFloat {
            view.layer?.cornerRadius = 12
            view.layer?.masksToBounds = true
        }

        let barSurface = makeSurfaceView(isFloat: isFloat)
        barSurface.translatesAutoresizingMaskIntoConstraints = false

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.alignment = .centerY
        bar.edgeInsets = isFloat
            ? NSEdgeInsets(top: 6, left: 78, bottom: 6, right: 10)
            : NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 10)
        bar.translatesAutoresizingMaskIntoConstraints = false

        if isFloat {
            bar.addArrangedSubview(makeSpaceAccentDot(color: spaceColor))

            let back = makeIconButton(symbol: "chevron.left", fallback: "◀", label: tr("Atrás"), action: #selector(goBack))
            back.isEnabled = web.canGoBack
            backButton = back
            bar.addArrangedSubview(back)

            let forward = makeIconButton(symbol: "chevron.right", fallback: "▶", label: tr("Adelante"), action: #selector(goForward))
            forward.isEnabled = web.canGoForward
            forwardButton = forward
            bar.addArrangedSubview(forward)

            let reload = makeIconButton(symbol: "arrow.clockwise", fallback: "↻", label: tr("Recargar"), action: #selector(reloadPage))
            reloadButton = reload
            bar.addArrangedSubview(reload)

            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 7
            pill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            pill.layer?.borderWidth = 0.5
            pill.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.setContentHuggingPriority(.defaultLow, for: .horizontal)
            pill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let field = NSTextField()
            field.isEditable = true
            field.isSelectable = true
            field.isBezeled = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            field.placeholderString = tr("Buscar o escribir una dirección")
            field.lineBreakMode = .byTruncatingTail
            field.target = self
            field.action = #selector(submitURL(_:))
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            let initialDisplay = (web.url ?? initialURL).absoluteString
            field.stringValue = initialDisplay == "about:blank" ? "" : initialDisplay
            urlField = field
            pill.addSubview(field)
            NSLayoutConstraint.activate([
                pill.heightAnchor.constraint(equalToConstant: 24),
                field.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
                field.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
                field.centerYAnchor.constraint(equalTo: pill.centerYAnchor)
            ])
            bar.addArrangedSubview(pill)
            installWebObservers()
        } else {
            bar.addArrangedSubview(makeSpaceAccentDot(color: spaceColor))

            let label = NSTextField(labelWithString: title)
            label.isEditable = false
            label.isSelectable = false
            label.isBezeled = false
            label.drawsBackground = false
            label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            label.textColor = NSColor.labelColor
            bar.addArrangedSubview(label)

            if let host = (web.url ?? initialURL).host, !host.isEmpty {
                let hostLabel = NSTextField(labelWithString: host)
                hostLabel.isEditable = false
                hostLabel.isSelectable = false
                hostLabel.isBezeled = false
                hostLabel.drawsBackground = false
                hostLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
                hostLabel.textColor = NSColor.secondaryLabelColor
                hostLabel.lineBreakMode = .byTruncatingMiddle
                bar.addArrangedSubview(hostLabel)
            }

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            bar.addArrangedSubview(spacer)

            if openInFloat != nil {
                let floatBtn = makeIconButton(symbol: "macwindow.on.rectangle", fallback: "❐",
                                              label: tr("Abrir en Float"), action: #selector(moveToFloat))
                openFloatButton = floatBtn
                bar.addArrangedSubview(floatBtn)
            }
        }

        if !spaces.isEmpty {
            let select = NSPopUpButton()
            select.bezelStyle = .accessoryBarAction
            select.controlSize = .small
            select.toolTip = tr("Mover a espacio")
            select.setAccessibilityLabel(tr("Mover a espacio"))
            select.addItem(withTitle: tr("Mover a espacio"))
            for space in spaces {
                select.addItem(withTitle: space.name)
                select.lastItem?.representedObject = space.id
            }
            select.target = self
            select.action = #selector(moveToSpace(_:))
            bar.addArrangedSubview(select)
        }

        let openBtn = makeIconButton(symbol: "arrow.up.left.and.arrow.down.right", fallback: "⤢",
                                     label: tr("Abrir como pestaña"), action: #selector(openTab), keyEquivalent: "\r")
        openTabButton = openBtn
        bar.addArrangedSubview(openBtn)

        if !isFloat {
            let closeBtn = makeIconButton(symbol: "xmark", fallback: "✕",
                                          label: tr("Cerrar"), action: #selector(close), keyEquivalent: "\u{1b}")
            closeButton = closeBtn
            bar.addArrangedSubview(closeBtn)
        }

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false

        barSurface.addSubview(bar)
        web.wantsLayer = true
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(barSurface)
        view.addSubview(separator)
        view.addSubview(web)

        let widthConstraint = view.widthAnchor.constraint(equalToConstant: size.width)
        widthConstraint.priority = .defaultHigh
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: size.height)
        heightConstraint.priority = .defaultHigh
        let barHeight: CGFloat = isFloat ? 40 : 38

        NSLayoutConstraint.activate([
            widthConstraint,
            heightConstraint,
            barSurface.heightAnchor.constraint(equalToConstant: barHeight),
            barSurface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barSurface.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barSurface.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: barSurface.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: barSurface.trailingAnchor),
            bar.topAnchor.constraint(equalTo: barSurface.topAnchor),
            bar.bottomAnchor.constraint(equalTo: barSurface.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.topAnchor.constraint(equalTo: barSurface.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.topAnchor.constraint(equalTo: separator.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let controller = NSViewController()
        controller.view = view
        controller.preferredContentSize = size
        return controller
    }

    private func installWebObservers() {
        observations.forEach { $0.invalidate() }
        observations = [
            web.observe(\.url, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.syncNavigationState() }
            },
            web.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.syncNavigationState() }
            },
            web.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.syncNavigationState() }
            }
        ]
    }

    func syncNavigationState() {
        backButton?.isEnabled = web.canGoBack
        forwardButton?.isEnabled = web.canGoForward
        if let field = urlField, field.currentEditor() == nil {
            let current = web.url?.absoluteString ?? ""
            if !current.isEmpty, current != "about:blank" {
                field.stringValue = current
            }
        }
    }

    @objc func goBack() {
        if web.canGoBack { web.goBack() }
    }

    @objc func goForward() {
        if web.canGoForward { web.goForward() }
    }

    @objc func reloadPage() {
        web.reload()
    }

    @objc func submitURL(_ sender: NSTextField) {
        let raw = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        window?.makeFirstResponder(web)
        onNavigateRaw?(raw)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)), let field = control as? NSTextField {
            submitURL(field)
            return true
        }
        return false
    }

    @objc private func moveToSpace(_ sender: NSPopUpButton) {
        guard let space = sender.selectedItem?.representedObject as? String else { return }
        transfer(to: space)
    }

    @objc func moveToFloat() {
        handingOffToFloat = true
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = true
        openInFloat?()
        close()
    }

    @objc func openTab() { transfer(to: nil) }

    func transfer(to space: String?) {
        promoting = true
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = true
        promote?(space)
        close()
    }

    private func notifyClosedOnce() {
        guard !didNotifyClosed else { return }
        didNotifyClosed = true
        let callback = closed
        closed = nil
        callback?()
    }

    @objc func close() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        removeDimOverlay()
        popover?.performClose(nil)
        window?.performClose(nil)
        popover = nil
        window = nil
        promote = nil
        openInFloat = nil
        onNavigateRaw = nil
        onPageInteraction = nil
        notifyClosedOnce()
    }

    func popoverDidClose(_ notification: Notification) {
        removeDimOverlay()
        notifyClosedOnce()
    }

    var shouldDiscard: Bool { !promoting && !handingOffToFloat }
}
