import AppKit
import QuartzCore

private let connectionMode = NSToolbarItem.Identifier("ConnectionMode")

final class ActivityIndicator: NSProgressIndicator {
    var running = false {
        didSet {
            guard running != oldValue else { return }
            if running { startAnimation(nil) } else { stopAnimation(nil) }
        }
    }
}

extension DisplayApp: NSToolbarDelegate, NSWindowDelegate {
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, connectionMode, .init("About")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, connectionMode, .flexibleSpace, .init("About")]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if identifier == .init("About") {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = String(localized: "关于 Eric Wi-Fi Display")
            item.toolTip = item.label
            item.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(showAbout)
            return item
        }
        guard identifier == connectionMode else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = String(localized: "无线显示")
        item.autovalidates = false
        item.view = mode
        return item
    }

    func configureWindow() {
        let toolbar = NSToolbar(identifier: "DisplayToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifier = connectionMode
        toolbar.showsBaselineSeparator = false
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        window.toolbar = toolbar
        window.delegate = self

        let root = WindowContent(frame: window.contentView!.bounds)
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .followsWindowActiveState
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = root
        window.initialFirstResponder = root
        let tint = WindowTint()
        preview.wantsLayer = true
        configureControls()
        let title = NSTextField(labelWithString: String(localized: "连接无线显示器"))
        title.font = .systemFont(ofSize: 23, weight: .bold)
        title.alignment = .center
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.font = .systemFont(ofSize: 13)
        let settings = receiverSettings()
        busy.style = .spinning
        busy.controlSize = .small
        busy.isDisplayedWhenStopped = false
        status.font = .systemFont(ofSize: 13)
        status.alignment = .center
        status.maximumNumberOfLines = 3
        let message = NSStackView(views: [busy, status])
        message.alignment = .centerY
        let bar = sharingBar()
        for view in [tint, preview, title, hint, settings, message, bar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        let safe = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor),
            tint.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            preview.topAnchor.constraint(equalTo: root.topAnchor),
            preview.bottomAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 102),
            preview.heightAnchor.constraint(equalToConstant: 196),
            title.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 4),
            title.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 7),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 68),
            hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -68),
            settings.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 18),
            settings.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            settings.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            message.topAnchor.constraint(equalTo: settings.bottomAnchor, constant: 20),
            message.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: settings.widthAnchor, constant: -16),
            bar.topAnchor.constraint(greaterThanOrEqualTo: message.bottomAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22)
        ])
        window.recalculateKeyViewLoop()
    }

    private func configureControls() {
        groups.controlSize = .large
        groups.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        refresh.controlSize = .large
        join.controlSize = .large
        join.setContentHuggingPriority(.required, for: .horizontal)
        target.configure(label: String(localized: "接收端 IPv4"))
        groups.setAccessibilityLabel(String(localized: "选择电视或投影仪"))
        for (index, symbol) in ["rectangle.on.rectangle", "rectangle.split.2x1"].enumerated() {
            output.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), forSegment: index)
        }
        refresh.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        refresh.imagePosition = .imageLeading
        refresh.imageHugsTitle = true
        if #available(macOS 26, *) {
            groups.borderShape = .capsule
            refresh.bezelStyle = .glass
            refresh.borderShape = .capsule
            join.borderShape = .capsule
        }
        let labels = [String(localized: "查找设备"), String(localized: "停止查找")]
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: refresh.font!]).width }.max()!
        refresh.widthAnchor.constraint(equalToConstant: ceil(widest) + 64).isActive = true
        searchProgress.style = .spinning
        searchProgress.controlSize = .small
        searchProgress.isDisplayedWhenStopped = false
        searchProgress.translatesAutoresizingMaskIntoConstraints = false
        refresh.addSubview(searchProgress)
        NSLayoutConstraint.activate([
            searchProgress.centerYAnchor.constraint(equalTo: refresh.centerYAnchor),
            searchProgress.leadingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: 12)
        ])
    }

    func updateProgress(searching: Bool, waiting: Bool) {
        if searching != searchProgress.running {
            refresh.title = searching ? String(localized: "停止查找") : String(localized: "查找设备")
            refresh.image = searching ? nil : NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
            searchProgress.running = searching
        }
        busy.running = waiting && !searching
    }

    private func receiverSettings() -> NSView {
        directRow.distribution = .fill
        let name = String(localized: "共享系统声音")
        let speaker = NSImageView(image: NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)!)
        speaker.contentTintColor = .secondaryLabelColor
        audio.setAccessibilityLabel(name)
        let sound = NSStackView(views: [speaker, NSTextField(labelWithString: name), NSView(), audio])
        let divider = NSBox()
        divider.boxType = .separator
        let stack = NSStackView(views: [directRow, form, divider, sound])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        for view in [directRow, form, divider, sound] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let group = ReceiverBox()
        group.boxType = .custom
        group.titlePosition = .noTitle
        group.contentViewMargins = .zero
        group.cornerRadius = 22
        group.borderWidth = 1
        let content = group.contentView!
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
        stack.setHuggingPriority(.required, for: .vertical)
        return group
    }

    func updateSharingButton(title: String, active: Bool, enabled: Bool) {
        guard start.title != title || start.isEnabled != enabled else { return }
        start.isEnabled = enabled
        start.title = title
        if #available(macOS 26, *) {
            start.tintProminence = active ? .none : .primary
            start.bezelColor = active ? nil : .controlAccentColor
            updateButtonText()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { updateButtonText() }
    func windowDidResignKey(_ notification: Notification) { updateButtonText() }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        target.editor(for: client)
    }

    private func updateButtonText() {
        guard #available(macOS 26, *) else { return }
        let prominent = window.isKeyWindow && start.isEnabled && start.tintProminence == .primary
        var attributes: [NSAttributedString.Key: Any] = [.font: start.font!]
        if prominent {
            // Resolve before drawing so glass vibrancy doesn't tint the label a second time.
            attributes[.foregroundColor] = NSColor.alternateSelectedControlTextColor.usingColorSpace(.sRGB)
        }
        start.attributedTitle = NSAttributedString(string: start.title, attributes: attributes)
    }

    private func sharingBar() -> NSView {
        output.controlSize = .large
        start.controlSize = .large
        start.keyEquivalent = "\r"
        if #available(macOS 26, *) {
            start.controlSize = .extraLarge
            start.bezelStyle = .glass
            start.borderShape = .capsule
            start.font = .systemFont(ofSize: NSFont.systemFontSize(for: .extraLarge), weight: .semibold)
            output.borderShape = .capsule
            output.segmentStyle = .texturedRounded
            let glass = NSGlassEffectView()
            glass.cornerRadius = 21
            let switches = NSStackView(views: [output])
            switches.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
            glass.contentView = switches
            let controls = NSStackView(views: [glass, NSView(), start])
            controls.alignment = .centerY
            controls.spacing = 6
            let container = NSGlassEffectContainerView()
            container.contentView = controls
            glass.widthAnchor.constraint(equalTo: output.widthAnchor, constant: 12).isActive = true
            glass.heightAnchor.constraint(equalTo: output.heightAnchor, constant: 12).isActive = true
            container.heightAnchor.constraint(equalTo: glass.heightAnchor).isActive = true
            return container
        }
        return NSStackView(views: [output, NSView(), start])
    }
}

