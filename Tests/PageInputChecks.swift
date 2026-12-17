import AppKit
import Foundation
import WebKit

private final class MockPageInputHost: NSView, PageInputHost {
    var displayed: Set<ObjectIdentifier> = []

    func isDisplayingPage(_ view: NSView) -> Bool {
        displayed.contains(ObjectIdentifier(view))
    }
}

private final class TestDraggingInfo: NSObject, NSDraggingInfo {
    let pb: NSPasteboard
    let win: NSWindow
    let loc: NSPoint

    init(pasteboard: NSPasteboard, window: NSWindow, location: NSPoint) {
        self.pb = pasteboard
        self.win = window
        self.loc = location
    }

    var draggingDestinationWindow: NSWindow? { win }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { loc }
    var draggedImageLocation: NSPoint { loc }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pb }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation { get { .default } set {} }
    var animatesToDestination: Bool { get { false } set {} }
    var numberOfValidItemsForDrop: Int { get { 1 } set {} }
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@main
@MainActor
struct PageInputChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        window.contentView = root

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()

        let webA = VerticalWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 480), configuration: cfg)
        let webB = VerticalWebView(frame: NSRect(x: 320, y: 0, width: 320, height: 480), configuration: cfg)

        let pb = NSPasteboard.withUniqueName()
        pb.clearContents()
        pb.setString("vertical-drop-payload", forType: .string)
        let dragInA = TestDraggingInfo(pasteboard: pb, window: window, location: NSPoint(x: 100, y: 100))
        let dragInB = TestDraggingInfo(pasteboard: pb, window: window, location: NSPoint(x: 420, y: 100))

        func assertRejected(_ web: VerticalWebView, _ drag: NSDraggingInfo, _ label: String) {
            precondition(!web.acceptsPageInput, "\(label): acceptsPageInput must be false")
            precondition(web.hitTest(NSPoint(x: 10, y: 10)) == nil, "\(label): hitTest must return nil")
            precondition(web.draggingEntered(drag) == [], "\(label): draggingEntered must return []")
            precondition(web.draggingUpdated(drag) == [], "\(label): draggingUpdated must return []")
            precondition(!web.performDragOperation(drag), "\(label): performDragOperation must return false")
        }

        // 1. Unmounted (superview == nil, window == nil)
        assertRejected(webA, dragInA, "unmounted")

        // 2. Mounted in an off-window PageInputHost (window == nil)
        let pageHost = MockPageInputHost(frame: root.bounds)
        pageHost.addSubview(webA)
        pageHost.displayed = [ObjectIdentifier(webA)]
        assertRejected(webA, dragInA, "off-window PageInputHost")

        // 3. Mounted in windowed PageInputHost, but not in displayed set (inactive / warm pool / held)
        root.addSubview(pageHost)
        pageHost.displayed.remove(ObjectIdentifier(webA))
        assertRejected(webA, dragInA, "inactive in PageInputHost")

        // 4. Mounted and displayed in PageInputHost -> acceptsPageInput & hitTest pass
        pageHost.displayed.insert(ObjectIdentifier(webA))
        precondition(webA.acceptsPageInput, "active in PageInputHost must accept")
        precondition(webA.hitTest(NSPoint(x: 10, y: 10)) != nil, "active in PageInputHost hitTest must succeed")

        // 5. Hidden self and hidden ancestor must reject
        webA.isHidden = true
        assertRejected(webA, dragInA, "hidden self")
        webA.isHidden = false
        pageHost.isHidden = true
        assertRejected(webA, dragInA, "hidden ancestor")
        pageHost.isHidden = false

        // 6. Zero alpha self (held presentation) and zero alpha ancestor must reject
        webA.alphaValue = 0
        assertRejected(webA, dragInA, "alpha 0 self")
        webA.alphaValue = 1
        pageHost.alphaValue = 0
        assertRejected(webA, dragInA, "alpha 0 ancestor")
        pageHost.alphaValue = 1
        precondition(webA.acceptsPageInput, "restored active PageInputHost must accept")

        // 7. Split View: webA + webB both displayed, then webB removed/detached
        pageHost.addSubview(webB)
        pageHost.displayed = [ObjectIdentifier(webA), ObjectIdentifier(webB)]
        precondition(webA.acceptsPageInput && webB.acceptsPageInput, "split view both panes must accept")
        webB.removeFromSuperview()
        assertRejected(webB, dragInB, "detached from split view")
        precondition(webA.acceptsPageInput, "left split pane stays active after right detaches")

        // 8. Non-PageInputHost valid host (Glance/Float/BrowserPreview container)
        let previewContainer = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let previewWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        previewWindow.isReleasedWhenClosed = false
        previewWindow.contentView = previewContainer
        webB.frame = previewContainer.bounds
        previewContainer.addSubview(webB)
        precondition(webB.acceptsPageInput, "non-PageInputHost container with window must accept")
        precondition(webB.hitTest(NSPoint(x: 10, y: 10)) != nil, "non-PageInputHost hitTest must succeed")

        previewContainer.isHidden = true
        assertRejected(webB, dragInB, "hidden non-PageInputHost container")
        previewContainer.isHidden = false
        previewContainer.alphaValue = 0
        assertRejected(webB, dragInB, "alpha 0 non-PageInputHost container")
        previewContainer.alphaValue = 1

        // 9. Reparenting: Float/Glance -> detached -> back to PageInputHost
        webB.removeFromSuperview()
        assertRejected(webB, dragInB, "reparent mid-flight detached")
        webB.frame = NSRect(x: 320, y: 0, width: 320, height: 480)
        pageHost.displayed = [ObjectIdentifier(webA)]
        pageHost.addSubview(webB)
        assertRejected(webB, dragInB, "reparented to PageInputHost before displayed update")
        pageHost.displayed.insert(ObjectIdentifier(webB))
        precondition(webB.acceptsPageInput, "reparented to PageInputHost and displayed must accept")

        // 10. Legitimate drag onto active mounted VerticalWebView and non-PageInputHost preview delivers drop into DOM
        let html = """
        <!doctype html><html><body style="margin:0">
        <div id="dz" contenteditable="true" style="width:100vw;height:100vh">Drop</div>
        <script>
        window.__dropEvents = [];
        const dz = document.getElementById('dz');
        ['dragenter','dragover','drop'].forEach(ev => dz.addEventListener(ev, e => {
            e.preventDefault();
            window.__dropEvents.push(ev);
        }));
        </script></body></html>
        """

        func evalJS<T>(_ web: VerticalWebView, _ script: String) -> T? {
            var done = false
            var out: T?
            web.evaluateJavaScript(script) { val, _ in
                out = val as? T
                done = true
            }
            let waitJS = Date().addingTimeInterval(0.5)
            while !done && Date() < waitJS {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            return out
        }

        func loadDropzoneAndVerifyDOMDrop(_ web: VerticalWebView, _ drag: NSDraggingInfo, _ label: String) {
            web.loadHTMLString(html, baseURL: nil)
            let deadline = Date().addingTimeInterval(5.0)
            var ready = false
            while Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                if (evalJS(web, "document.readyState") as String?) == "complete" {
                    ready = true
                    break
                }
            }
            precondition(ready, "\(label): VerticalWebView finished loading dropzone HTML")
            let entered = web.draggingEntered(drag)
            var updated = web.draggingUpdated(drag)
            let dragReadyDeadline = Date().addingTimeInterval(1.0)
            while updated == [] && Date() < dragReadyDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                updated = web.draggingUpdated(drag)
            }
            precondition(entered != [] || updated != [], "\(label): accepts draggingEntered/draggingUpdated (entered=\(entered.rawValue) updated=\(updated.rawValue))")
            precondition(updated != [], "\(label): draggingUpdated settles to non-empty operation")
            precondition(web.performDragOperation(drag), "\(label): performDragOperation returns true")

            let dropDeadline = Date().addingTimeInterval(2.0)
            var events: [String] = []
            while Date() < dropDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                events = (evalJS(web, "window.__dropEvents") as [String]?) ?? []
                if events.contains("drop") { break }
            }
            precondition(events.contains("dragenter") && events.contains("drop"),
                         "\(label): delivers DOM drop events (got \(events))")
        }

        loadDropzoneAndVerifyDOMDrop(webA, dragInA, "active PageInputHost")

        // Detach webA after legitimate drop and confirm rejection resumes immediately
        webA.removeFromSuperview()
        assertRejected(webA, dragInA, "post-drop detach")

        // 11. Legitimate drag onto non-PageInputHost (Glance/Float) container delivers DOM events,
        //     and stops immediately if container hides or view detaches
        webB.removeFromSuperview()
        webB.frame = previewContainer.bounds
        previewContainer.addSubview(webB)
        let dragInPreview = TestDraggingInfo(pasteboard: pb, window: previewWindow, location: NSPoint(x: 100, y: 100))
        loadDropzoneAndVerifyDOMDrop(webB, dragInPreview, "non-PageInputHost preview")
        previewContainer.isHidden = true
        assertRejected(webB, dragInPreview, "hidden loaded non-PageInputHost")

        // 12. VerticalWebView never triggers AppKit window background dragging, and Float PreviewInteractionPanel
        //     disables isMovableByWindowBackground during page mouseDown and restores it on mouseUp.
        precondition(!webA.mouseDownCanMoveWindow && !webB.mouseDownCanMoveWindow,
                     "VerticalWebView.mouseDownCanMoveWindow must be false")
        let floatPanel = PreviewInteractionPanel(
            contentRect: NSRect(x: 40, y: 40, width: 520, height: 380),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        floatPanel.isReleasedWhenClosed = false
        floatPanel.isMovableByWindowBackground = true
        let floatRoot = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 380))
        let floatBar = NSView(frame: NSRect(x: 0, y: 340, width: 520, height: 40))
        webB.removeFromSuperview()
        webB.frame = NSRect(x: 0, y: 0, width: 520, height: 340)
        floatRoot.addSubview(floatBar)
        floatRoot.addSubview(webB)
        floatPanel.contentView = floatRoot
        floatPanel.pageWebView = webB
        if let downInPage = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 120, y: 120),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: floatPanel.windowNumber,
            context: nil,
            eventNumber: 101,
            clickCount: 1,
            pressure: 1.0
        ) {
            floatPanel.sendEvent(downInPage)
            precondition(!floatPanel.isMovableByWindowBackground,
                         "PreviewInteractionPanel must disable isMovableByWindowBackground on page leftMouseDown")
        }
        if let upInPage = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 120, y: 120),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: floatPanel.windowNumber,
            context: nil,
            eventNumber: 102,
            clickCount: 1,
            pressure: 0.0
        ) {
            floatPanel.sendEvent(upInPage)
            precondition(floatPanel.isMovableByWindowBackground,
                         "PreviewInteractionPanel must restore isMovableByWindowBackground on leftMouseUp")
        }
        if let downInBar = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 120, y: 360),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: floatPanel.windowNumber,
            context: nil,
            eventNumber: 103,
            clickCount: 1,
            pressure: 1.0
        ) {
            floatPanel.sendEvent(downInBar)
            precondition(floatPanel.isMovableByWindowBackground,
                         "PreviewInteractionPanel must preserve isMovableByWindowBackground on header bar leftMouseDown")
        }

        print("PASS page input: unmounted, off-window, inactive, hidden, zero-alpha, split, non-PageInputHost, reparent, Float drag guard, and legitimate drag")
    }
}
