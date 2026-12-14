import AppKit
import UniformTypeIdentifiers

/// Popover listing active, paused, completed, and interrupted downloads with
/// native icons, bounded adaptive progress/speed/ETA metrics, pause/resume/cancel/retry
/// controls, clipboard file-URL copy, and Finder-compatible file dragging.
@MainActor
final class DownloadsPopover: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    private var stackView: NSStackView?
    private final class DownloadStack: NSStackView {
        override var isFlipped: Bool { true }
    }

    private var scrollView: NSScrollView?
    private var emptyLabel: NSTextField?
    private var rowViews: [String: DownloadRowView] = [:]
    private var orderedIDs: [String] = []
    private var currentDownloads: [JSON] = []

    private var onOpenFile: ((String) -> Void)?
    private var onOpenFolder: ((String) -> Void)?
    private var onCancel: ((String) -> Void)?
    private var onRetry: ((String) -> Void)?
    private var onPause: ((String) -> Void)?
    private var onResume: ((String) -> Void)?
    private var onCopyFileURL: ((String) -> Void)?
    private var onDidClose: (() -> Void)?

    private static let popoverWidth: CGFloat = 380
    private static let maxPopoverHeight: CGFloat = 420
    private static let headerHeight: CGFloat = 38
    private static let emptyHeight: CGFloat = 88

    var isShown: Bool { popover?.isShown == true }

    #if VERTICAL_ISOLATED_BUILD
    func qaIsRowVisible(_ id: String) -> Bool {
        guard let row = rowViews[id], let scrollView, isShown else { return false }
        popover?.contentViewController?.view.layoutSubtreeIfNeeded()
        let rect = row.convert(row.bounds, to: scrollView.contentView)
        return row.window != nil && rect.width > 0 && rect.height >= 48 &&
            scrollView.contentView.bounds.intersects(rect)
    }

    func qaIsEmptyStateVisible() -> Bool {
        guard let label = emptyLabel, let root = popover?.contentViewController?.view, isShown else { return false }
        root.layoutSubtreeIfNeeded()
        return !label.isHidden && root.bounds.contains(label.convert(label.bounds, to: root))
    }

    func qaRowView(for id: String) -> DownloadRowView? {
        rowViews[id]
    }
    #endif

    func toggle(
        relativeTo rect: NSRect,
        of anchor: NSView,
        preferredEdge: NSRectEdge = .minY,
        downloads: [JSON],
        onOpenFile: @escaping (String) -> Void,
        onOpenFolder: @escaping (String) -> Void,
        onCancel: @escaping (String) -> Void,
        onRetry: @escaping (String) -> Void,
        onPause: ((String) -> Void)? = nil,
        onResume: ((String) -> Void)? = nil,
        onCopyFileURL: ((String) -> Void)? = nil,
        onDidClose: (() -> Void)? = nil
    ) {
        if isShown {
            close()
            return
        }
        self.onOpenFile = onOpenFile
        self.onOpenFolder = onOpenFolder
        self.onCancel = onCancel
        self.onRetry = onRetry
        self.onPause = onPause
        self.onResume = onResume
        self.onCopyFileURL = onCopyFileURL
        self.onDidClose = onDidClose
        self.currentDownloads = downloads
        show(relativeTo: rect, of: anchor, preferredEdge: preferredEdge)
    }

    func close() {
        stopAllIndeterminateAnimations()
        popover?.performClose(nil)
    }

    func update(downloads: [JSON]) {
        guard isShown else { return }
        currentDownloads = downloads
        rebuildOrUpdateRows()
    }

    private func show(relativeTo rect: NSRect, of anchor: NSView, preferredEdge: NSRectEdge) {
        let controller = NSViewController()
        let root = NSView()

        let header = NSTextField(labelWithString: tr("Descargas"))
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        let stack = DownloadStack()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.autoresizingMask = [.width]

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = stack
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let empty = NSTextField(labelWithString: tr("Sin descargas"))
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .tertiaryLabelColor
        empty.alignment = .center
        empty.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(header)
        root.addSubview(divider)
        root.addSubview(scroll)
        root.addSubview(empty)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            empty.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])

        self.stackView = stack
        self.scrollView = scroll
        self.emptyLabel = empty
        self.rowViews.removeAll()
        self.orderedIDs.removeAll()
        controller.view = root

        let pop = NSPopover()
        pop.contentViewController = controller
        pop.behavior = .transient
        pop.animates = true
        pop.appearance = NSAppearance(named: .darkAqua)
        pop.delegate = self
        self.popover = pop

        rebuildOrUpdateRows()
        pop.show(relativeTo: rect, of: anchor, preferredEdge: preferredEdge)
        rebuildOrUpdateRows()
    }

    private func rebuildOrUpdateRows() {
        guard let stackView, let scrollView, let emptyLabel else { return }

        let sorted = currentDownloads.sorted {
            ($0["startTime"] as? Double ?? 0) > ($1["startTime"] as? Double ?? 0)
        }
        let nextIDs = sorted.compactMap { $0["id"] as? String }
        let isEmpty = nextIDs.isEmpty
        emptyLabel.isHidden = !isEmpty
        scrollView.isHidden = isEmpty

        if nextIDs != orderedIDs {
            orderedIDs = nextIDs
            let previousRows = rowViews
            rowViews.removeAll(keepingCapacity: true)
            for existing in stackView.arrangedSubviews {
                stackView.removeArrangedSubview(existing)
                existing.removeFromSuperview()
            }
            for id in nextIDs {
                let row = previousRows[id] ?? makeRowView(id: id)
                rowViews[id] = row
                stackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -16).isActive = true
            }
            for (id, row) in previousRows where rowViews[id] == nil {
                row.stopIndeterminateAnimation()
            }
        }

        for item in sorted {
            guard let id = item["id"] as? String, let row = rowViews[id] else { continue }
            row.apply(record: item, allowIndeterminateAnimation: isShown)
        }

        // NSPopover sizes its controller view. The scroll document owns its
        // frame independently of the clip view so rows can extend below it.
        let contentHeight = stackView.fittingSize.height
        let height = isEmpty ? Self.emptyHeight : min(Self.maxPopoverHeight, Self.headerHeight + contentHeight)
        let size = NSSize(width: Self.popoverWidth, height: max(Self.emptyHeight, height))
        if let popover, popover.contentSize != size {
            popover.contentViewController?.preferredContentSize = size
            popover.contentSize = size
        }
        popover?.contentViewController?.view.layoutSubtreeIfNeeded()
        let width = scrollView.contentSize.width
        let documentSize = NSSize(width: width > 0 ? width : size.width, height: contentHeight)
        if stackView.frame.size != documentSize { stackView.setFrameSize(documentSize) }
    }

    private func makeRowView(id: String) -> DownloadRowView {
        let row = DownloadRowView(downloadID: id)
        row.onOpenFile = { [weak self] targetID in self?.onOpenFile?(targetID) }
        row.onOpenFolder = { [weak self] targetID in self?.onOpenFolder?(targetID) }
        row.onCancel = { [weak self] targetID in self?.onCancel?(targetID) }
        row.onRetry = { [weak self] targetID in self?.onRetry?(targetID) }
        row.onPause = { [weak self] targetID in self?.onPause?(targetID) }
        row.onResume = { [weak self] targetID in self?.onResume?(targetID) }
        row.onCopyFileURL = { [weak self] targetID in self?.onCopyFileURL?(targetID) }
        return row
    }

    private func stopAllIndeterminateAnimations() {
        for row in rowViews.values {
            row.stopIndeterminateAnimation()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        stopAllIndeterminateAnimations()
        rowViews.removeAll()
        orderedIDs.removeAll()
        currentDownloads.removeAll()
        popover = nil
        stackView = nil
        scrollView = nil
        emptyLabel = nil
        let didClose = onDidClose
        onOpenFile = nil
        onOpenFolder = nil
        onCancel = nil
        onRetry = nil
        onPause = nil
        onResume = nil
        onCopyFileURL = nil
        onDidClose = nil
        didClose?()
    }
}

