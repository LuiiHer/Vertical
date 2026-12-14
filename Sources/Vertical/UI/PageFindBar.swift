import AppKit
import WebKit

/// Uses WebKit's public macOS page search API. The AppKit text finder action
/// requires a text finder client, which WKWebView does not implement.
@MainActor
final class PageFindBar: NSVisualEffectView, NSSearchFieldDelegate {
    private let field = NSSearchField()
    private let feedback = NSTextField(labelWithString: "")
    var preferredSize: CGSize { CGSize(width: 370, height: 37) }
    private(set) weak var page: WKWebView?
    private var pendingSearch: DispatchWorkItem?
    private var request = UUID()
    private(set) var matchFound: Bool?
    var onClose: (() -> Void)?

    init(page: WKWebView) {
        self.page = page
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true

        field.placeholderString = tr("Buscar en la página…")
        field.setAccessibilityLabel(tr("Buscar en la página…"))
        field.delegate = self
        field.target = self
        field.action = #selector(submit)
        field.sendsSearchStringImmediately = false
        field.sendsWholeSearchString = true
        field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        feedback.textColor = .secondaryLabelColor
        feedback.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let buttons = [
            makeButton("chevron.up", label: tr("Coincidencia anterior"), action: #selector(previous)),
            makeButton("chevron.down", label: tr("Siguiente coincidencia"), action: #selector(next)),
            makeButton("xmark", label: tr("Cerrar búsqueda"), action: #selector(close))
        ]
        let stack = NSStackView(views: [field, feedback] + buttons)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func focusSearchField() {
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func invalidate() {
        pendingSearch?.cancel()
        pendingSearch = nil
        request = UUID()
        page = nil
    }

    func controlTextDidChange(_ notification: Notification) {
        pendingSearch?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.search(backwards: false) }
        pendingSearch = work
        request = UUID()
        matchFound = nil
        feedback.stringValue = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        return false
    }

    private func makeButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        return button
    }

    @objc private func submit() {
        search(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
    }

    @objc private func previous() { search(backwards: true) }
    @objc private func next() { search(backwards: false) }
    @objc private func close() { onClose?() }

    func search(backwards: Bool) {
        pendingSearch?.cancel()
        pendingSearch = nil
        request = UUID()
        let current = request
        let text = field.stringValue
        matchFound = nil
        feedback.stringValue = ""
        guard !text.isEmpty, let page else { return }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.wraps = true
        page.find(text, configuration: config) { [weak self] result in
            guard let self, self.request == current else { return }
            self.matchFound = result.matchFound
            self.feedback.stringValue = result.matchFound ? "" : tr("Sin coincidencias")
            if !result.matchFound {
                NSAccessibility.post(element: self.field, notification: .announcementRequested,
                    userInfo: [.announcement: self.feedback.stringValue])
            }
        }
    }
}