private final class WindowContent: NSVisualEffectView {
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }
}

final class IPv4Field: NSControl, NSTextFieldDelegate {
    private var mouseMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        guard window != nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if self.focused && !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                window.makeFirstResponder(window.contentView)
            }
            return event
        }
    }

    private let recents = NSPopUpButton(frame: .zero, pullsDown: true)
    private var directHistory = false
    private var editingMode: Bool?
    private var drafts: [Bool: [String]] = [:]

    func switchMode(direct: Bool?, detectedAddress: String) {
        if let editingMode {
            let address = stringValue
            drafts[editingMode] = address.isEmpty || address == detectedAddress ? nil : parts.map(\.stringValue)
        }
        editingMode = direct
        index = 0
        guard let direct else {
            stringValue = ""
            return
        }
        loadHistory(direct: direct)
        displayParts(drafts[direct] ?? Array(repeating: "", count: 4))
    }

    private var historyKey: String { directHistory ? "RecentDirectReceivers" : "RecentLANReceivers" }

    func loadHistory(direct: Bool) {
        directHistory = direct
        let addresses = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
        recents.removeAllItems()
        recents.addItem(withTitle: "")
        recents.item(at: 0)?.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: recents.toolTip)
        for address in addresses.prefix(10) {
            let item = NSMenuItem(title: address, action: #selector(recall(_:)), keyEquivalent: "")
            item.target = self
            recents.menu?.addItem(item)
        }
        updateHistoryButton()
        if !addresses.isEmpty {
            recents.menu?.addItem(.separator())
            let clear = NSMenuItem(title: String(localized: "清除历史记录"), action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self
            recents.menu?.addItem(clear)
        }
    }

    func updateHistoryButton() {
        recents.isHidden = recents.numberOfItems <= 1
        recents.isEnabled = isEnabled
    }

    func remember(_ address: String) {
        let previous = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
        let addresses = [address] + previous.filter { $0 != address }.prefix(9)
        UserDefaults.standard.set(Array(addresses), forKey: historyKey)
        loadHistory(direct: directHistory)
    }

    @objc private func recall(_ sender: NSMenuItem) {
        guard isEnabled else { return }
        window?.makeFirstResponder(window?.contentView)
        stringValue = sender.title
    }

    @objc private func clearHistory() {
        UserDefaults.standard.removeObject(forKey: historyKey)
        loadHistory(direct: directHistory)
    }
    private let parts = (0..<4).map { _ in NSTextField() }
    // Keep one field editor and one native focus ring while changing octets.
    private let input = OctetInput()
    private var index = 0
    private let editor = AddressEditor()
    private var focused = false {
        didSet {
            parts[index].alphaValue = focused ? 0 : 1
            needsDisplay = true
        }
    }

    override var isEnabled: Bool {
        didSet {
            input.isEnabled = isEnabled
            parts.forEach { $0.isEnabled = isEnabled }
        }
    }

    override var stringValue: String {
        get {
            let values = parts.map { $0.stringValue }
            if values.allSatisfy(\.isEmpty) { return "" }
            return values.map { UInt8($0).map(String.init) ?? $0 }.joined(separator: ".")
        }
        set {
            displayParts(Self.parse(newValue) ?? Array(repeating: "", count: 4))
        }
    }

    private func displayParts(_ values: [String]) {
        for (field, value) in zip(parts, values) { field.stringValue = value }
        displayOctet(values[index])
    }

    var complete: Bool { Self.parse(stringValue) != nil }

    private static func octet(_ value: String) -> Bool {
        (1...3).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) } && UInt8(value) != nil
    }

    private static func parse(_ value: String) -> [String]? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let values: [String]
        if text.utf8.count == 12 && text.utf8.allSatisfy({ (48...57).contains($0) }) {
            values = stride(from: 0, to: 12, by: 3).map { String(text.dropFirst($0).prefix(3)) }
        } else {
            values = text.components(separatedBy: ".")
        }
        guard values.count == 4, values.allSatisfy(octet) else { return nil }
        return values.map { String(UInt8($0)!) }
    }

    func configure(label: String) {
        setAccessibilityElement(false)
        if #available(macOS 26, *) {
            wantsLayer = true
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.setContentHuggingPriority(.init(1), for: .horizontal)
            glass.cornerRadius = 18
            addSubview(glass, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
        editor.isFieldEditor = true
        editor.owner = self
        let row = NSStackView()
        row.alignment = .centerY
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        for (i, field) in (parts + [input]).enumerated() {
            if i > 0 && field !== input {
                let dot = NSTextField(labelWithString: ".")
                dot.font = .systemFont(ofSize: 19, weight: .semibold)
                dot.setAccessibilityElement(false)
                row.addArrangedSubview(dot)
            }
            let cell = OctetCell(textCell: "")
            cell.owner = self
            field.cell = cell
            field.isEditable = field === input
            field.isSelectable = field === input
            field.isBezeled = false
            field.drawsBackground = false
            if #available(macOS 26, *) { field.focusRingType = .exterior }
            else { field.focusRingType = .none }
            if #available(macOS 26, *) { field.controlSize = .extraLarge }
            else { field.controlSize = .large }
            field.font = .monospacedDigitSystemFont(ofSize: 17, weight: .medium)
            field.alignment = .center
            field.toolTip = toolTip
            if field === input { continue }
            field.setAccessibilityLabel("\(label) \(i+1) / 4")
            row.addArrangedSubview(field)
            if i > 0 { field.widthAnchor.constraint(equalTo: parts[0].widthAnchor).isActive = true }
        }
        input.delegate = self
        input.translatesAutoresizingMaskIntoConstraints = false
        addSubview(input)
        NSLayoutConstraint.activate([
            input.leadingAnchor.constraint(equalTo: parts[0].leadingAnchor),
            input.trailingAnchor.constraint(equalTo: parts[3].trailingAnchor),
            input.heightAnchor.constraint(equalTo: parts[0].heightAnchor),
            input.centerYAnchor.constraint(equalTo: parts[0].centerYAnchor)
        ])
        placeInput(at: 0)
        recents.isBordered = false
        recents.imagePosition = .imageOnly
        recents.toolTip = String(localized: "最近使用的接收端")
        recents.setAccessibilityLabel(recents.toolTip)
        let menuWidth = recents.widthAnchor.constraint(equalToConstant: 36)
        menuWidth.priority = .defaultHigh
        menuWidth.isActive = true
        row.addArrangedSubview(recents)
        row.distribution = .fill
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalTo: parts[0].heightAnchor, constant: 20)
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        if #available(macOS 26, *) { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 14, yRadius: 14)
        NSColor.textBackgroundColor.setFill()
        path.fill()
        (focused ? NSColor.keyboardFocusIndicatorColor : .separatorColor).setStroke()
        path.lineWidth = focused ? 3 : 1
        path.stroke()
    }

    func editor(for client: Any?) -> NSTextView? {
        guard client as? NSTextField === input else { return nil }
        return editor
    }

    private var editingRect: NSRect {
        input.convert(parts[index].bounds, from: parts[index])
    }

    private final class OctetInput: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let owner = superview as? IPv4Field,
                  owner.editingRect.contains(convert(point, from: owner)) else { return nil }
            return super.hitTest(point)
        }
    }

    private func placeInput(at next: Int) {
        parts[index].alphaValue = 1
        index = next
        let slot = parts[index]
        slot.alphaValue = focused ? 0 : 1
        input.setAccessibilityLabel(slot.accessibilityLabel())
        if let clip = editor.superview as? NSClipView, clip.superview === input {
            clip.frame = editingRect
        }
    }

    private func displayOctet(_ value: String) {
        if input.currentEditor() === editor {
            editor.string = value
        } else {
            input.stringValue = value
        }
    }

    private func select(_ next: Int, caret: Int? = nil) {
        if next != index {
            normalize()
            placeInput(at: next)
            displayOctet(parts[index].stringValue)
        }
        if input.currentEditor() == nil { input.selectText(nil) }
        guard input.currentEditor() === editor else { return }
        editor.setSelectedRange(NSRange(location: caret ?? 0, length: caret == nil ? editor.string.utf16.count : 0))
    }

    func focusMissingPart() {
        if let missing = parts.firstIndex(where: { $0.stringValue.isEmpty }) { select(missing) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let x = convert(event.locationInWindow, from: nil).x
        guard let part = parts.min(by: {
            abs($0.convert($0.bounds, to: self).midX - x) < abs($1.convert($1.bounds, to: self).midX - x)
        }), let next = parts.firstIndex(of: part) else { return }
        select(next)
    }

    func controlTextDidChange(_ obj: Notification) {
        parts[index].stringValue = input.stringValue
    }

    private func normalize() {
        let value = input.stringValue
        parts[index].stringValue = UInt8(value).map(String.init) ?? value
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        normalize()
        input.stringValue = parts[index].stringValue
    }

    private final class OctetCell: NSTextFieldCell {
        weak var owner: IPv4Field?
        override func edit(withFrame frame: NSRect, in view: NSView, editor: NSText,
                           delegate: Any?, event: NSEvent?) {
            super.edit(withFrame: owner?.editingRect ?? frame, in: view, editor: editor,
                       delegate: delegate, event: event)
        }

        override func select(withFrame frame: NSRect, in view: NSView, editor: NSText,
                             delegate: Any?, start: Int, length: Int) {
            super.select(withFrame: owner?.editingRect ?? frame, in: view, editor: editor,
                         delegate: delegate, start: start, length: length)
        }
        override func focusRingMaskBounds(forFrame frame: NSRect, in view: NSView) -> NSRect {
            guard let owner else { return frame }
            return view.convert(owner.bounds, from: owner)
        }

        override func drawFocusRingMask(withFrame frame: NSRect, in view: NSView) {
            let rect = focusRingMaskBounds(forFrame: frame, in: view)
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        }

        override func drawInterior(withFrame frame: NSRect, in view: NSView) {
            if view === owner?.input { return }
            super.drawInterior(withFrame: frame, in: view)
            guard stringValue.isEmpty, (view as? NSTextField)?.currentEditor() == nil else { return }
            let dash = NSAttributedString(string: "—", attributes: [
                .font: font!, .foregroundColor: NSColor.placeholderTextColor
            ])
            let size = dash.size()
            dash.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
    }

    private final class AddressEditor: NSTextView {
        weak var owner: IPv4Field?
        private var index: Int? { owner?.index }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            owner?.focused = true
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            owner?.focused = false
            return true
        }

        override func shouldChangeText(in range: NSRange, replacementString text: String?) -> Bool {
            if let text, !text.isEmpty {
                let next = (string as NSString).replacingCharacters(in: range, with: text)
                guard IPv4Field.octet(next) else { return false }
            }
            return super.shouldChangeText(in: range, replacementString: text)
        }

        override func insertText(_ object: Any, replacementRange: NSRange) {
            let input = (object as? NSAttributedString)?.string ?? (object as? String ?? "")
            guard let owner, let i = index else { return }
            if input == "." || input == "。" {
                if i < 3 && !string.isEmpty && selectedRange().length == 0 { owner.select(i + 1) }
                return
            }
            if input.contains(".") || input.utf8.count == 12 {
                guard IPv4Field.parse(input) != nil else { NSSound.beep(); return }
                owner.stringValue = input
                owner.select(3)
                return
            }
            super.insertText(object, replacementRange: replacementRange)
            if i < 3 && string.count == 3 && selectedRange().location == 3 { owner.select(i + 1) }
        }

        override func paste(_ sender: Any?) {
            guard let text = NSPasteboard.general.string(forType: .string) else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            insertText(value, replacementRange: selectedRange())
        }

        override func moveLeft(_ sender: Any?) {
            guard let owner, selectedRange() == NSRange(location: 0, length: 0) else {
                super.moveLeft(sender)
                return
            }
            guard owner.index > 0 else { return }
            let previous = owner.index - 1
            owner.select(previous, caret: owner.parts[previous].stringValue.utf16.count)
        }

        override func moveRight(_ sender: Any?) {
            guard let owner, selectedRange() == NSRange(location: string.utf16.count, length: 0) else {
                super.moveRight(sender)
                return
            }
            guard owner.index + 1 < owner.parts.count else { return }
            owner.select(owner.index + 1, caret: 0)
        }

        override func insertTab(_ sender: Any?) {
            if let owner, owner.index < 3 { owner.select(owner.index + 1) }
            else { super.insertTab(sender) }
        }

        override func insertBacktab(_ sender: Any?) {
            if let owner, owner.index > 0 { owner.select(owner.index - 1) }
            else { super.insertBacktab(sender) }
        }

        override func deleteBackward(_ sender: Any?) {
            if let i = index, i > 0, string.isEmpty {
                owner?.select(i - 1)
                return
            }
            super.deleteBackward(sender)
        }
    }
}