@MainActor
final class DownloadRowView: NSView, NSDraggingSource {
    let downloadID: String

    var onOpenFile: ((String) -> Void)?
    var onOpenFolder: ((String) -> Void)?
    var onCancel: ((String) -> Void)?
    var onRetry: ((String) -> Void)?
    var onPause: ((String) -> Void)?
    var onResume: ((String) -> Void)?
    var onCopyFileURL: ((String) -> Void)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let actionsStack = NSStackView()

    private let pauseButton = NSButton()
    private let resumeButton = NSButton()
    private let retryButton = NSButton()
    private let cancelButton = NSButton()
    private let copyButton = NSButton()
    private let finderButton = NSButton()

    private var record: JSON = [:]
    private var currentState: String = ""
    private var currentSavePath: String = ""
    private var currentFileName: String = ""
    private var cachedIconKey: String = ""
    private var mouseDownPoint: NSPoint?
    private var didBeginDrag = false

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        f.isAdaptive = true
        return f
    }()

    private static let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute, .second]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        f.zeroFormattingBehavior = .dropAll
        return f
    }()

    init(downloadID: String) {
        self.downloadID = downloadID
        super.init(frame: .zero)
        setupViews()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopIndeterminateAnimation()
        }
    }

    func stopIndeterminateAnimation() {
        progressBar.stopAnimation(nil)
    }

    /// Returns a real local file URL only when the download finished and the file still exists on disk.
    func currentDraggableFileURL() -> URL? {
        guard currentState == "completed",
              !currentSavePath.isEmpty,
              FileManager.default.fileExists(atPath: currentSavePath) else {
            return nil
        }
        return URL(fileURLWithPath: currentSavePath)
    }

    func apply(record: JSON, allowIndeterminateAnimation: Bool) {
        self.record = record
        let fileName = (record["fileName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tr("Descarga")
        let savePath = record["savePath"] as? String ?? ""
        let state = record["state"] as? String ?? "completed"
        let received = max(Int64(0), record["receivedBytes"] as? Int64 ?? 0)
        let total = max(Int64(0), record["totalBytes"] as? Int64 ?? 0)
        let speed = record["speedBytesPerSec"] as? Double ?? 0
        let eta = record["etaSeconds"] as? Double ?? 0
        let canResume = record["canResume"] as? Bool ?? false
        let canRetry = record["canRetry"] as? Bool ?? false
        let acceptsRanges = record["acceptsRanges"] as? Bool
        let errorMessage = record["errorMessage"] as? String ?? ""

        self.currentState = state
        self.currentSavePath = savePath
        self.currentFileName = fileName

        nameLabel.stringValue = fileName
        updateNativeIconIfNeeded(fileName: fileName, savePath: savePath, state: state)

        let fileExists = state == "completed" && !savePath.isEmpty && FileManager.default.fileExists(atPath: savePath)

        switch state {
        case "progressing":
            alphaValue = 1.0
            progressBar.isHidden = false
            if total > 0 {
                progressBar.isIndeterminate = false
                progressBar.stopAnimation(nil)
                let fraction = min(1.0, max(0.0, Double(received) / Double(total)))
                let pct = Int((fraction * 100.0).rounded())
                progressBar.doubleValue = fraction
                var parts = [
                    "\(Self.byteFormatter.string(fromByteCount: received)) / \(Self.byteFormatter.string(fromByteCount: total))",
                    "\(pct)%"
                ]
                if speed >= 1 {
                    parts.append("\(Self.byteFormatter.string(fromByteCount: Int64(speed.rounded())))/s")
                }
                if eta >= 1 && speed >= 1 && received < total,
                   let duration = Self.durationFormatter.string(from: eta) {
                    parts.append(String(format: tr("%@ restante"), duration))
                }
                statusLabel.stringValue = parts.joined(separator: " · ")
            } else {
                progressBar.isIndeterminate = true
                if allowIndeterminateAnimation && window != nil {
                    progressBar.startAnimation(nil)
                } else {
                    progressBar.stopAnimation(nil)
                }
                var parts = [
                    received > 0 ? Self.byteFormatter.string(fromByteCount: received) : tr("En progreso")
                ]
                if speed >= 1 {
                    parts.append("\(Self.byteFormatter.string(fromByteCount: Int64(speed.rounded())))/s")
                }
                statusLabel.stringValue = parts.joined(separator: " · ")
            }

            pauseButton.isHidden = false
            pauseButton.isEnabled = acceptsRanges != false
            pauseButton.toolTip = (acceptsRanges == false)
                ? tr("El servidor no permite pausar o reanudar esta descarga.")
                : tr("Pausar")
            resumeButton.isHidden = true
            retryButton.isHidden = true
            cancelButton.isHidden = false
            copyButton.isHidden = true
            finderButton.isHidden = true

        case "paused":
            alphaValue = 0.92
            progressBar.stopAnimation(nil)
            if total > 0 {
                progressBar.isHidden = false
                progressBar.isIndeterminate = false
                let fraction = min(1.0, max(0.0, Double(received) / Double(total)))
                let pct = Int((fraction * 100.0).rounded())
                progressBar.doubleValue = fraction
                statusLabel.stringValue = "\(tr("Pausada")) · \(Self.byteFormatter.string(fromByteCount: received)) / \(Self.byteFormatter.string(fromByteCount: total)) · \(pct)%"
            } else {
                progressBar.isHidden = true
                if received > 0 {
                    statusLabel.stringValue = "\(tr("Pausada")) · \(Self.byteFormatter.string(fromByteCount: received))"
                } else {
                    statusLabel.stringValue = tr("Pausada")
                }
            }

            pauseButton.isHidden = true
            resumeButton.isHidden = !canResume
            retryButton.isHidden = canResume || !canRetry
            cancelButton.isHidden = false
            copyButton.isHidden = true
            finderButton.isHidden = true

        case "completed":
            progressBar.stopAnimation(nil)
            progressBar.isHidden = true
            if fileExists {
                alphaValue = 1.0
                let effectiveTotal: Int64
                if total > 0 {
                    effectiveTotal = total
                } else if let attrs = try? FileManager.default.attributesOfItem(atPath: savePath),
                          let size = attrs[.size] as? NSNumber {
                    effectiveTotal = size.int64Value
                } else {
                    effectiveTotal = 0
                }
                if effectiveTotal > 0 {
                    statusLabel.stringValue = "\(Self.byteFormatter.string(fromByteCount: effectiveTotal)) · \(tr("Completada"))"
                } else {
                    statusLabel.stringValue = tr("Completada")
                }
            } else {
                alphaValue = 0.65
                statusLabel.stringValue = tr("Archivo movido o eliminado")
            }

            pauseButton.isHidden = true
            resumeButton.isHidden = true
            retryButton.isHidden = fileExists || !canRetry
            cancelButton.isHidden = true
            copyButton.isHidden = !fileExists
            finderButton.isHidden = !fileExists

        case "cancelled":
            alphaValue = 0.78
            progressBar.stopAnimation(nil)
            progressBar.isHidden = true
            if !errorMessage.isEmpty {
                statusLabel.stringValue = "\(tr("Cancelada")) · \(errorMessage)"
            } else {
                statusLabel.stringValue = tr("Cancelada")
            }

            pauseButton.isHidden = true
            resumeButton.isHidden = true
            retryButton.isHidden = !canRetry
            cancelButton.isHidden = true
            copyButton.isHidden = true
            finderButton.isHidden = true

        default: // interrupted or unknown
            alphaValue = 0.84
            progressBar.stopAnimation(nil)
            progressBar.isHidden = true
            if !errorMessage.isEmpty {
                statusLabel.stringValue = "\(tr("Interrumpida")) · \(errorMessage)"
            } else {
                statusLabel.stringValue = tr("Interrumpida")
            }

            pauseButton.isHidden = true
            resumeButton.isHidden = !canResume
            retryButton.isHidden = !canRetry
            cancelButton.isHidden = true
            copyButton.isHidden = true
            finderButton.isHidden = true
        }
    }

    private func updateNativeIconIfNeeded(fileName: String, savePath: String, state: String) {
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        let existsOnDisk = state == "completed" && !savePath.isEmpty && FileManager.default.fileExists(atPath: savePath)
        let key = existsOnDisk ? "file:\(savePath)" : "ext:\(ext)"
        guard key != cachedIconKey else { return }
        cachedIconKey = key

        let icon: NSImage
        if existsOnDisk {
            icon = NSWorkspace.shared.icon(forFile: savePath)
        } else if !ext.isEmpty, let ut = UTType(filenameExtension: ext) {
            icon = NSWorkspace.shared.icon(for: ut)
        } else {
            icon = NSWorkspace.shared.icon(for: .data)
        }
        icon.size = NSSize(width: 32, height: 32)
        iconView.image = icon
    }

    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.04).cgColor

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 1
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        progressBar.style = .bar
        progressBar.controlSize = .small
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.isDisplayedWhenStopped = true

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [nameLabel, progressBar, statusLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false

        configureActionButton(pauseButton, symbol: "pause.fill", toolTip: tr("Pausar"), action: #selector(pauseTapped))
        configureActionButton(resumeButton, symbol: "play.fill", toolTip: tr("Reanudar"), action: #selector(resumeTapped))
        configureActionButton(retryButton, symbol: "arrow.clockwise", toolTip: tr("Reintentar"), action: #selector(retryTapped))
        configureActionButton(cancelButton, symbol: "xmark", toolTip: tr("Cancelar"), action: #selector(cancelTapped))
        configureActionButton(copyButton, symbol: "link", toolTip: tr("Copiar enlace del archivo"), action: #selector(copyTapped))
        configureActionButton(finderButton, symbol: "folder", toolTip: tr("Mostrar en Finder"), action: #selector(finderTapped))

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 2
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        for btn in [pauseButton, resumeButton, retryButton, cancelButton, copyButton, finderButton] {
            actionsStack.addArrangedSubview(btn)
        }

        addSubview(iconView)
        addSubview(textStack)
        addSubview(actionsStack)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -8),

            progressBar.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 12),

            actionsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actionsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionsStack.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 8)
        ])
    }

    private func configureActionButton(_ button: NSButton, symbol: String, toolTip: String, action: Selector) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.title = ""
        button.toolTip = toolTip
        button.target = self
        button.action = action
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?.withSymbolConfiguration(config)
        button.contentTintColor = .secondaryLabelColor
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    @objc private func pauseTapped() { onPause?(downloadID) }
    @objc private func resumeTapped() { onResume?(downloadID) }
    @objc private func retryTapped() { onRetry?(downloadID) }
    @objc private func cancelTapped() { onCancel?(downloadID) }
    @objc private func copyTapped() { onCopyFileURL?(downloadID) }
    @objc private func finderTapped() { onOpenFolder?(downloadID) }
    @objc private func openTapped() { onOpenFile?(downloadID) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let fileExists = currentDraggableFileURL() != nil
        if currentState == "completed" && fileExists {
            let openItem = NSMenuItem(title: tr("Abrir archivo"), action: #selector(openTapped), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)

            let revealItem = NSMenuItem(title: tr("Mostrar en Finder"), action: #selector(finderTapped), keyEquivalent: "")
            revealItem.target = self
            menu.addItem(revealItem)

            let copyItem = NSMenuItem(title: tr("Copiar enlace del archivo"), action: #selector(copyTapped), keyEquivalent: "")
            copyItem.target = self
            menu.addItem(copyItem)
        } else {
            let canResume = record["canResume"] as? Bool ?? false
            let canRetry = record["canRetry"] as? Bool ?? false
            let acceptsRanges = record["acceptsRanges"] as? Bool

            if currentState == "progressing" {
                let pauseItem = NSMenuItem(title: tr("Pausar"), action: #selector(pauseTapped), keyEquivalent: "")
                pauseItem.target = self
                pauseItem.isEnabled = (acceptsRanges != false)
                menu.addItem(pauseItem)

                let cancelItem = NSMenuItem(title: tr("Cancelar"), action: #selector(cancelTapped), keyEquivalent: "")
                cancelItem.target = self
                menu.addItem(cancelItem)
            } else {
                if canResume {
                    let resumeItem = NSMenuItem(title: tr("Reanudar"), action: #selector(resumeTapped), keyEquivalent: "")
                    resumeItem.target = self
                    menu.addItem(resumeItem)
                }
                if canRetry {
                    let retryItem = NSMenuItem(title: tr("Reintentar"), action: #selector(retryTapped), keyEquivalent: "")
                    retryItem.target = self
                    menu.addItem(retryItem)
                }
                if currentState == "paused" {
                    let cancelItem = NSMenuItem(title: tr("Cancelar"), action: #selector(cancelTapped), keyEquivalent: "")
                    cancelItem.target = self
                    menu.addItem(cancelItem)
                }
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !actionsStack.isHidden && actionsStack.frame.contains(pt) {
            mouseDownPoint = nil
            super.mouseDown(with: event)
            return
        }
        mouseDownPoint = pt
        didBeginDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !didBeginDrag else {
            super.mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        guard hypot(pt.x - start.x, pt.y - start.y) >= 4.0 else { return }

        guard let fileURL = currentDraggableFileURL() else {
            mouseDownPoint = nil
            if currentState == "completed" {
                apply(record: record, allowIndeterminateAnimation: false)
            }
            return
        }

        didBeginDrag = true
        mouseDownPoint = nil

        let draggingItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let dragImage = iconView.image ?? NSWorkspace.shared.icon(forFile: fileURL.path)
        draggingItem.setDraggingFrame(
            NSRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32),
            contents: dragImage
        )
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = mouseDownPoint else {
            super.mouseUp(with: event)
            return
        }
        mouseDownPoint = nil
        let pt = convert(event.locationInWindow, from: nil)
        guard !didBeginDrag,
              hypot(pt.x - start.x, pt.y - start.y) < 4.0,
              bounds.contains(pt),
              actionsStack.isHidden || !actionsStack.frame.contains(pt) else {
            return
        }
        if currentDraggableFileURL() != nil {
            onOpenFile?(downloadID)
        } else if currentState == "completed" {
            apply(record: record, allowIndeterminateAnimation: false)
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        preferredDragOperationMask
    }

    var preferredDragOperationMask: NSDragOperation { .copy }
}