private final class ReceiverBox: NSBox {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fillColor = .controlBackgroundColor
            borderColor = .separatorColor
        }
    }
}

private final class WindowTint: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NSWorkspace.shared.notificationCenter
        center.removeObserver(self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        if window != nil {
            center.addObserver(self, selector: #selector(updateTint),
                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }
    }

    @objc private func updateTint() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        NSColor.windowBackgroundColor.withAlphaComponent(opaque ? 1 : 0.72).setFill()
        dirtyRect.fill()
    }
}

// A diagram of the selected layout. No screen content is captured for this preview.
final class DisplayPreview: NSView {
    var extended = false {
        didSet {
            guard extended != oldValue else { return }
            let destination: CGFloat = extended ? 1 : 0
            if window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                animator().expansion = destination
            } else {
                expansion = destination
            }
        }
    }

    @objc dynamic var expansion: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override class func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
        if key == #keyPath(expansion) { return CABasicAnimation() }
        return super.defaultAnimation(forKey: key)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let sky = dark ? NSColor(srgbRed: 0.09, green: 0.21, blue: 0.36, alpha: 1)
                       : NSColor(srgbRed: 0.65, green: 0.86, blue: 1, alpha: 1)
        let base = sky.withAlphaComponent(0)
        NSGradient(starting: sky, ending: base)?.draw(in: bounds, angle: -90)
        let mist = NSBezierPath()
        mist.move(to: .init(x: 0, y: 30))
        mist.curve(to: .init(x: bounds.width, y: bounds.height - 12),
                   controlPoint1: .init(x: bounds.width * 0.34, y: 210),
                   controlPoint2: .init(x: bounds.width * 0.57, y: 16))
        mist.line(to: .init(x: bounds.width, y: 0))
        mist.line(to: .zero)
        mist.close()
        NSGradient(starting: .systemIndigo.withAlphaComponent(0.24), ending: base)?.draw(in: mist, angle: -90)

        NSGraphicsContext.saveGraphicsState()
        let position = NSAffineTransform()
        position.translateX(by: bounds.midX, yBy: 10)
        position.scale(by: min(1, (bounds.height - 60) / 124))
        position.concat()
        let tv = NSRect(x: -28, y: 22, width: 168, height: 101)
        let laptop = NSRect(x: -138, y: 6, width: 134, height: 86)
        let metal = NSGradient(colors: [.lightGray, .white, .lightGray])!
        metal.draw(in: NSRect(x: tv.midX - 12, y: 9, width: 24, height: 16), angle: 90)
        metal.draw(in: NSBezierPath(roundedRect: NSRect(x: tv.midX - 30, y: 7, width: 60, height: 4),
                                    xRadius: 2, yRadius: 2), angle: -90)
        screen(tv, right: true)
        screen(laptop, right: false)
        metal.draw(in: NSBezierPath(roundedRect: NSRect(x: laptop.minX - 9, y: 1, width: laptop.width + 18, height: 7),
                                    xRadius: 4, yRadius: 4), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func screen(_ frame: NSRect, right: Bool) {
        let bezel = NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.24)
        shadow.shadowOffset = .init(width: 0, height: -4)
        shadow.shadowBlurRadius = 9
        shadow.set()
        NSColor(white: 0.11, alpha: 1).setFill()
        bezel.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 0.55, alpha: 1).setStroke()
        bezel.lineWidth = 0.8
        bezel.stroke()
        let inner = frame.insetBy(dx: 4, dy: 4)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: inner, xRadius: 4, yRadius: 4).addClip()
        let transform = NSAffineTransform()
        transform.translateX(by: inner.minX - (right ? inner.width * expansion : 0), yBy: inner.minY)
        transform.scaleX(by: inner.width * (1 + expansion) / 160, yBy: inner.height / 96)
        transform.concat()
        let sky = NSColor(srgbRed: 0.21, green: 0.69, blue: 1, alpha: 1)
        let dawn = NSColor(srgbRed: 1, green: 0.68, blue: 0.8, alpha: 1)
        let ink = NSColor(srgbRed: 0.09, green: 0.07, blue: 0.49, alpha: 1)
        NSGradient(colors: [sky, .cyan, dawn])!.draw(in: NSRect(x: 0, y: 0, width: 160, height: 96), angle: 22)
        let wave = NSBezierPath()
        wave.move(to: .zero)
        wave.line(to: .init(x: 0, y: 84))
        wave.curve(to: .init(x: 160, y: 66), controlPoint1: .init(x: 75, y: -26),
                   controlPoint2: .init(x: 80, y: 94))
        wave.line(to: .init(x: 160, y: 0))
        wave.close()
        NSGradient(colors: [ink, .systemBlue, .white])!.draw(in: wave, angle: 65)
        let ridge = NSBezierPath()
        ridge.move(to: .zero)
        ridge.line(to: .init(x: 0, y: 22))
        ridge.curve(to: .init(x: 160, y: 80), controlPoint1: .init(x: 50, y: 95),
                    controlPoint2: .init(x: 100, y: -22))
        ridge.line(to: .init(x: 160, y: 0))
        ridge.close()
        NSGradient(colors: [ink, .systemIndigo, dawn])!.draw(in: ridge, angle: 105)
        let reflection = NSBezierPath()
        reflection.move(to: NSPoint(x: 0, y: 96))
        reflection.line(to: NSPoint(x: 0, y: 16))
        reflection.curve(to: NSPoint(x: 136, y: 96), controlPoint1: NSPoint(x: 50, y: 19),
                         controlPoint2: NSPoint(x: 106, y: 58))
        reflection.close()
        NSGradient(starting: .white.withAlphaComponent(0.24), ending: .clear)?.draw(in: reflection, angle: 30)
        NSGraphicsContext.restoreGraphicsState()
    }
}
