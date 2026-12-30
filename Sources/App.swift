import AppKit
import CoreLocation
import ScreenCaptureKit
import Sparkle
import SwiftUI

private struct AboutIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingDriver = false
    @State private var wantsDriver = false
    @State private var shrinking = false
    private let app = NSApp.applicationIconImage!
    private let driver = NSImage(named: "AirportItlwm")

    private func toggleIcon() {
        wantsDriver.toggle()
        guard !shrinking else { return }
        if reduceMotion {
            showingDriver = wantsDriver
            return
        }
        withAnimation(.easeIn(duration: 0.14), completionCriteria: .removed) {
            shrinking = true
        } completion: {
            guard shrinking else { return }
            showingDriver = wantsDriver
            withAnimation(.bouncy(duration: 0.36)) { shrinking = false }
        }
    }

    var body: some View {
        Button(action: toggleIcon) {
            Image(nsImage: showingDriver ? (driver ?? app) : app)
                .resizable().scaledToFit()
                .padding(showingDriver ? 6 : 0)
                .animation(nil, value: showingDriver)
                .scaleEffect(shrinking ? 0.08 : 1)
            .frame(width: 80, height: 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: showingDriver ? "Eric-AirportItlwm" : "Eric Wi-Fi Display"))
        .task(id: wantsDriver) {
            guard wantsDriver else { return }
            do { try await Task.sleep(for: .milliseconds(1700)) }
            catch { return }
            toggleIcon()
        }
        .onDisappear {
            shrinking = false
            wantsDriver = false
            showingDriver = false
        }
    }
}

private final class AboutLink: NSButton {
    private var hover: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hover = area
        if let window {
            updateColor(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }
    }

    private func updateColor(_ inside: Bool) {
        contentTintColor = inside ? .labelColor : .secondaryLabelColor
    }

    override func mouseEntered(with event: NSEvent) { updateColor(true) }
    override func mouseExited(with event: NSEvent) { updateColor(false) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

@MainActor
private final class UpdateDialog: SPUStandardUserDriver {
    var canRelaunch: () -> Bool = { false }
    override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        dismissUpdateInstallation()
        let alert = NSAlert()
        alert.messageText = "Eric Wi-Fi Display \(item.displayVersionString) (\(item.versionString))"
        alert.informativeText = String(localized: "有新版本可用。更新后，应用会自动重新打开。")
        alert.addButton(withTitle: String(localized: "更新"))
        alert.addButton(withTitle: String(localized: "取消")).keyEquivalent = "\u{1b}"
        reply(alert.runModal() == .alertFirstButtonReturn ? .install : .dismiss)
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if canRelaunch() { reply(.install) }
        else { super.showReady(toInstallAndRelaunch: reply) }
    }
}

@main
final class DisplayApp: NSObject, NSApplicationDelegate, SCContentSharingPickerObserver, CLLocationManagerDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 604),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    let preview = DisplayPreview()
    private let modeKeys = ["pushButton", "existingGroup", "infrastructure"]
    private let lastModeKey = "LastConnectionMode"
    let mode = NSSegmentedControl(labels: [String(localized: "按键配对"), String(localized: "已有直连组"), String(localized: "同一局域网")], trackingMode: .selectOne, target: nil, action: nil)
    let groups = NSPopUpButton()
    let refresh = NSButton(title: String(localized: "查找设备"), target: nil, action: nil)
    let join = NSButton(title: String(localized: "加入直连组"), target: nil, action: nil)
    let target = IPv4Field()
    let output = NSSegmentedControl(labels: [String(localized: "镜像窗口或屏幕"), String(localized: "扩展桌面")], trackingMode: .selectOne, target: nil, action: nil)
    var panel: WFDVirtualDisplay?
    var extended: Bool { output.selectedSegment == 1 }
    let audio = NSSwitch()
    let start = NSButton(title: "", target: nil, action: nil)
    let status = NSTextField(wrappingLabelWithString: "")
    let busy = ActivityIndicator()
    let searchProgress = ActivityIndicator()
    private let wirelessQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var wirelessOperation: BlockOperation?
    private var detectedAddress = ""
    let form = NSStackView()
    var pairing: Pairing?
    var pairedLocal: String?
    var automatic: Bool { mode.selectedSegment == 0 }
    let directRow = NSStackView()
    let hint = NSTextField(wrappingLabelWithString: "")
    let location = CLLocationManager()
    let picker = SCContentSharingPicker.shared
    var displays = [DirectGroup]()
    var link: DisplayLink?
    var source: Capture?
    var selection: SCContentFilter?
    var startTask: Task<Void, Never>?
    var starting = false
    var scanning = false
    var requestingPermission = false
    var joining = false
    var monitor: Timer?

    static func main() {
        let app = NSApplication.shared
        let delegate = DisplayApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "关于 Eric Wi-Fi Display"), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: String(localized: "检查更新…"), action: #selector(checkUpdates), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "退出 Wi-Fi Display"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu
        let edit = menu.addItem(withTitle: String(localized: "编辑"), action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: String(localized: "编辑"))
        for (name, key, action) in [(String(localized: "剪切"),"x",#selector(NSText.cut(_:))), (String(localized: "拷贝"),"c",#selector(NSText.copy(_:))),
                                    (String(localized: "粘贴"),"v",#selector(NSText.paste(_:))), (String(localized: "全选"),"a",#selector(NSText.selectAll(_:)))] {
            edit.submenu?.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        NSApp.mainMenu = menu
        window.title = "Eric Wi-Fi Display"
        window.titlebarAppearsTransparent = true
        let savedMode = UserDefaults.standard.string(forKey: lastModeKey)
        mode.selectedSegment = savedMode.flatMap { modeKeys.firstIndex(of: $0) } ?? (Pairing.available ? 0 : 1)
        mode.segmentDistribution = .fillEqually
        mode.controlSize = .large
        mode.target = self
        mode.action = #selector(changeMode)
        groups.addItem(withTitle: String(localized: "选择电视或投影仪"))
        groups.target = self
        groups.action = #selector(selectionChanged)
        groups.setContentHuggingPriority(.defaultLow, for: .horizontal)
        groups.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for (button, action) in [(refresh,#selector(find)), (join,#selector(associate)), (start,#selector(choose))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
        }
        [groups, refresh, join].forEach { directRow.addArrangedSubview($0) }
        let address = NSTextField(labelWithString: String(localized: "接收端 IPv4"))
        address.font = .systemFont(ofSize: 13, weight: .medium)
        target.toolTip = String(localized: "电视显示的局域网或直连地址")
        [address, target].forEach { form.addArrangedSubview($0) }
        form.spacing = 14
        target.trailingAnchor.constraint(equalTo: form.trailingAnchor).isActive = true
        target.leadingAnchor.constraint(equalTo: address.trailingAnchor, constant: form.spacing).isActive = true
        address.leadingAnchor.constraint(equalTo: form.leadingAnchor).isActive = true
        address.setContentHuggingPriority(.required, for: .horizontal)
        target.setContentHuggingPriority(.defaultLow, for: .horizontal)
        output.selectedSegment = 0
        output.target = self
        output.action = #selector(changeOutput)
        output.segmentDistribution = .fillEqually
        output.setEnabled(WFDVirtualDisplay.available(), forSegment: 1)
        audio.state = .on
        configureWindow()
        picker.add(self)
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay, .singleWindow]
        config.allowsChangingSelectedContent = true
        picker.defaultConfiguration = config
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        location.delegate = self
        changeMode()
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        NSApp.activate(ignoringOtherApps: true)
    }

    var direct: Bool { mode.selectedSegment != 2 }
    var current: DirectGroup? {
        let index = groups.indexOfSelectedItem - 1
        return !automatic && direct && displays.indices.contains(index) ? displays[index] : nil
    }

    func show(_ message: String, waiting: Bool = false) {
        if status.stringValue != message {
            status.stringValue = message
            status.toolTip = message
        }
        let active = link != nil || starting
        let idle = !active && !joining
        defer { target.updateHistoryButton() }
        let searching = scanning || (automatic && pairing != nil && !active)
        updateProgress(searching: searching, waiting: waiting)
        for control: NSControl in [mode, groups, target, audio, output] where control.isEnabled != idle {
            control.isEnabled = idle
        }
        let canFind = idle && (searching || !automatic || Pairing.available)
        if refresh.isEnabled != canFind { refresh.isEnabled = canFind }
        let canJoin = idle && !scanning && current?.canJoin == true && current?.joined == false
        if join.isEnabled != canJoin { join.isEnabled = canJoin }
        let canStart = !joining && (!automatic || active || groups.indexOfSelectedItem > 0)
        let title = active ? String(localized: "停止共享") : (extended ? String(localized: "连接扩展屏") : String(localized: "选择共享内容…"))
        updateSharingButton(title: title, active: active, enabled: canStart)
    }

    @objc func changeOutput() {
        preview.extended = extended
        show(extended ? String(localized: "连接成功后新建独立桌面。仅共享新显示器，停止时移除。") : String(localized: "在系统选择器中选择要共享的窗口或屏幕。"))
    }

    @objc func sleeping() { finish(String(localized: "电脑即将睡眠，共享已停止。")) }

    private var about: NSWindow?
    private var updater: SPUUpdater?

    @objc func showAbout() {
        if let about { about.makeKeyAndOrderFront(nil); return }
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 294),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = String(localized: "关于 Eric Wi-Fi Display")
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = panel.contentView!
        content.addSubview(stack)
        let icon = NSHostingView(rootView: AboutIcon())
        stack.addArrangedSubview(icon)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: 6),
            icon.widthAnchor.constraint(equalToConstant: 80), icon.heightAnchor.constraint(equalTo: icon.widthAnchor)
        ])
        let title = NSTextField(labelWithString: "Eric Wi-Fi Display")
        title.font = .boldSystemFont(ofSize: 18)
        stack.addArrangedSubview(title)
        let info = Bundle.main.infoDictionary!
        let version = info["CFBundleShortVersionString"] as! String
        let build = info["CFBundleVersion"] as! String
        let detail = NSTextField(labelWithString: "\(version) (\(build))")
        detail.textColor = .secondaryLabelColor
        stack.addArrangedSubview(detail)
        let links = NSStackView()
        links.spacing = 16
        if let symbol = NSImage(named: "AirportItlwm")?.copy() as? NSImage {
            symbol.isTemplate = true
            symbol.size = NSSize(width: 24, height: 24)
            let site = AboutLink(image: symbol, target: self, action: #selector(openWebsite))
            site.isBordered = false
            site.toolTip = String(localized: "Eric-AirportItlwm 官网")
            site.setAccessibilityLabel(site.toolTip)
            links.addArrangedSubview(site)
        }
        if let url = Bundle.main.url(forResource: "GitHub", withExtension: "svg"), let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            let link = AboutLink(image: image, target: self, action: #selector(openRepository))
            link.isBordered = false
            link.toolTip = "Ersiter/Eric-WiFiDisplay · GitHub"
            link.setAccessibilityLabel("GitHub")
            links.addArrangedSubview(link)
        }
        stack.addArrangedSubview(links)
        let check = NSButton(title: String(localized: "检查更新…"), target: self, action: #selector(checkUpdates))
        if #available(macOS 26, *) { check.bezelStyle = .glass }
        check.controlSize = .large
        stack.setCustomSpacing(16, after: links)
        stack.addArrangedSubview(check)
        about = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func openWebsite() {
        NSWorkspace.shared.open(URL(string: "https://ersiter.github.io/Eric-AirportItlwm/")!)
    }

    @objc private func openRepository() {
        NSWorkspace.shared.open(URL(string: "https://github.com/Ersiter/Eric-WiFiDisplay")!)
    }

    private var canUpdate: Bool {
        link == nil && !starting && !joining && pairing == nil && !scanning && !requestingPermission
    }

    @MainActor @objc private func checkUpdates() {
        guard canUpdate else {
            let alert = NSAlert()
            alert.messageText = String(localized: "请先停止查找、配对或共享，再检查更新。")
            alert.runModal()
            return
        }
        if updater == nil {
            let driver = UpdateDialog(hostBundle: .main, delegate: nil)
            driver.canRelaunch = { [weak self] in self?.canUpdate == true }
            let controller = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
            do { try controller.start() }
            catch { NSAlert(error: error).runModal(); return }
            updater = controller
        }
        about?.close()
        updater?.checkForUpdates()
    }

    @objc func changeMode(_ sender: NSSegmentedControl? = nil) {
        if let sender, modeKeys.indices.contains(sender.selectedSegment) {
            UserDefaults.standard.set(modeKeys[sender.selectedSegment], forKey: lastModeKey)
        }
        window.makeFirstResponder(window.contentView)
        cancelWirelessOperation()
        stopPairing()
        groups.removeAllItems()
        groups.addItem(withTitle: String(localized: "选择电视或投影仪"))
        displays = []
        form.isHidden = automatic
        target.switchMode(direct: automatic ? nil : direct, detectedAddress: detectedAddress)
        detectedAddress = ""
        join.isHidden = automatic
        directRow.isHidden = !direct
        groups.selectItem(at: 0)
        if automatic {
            hint.stringValue = String(localized: "在电视上打开无线显示。查找设备时需要管理员授权，选择共享内容后在电视上确认配对。仅向可信设备共享。")
            show(Pairing.available ? String(localized: "点“查找设备”开始。不会自动断开当前 Wi-Fi。") :
                 String(localized: "未检测到按键配对接口。请检查网卡是否支持配对、是否使用匹配的无线显示驱动，以及是否设置了 -noitlwfd。也可选择已有直连组。"))
            return
        }
        hint.stringValue = direct ?
            String(localized: "在电视上打开无线显示。选择已有 Wi-Fi Direct 组。等待建组的电视可尝试按键配对。仅向可信设备共享。") :
            String(localized: "适用于支持 Miracast over Infrastructure 的接收端。仅在可信局域网使用，音视频传输未加密，不支持需要 PIN 或 DTLS 的设备。")
        if direct {
            show(DirectGroup.driverEnabled ? String(localized: "定向发现已开启。请查找设备或输入直连地址。") :
                String(localized: "定向发现未开启。可用系统扫描缓存或填写已连接设备的地址。"))
        } else {
            show(String(localized: "请输入接收端地址，确认双方已在同一网络。"))
        }
    }

    @objc func selectionChanged() {
        if scanning { cancelWirelessOperation() }
        defer { detectedAddress = target.stringValue }
        target.stringValue = ""
        if automatic {
            show(groups.indexOfSelectedItem > 0 ? String(localized: "已选择接收端。开始共享时将请求配对。") : String(localized: "请选择接收端。"))
            return
        }
        guard let group = current else { show(String(localized: "请选择接收端。")); return }
        if group.joined {
            target.stringValue = group.activeRoute?.peer ?? ""
            show(target.stringValue.isEmpty ? String(localized: "已在直连组内。请填写电视显示的 IP 地址。") : String(localized: "已在直连组内。请核对接收端地址。"))
        } else if group.canJoin {
            show(String(localized: "仅可用空闲网卡加入。不会断开现有 Wi-Fi。"))
        } else {
            show(group.advertisement.available ? String(localized: "该设备尚未建组或不提供 WPA2 密码加入。") : String(localized: "接收端正在使用中。"))
        }
    }

    func stopPairing() {
        guard pairing != nil else { return }
        pairing?.stop()
        pairing = nil
        pairedLocal = nil
        if automatic {
            groups.removeAllItems()
            groups.addItem(withTitle: String(localized: "选择电视或投影仪"))
            target.stringValue = ""
        }
    }

    func radioEvent(_ line: String) {
        let fields = line.split(separator: " ", maxSplits: 3).map(String.init)
        switch fields.first {
        case "FIND": show(String(localized: "正在查找附近的无线显示器…"), waiting: true)
        case "PEER":
            guard !starting, link == nil else { return }
            guard fields.count >= 3, let i = Int(fields[1]), i == groups.numberOfItems-1 else { return }
            let name = fields.count == 4 ? fields[3] : String(localized: "无线显示器")
            groups.addItem(withTitle: "\(i+1) · \(name) · \(fields[2].suffix(5))")
            show(String(localized: "请选择要连接的电视或投影仪。"))
        case "PAIRING": show(String(localized: "请在电视上确认连接，等待按键配对…"), waiting: true)
        case "DHCP": show(String(localized: "已通过 WPA2 认证，正在获取直连地址…"), waiting: true)
        case "READY":
            guard fields.count == 3, starting, link == nil else { finish(String(localized: "直连会话已失效。")); return }
            pairedLocal = fields[1]
            target.stringValue = fields[2]
            connect(selection)
        case "ERROR":
            let reasons = ["INIT":String(localized: "当前没有可用的直连资源。老款 IWN 需已连接信道 1、6 或 11。"),
                           "AUTH":String(localized: "直连助手未获授权或未能启动。"), "FIND":String(localized: "无法开始发现。"),
                           "PBC":String(localized: "配对未完成。请检查电视是否允许按键配对并担任组主。"),
                           "DHCP":String(localized: "未取得有效的直连租约或租约已到期。"),
                           "ROUTE":String(localized: "直连地址冲突或无法创建独立网络接口。"),
                           "EXPIRED":String(localized: "查找已结束。"), "RADIO":String(localized: "直连已断开或无线资源已让给其他业务。")]
            finish(reasons[fields.last ?? ""] ?? String(localized: "直连失败。"))
        default: finish(String(localized: "无法识别直连助手。"))
        }
    }

    @objc func find() {
        guard direct, !starting, link == nil, !joining else { return }
        if scanning {
            cancelWirelessOperation()
            show(String(localized: "已停止查找。"))
            return
        }
        if automatic {
            if pairing != nil { finish(String(localized: "已停止查找。")); return }
            let p = Pairing()
            pairing = p
            p.onEvent = { [weak self] in self?.radioEvent($0) }
            do {
                try p.begin()
                show(String(localized: "等待管理员授权…"), waiting: true)
            } catch { finish(error.localizedDescription) }
            return
        }
        if location.authorizationStatus == .notDetermined {
            scanning = true
            requestingPermission = true
            show(String(localized: "允许定位后，macOS 才能提供附近设备的 Wi-Fi 信息。"), waiting: true)
            location.requestWhenInUseAuthorization()
            return
        }
        guard location.authorizationStatus == .authorizedAlways else {
            show(String(localized: "定位未授权。可以在已连接的直连组内手动填写接收端地址。"))
            return
        }
        scanGroups(using: DirectGroup.discover)
    }

    func scanGroups(using discover: @escaping () throws -> [DirectGroup]) {
        scanning = true
        show(String(localized: "查找无线显示器…"), waiting: true)
        runWirelessOperation({ _ in try discover() }) { app, result in
            app.scanning = false
            switch result {
            case .success(let devices): app.updateDevices(devices)
            case .failure(let error): app.show(error.localizedDescription)
            }
        }
    }

    private func cancelWirelessOperation() {
        wirelessOperation?.cancel()
        wirelessOperation = nil
        requestingPermission = false
        scanning = false
        joining = false
    }

    // CoreWLAN calls are synchronous. Discard their replies when the user has moved on.
    private func runWirelessOperation<T>(_ operation: @escaping (Operation) throws -> T,
                                         completion: @escaping (DisplayApp, Result<T, Error>) -> Void) {
        let item = BlockOperation()
        item.addExecutionBlock { [weak self, weak item] in
            guard let item, !item.isCancelled else { return }
            let result = Result { try operation(item) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wirelessOperation === item else { return }
                self.wirelessOperation = nil
                completion(self, result)
            }
        }
        wirelessOperation = item
        wirelessQueue.addOperation(item)
    }

    private func updateDevices(_ devices: [DirectGroup]) {
        let selected = current
        displays = devices
        for (index, device) in devices.enumerated() {
            let title = "\(index + 1) · \(device.title)"
            if index + 1 < groups.numberOfItems, let item = groups.item(at: index + 1) {
                if item.title != title { item.title = title }
            } else {
                groups.addItem(withTitle: title)
            }
        }
        while groups.numberOfItems > devices.count + 1 { groups.removeItem(at: groups.numberOfItems - 1) }
        if let selected {
            if let i = devices.firstIndex(where: { $0.bssid.lowercased() == selected.bssid.lowercased() && $0.ssid == selected.ssid }) {
                if groups.indexOfSelectedItem != i + 1 { groups.selectItem(at: i + 1) }
            } else {
                groups.selectItem(at: 0)
                if target.stringValue == detectedAddress { target.stringValue = "" }
            }
        }
        show(devices.isEmpty ? String(localized: "未发现可用的无线显示广播。请检查直连组和接收端模式。") : String(localized: "发现 \(devices.count) 台设备。请从列表选择。"))
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if requestingPermission && manager.authorizationStatus != .notDetermined {
            requestingPermission = false
            scanning = false
            find()
        }
    }

    @objc func associate() {
        guard let group = current, group.canJoin else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "加入 \(group.ssid)？")
        alert.informativeText = String(localized: "请输入电视提供的直连组密码。应用不会存储密码。")
        let field = NSSecureTextField(frame: NSRect(x: 0,y: 0,width: 286,height: 25))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "加入"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let pass = field.stringValue
        field.stringValue = ""
        joining = true
        show(String(localized: "等待系统加入直连组…"), waiting: true)
        runWirelessOperation({ operation in
            try group.join(password: pass)
            for _ in 0..<40 {
                if operation.isCancelled || (group.joined && group.activeRoute?.peer != nil) { return }
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard group.joined else { throw DisplayError(String(localized: "尚未确认直连组，请检查电视和 Wi-Fi 状态。")) }
        }) { app, result in
            app.joining = false
            switch result {
            case .success: app.selectionChanged()
            case .failure(let error): app.show(error.localizedDescription)
            }
        }
    }

    @objc func choose() {
        if scanning { cancelWirelessOperation() }
        if starting || link != nil { finish(String(localized: "已停止共享。")); return }
        let ip = target.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !automatic {
            guard target.complete else {
                target.focusMissingPart()
                show(String(localized: "请输入接收端的 IPv4 地址。"))
                return
            }
            do {
                let route = try RTPOutput(target: ip)
                if let group = current, !group.joined || group.activeRoute?.local != route.localIP {
                    throw DisplayError(String(localized: "当前网络与选择的直连组不一致。请先加入该组。"))
                }
            } catch { show(error.localizedDescription); return }
        }
        if extended {
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                show(String(localized: "请在系统设置的屏幕录制权限中允许此应用，再重新打开。"))
                return
            }
            connect(nil)
            return
        }
        starting = true
        show(String(localized: "在系统选择器中选择窗口或显示器。"), waiting: true)
        picker.isActive = true
        picker.present()
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        DispatchQueue.main.async {
            if let source = self.source, stream != nil, !self.extended {
                Task { @MainActor in
                    do { try await source.update(filter) } catch { self.finish(error.localizedDescription) }
                }
            } else if self.starting && !self.extended && self.selection == nil { self.connect(filter) }
        }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { if self.starting { self.finish(String(localized: "已取消。")) } }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { self.finish(error.localizedDescription) }
    }

    @MainActor
    func extendedFilter(_ format: Format) async throws -> SCContentFilter {
        guard let display = WFDVirtualDisplay(width: UInt32(format.width), height: UInt32(format.height),
                                              fps: Double(format.fps)) else {
            throw DisplayError(String(localized: "当前系统无法创建独立显示器。"))
        }
        panel = display
        for _ in 0..<30 {
            try Task.checkCancellation()
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            if let screen = content.displays.first(where: { $0.displayID == display.displayID }),
               CGDisplayIsActive(screen.displayID) != 0 && CGDisplayIsInMirrorSet(screen.displayID) == 0 {
                return SCContentFilter(display: screen, excludingWindows: [])
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw DisplayError(String(localized: "没有找到可独立使用的扩展屏。已取消共享。"))
    }

    func connect(_ filter: SCContentFilter?) {
        do {
            let ip = target.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if automatic && pairedLocal == nil {
                guard let pairing else { throw DisplayError(String(localized: "请重新查找电视。")) }
                try pairing.select(groups.indexOfSelectedItem - 1)
                starting = true
                selection = filter
                show(String(localized: "正在发起配对…"), waiting: true)
                return
            }
            let l = try DisplayLink(target: ip)
            if automatic && pairedLocal != l.media.localIP {
                throw DisplayError(String(localized: "电视地址没有通过独立直连接口路由。"))
            }
            if let group = current, !group.joined || group.activeRoute?.local != l.media.localIP {
                throw DisplayError(String(localized: "直连组已改变。请重新选择。"))
            }
            selection = filter
            link = l
            starting = false
            l.onStatus = { [weak self] text in self?.show(text, waiting: true) }
            l.onEnd = { [weak self] message in self?.finish(message) }
            l.onIDR = { [weak self] in self?.source?.encoder.requestIDR() }
            l.onPlay = { [weak self, weak l] format in
                guard let self, let l else { return }
                let live = String(localized: "正在共享到 \(ip)  ·  \(String(format.width)) × \(String(format.height))  ·  \(format.fps) fps")
                if let source = self.source { source.encoder.requestIDR(); self.show(live); return }
                guard self.startTask == nil else { return }
                let shareAudio = self.audio.state == .on
                self.show(String(localized: "准备音视频编码器…"), waiting: true)
                self.startTask = Task { @MainActor in
                    do {
                        let source = try await Task.detached(priority: .userInitiated) {
                            try Capture(format: format, media: l.media, shareAudio: shareAudio)
                        }.value
                        try Task.checkCancellation()
                        guard self.link === l, !l.stopped else { return }
                        source.onFailure = { [weak l] message in l?.stop(message) }
                        let selected: SCContentFilter
                        if self.extended {
                            selected = try await self.extendedFilter(format)
                        } else if let filter = self.selection {
                            selected = filter
                        } else { throw CancellationError() }
                        try Task.checkCancellation()
                        try await source.start(selected, extensionID: self.panel?.displayID)
                        guard self.link === l, !l.stopped else { await source.stop(); return }
                        self.source = source
                    if !self.automatic { self.target.remember(ip) }
                    self.show(live)
                    } catch { l.stop(error.localizedDescription) }
                }
            }
            show(String(localized: "连接 \(ip)…"), waiting: true)
            l.start(direct ? .direct : .infrastructure)
            let group = current
            monitor = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak l, weak self] _ in
                guard let l, let self else { return }
                if let id = self.panel?.displayID, CGDisplayIsActive(id) == 0 || CGDisplayIsInMirrorSet(id) != 0 {
                    l.stop(String(localized: "扩展屏已断开或已切换为镜像。"))
                    return
                }
                if let group, !group.joined || group.activeRoute?.local != l.media.localIP {
                    l.stop(String(localized: "直连组已断开。"))
                }
            }
        } catch { finish(error.localizedDescription) }
    }

    func finish(_ reason: String) {
        cancelWirelessOperation()
        monitor?.invalidate()
        monitor = nil
        let active = link
        link = nil
        active?.onEnd = nil
        active?.stop(reason)
        stopPairing()
        startTask?.cancel()
        startTask = nil
        let oldPanel = panel
        panel = nil
        if let source {
            Task { @MainActor in
                await source.stop()
                withExtendedLifetime(oldPanel) {}
            }
        }
        source = nil
        selection = nil
        starting = false
        picker.isActive = false
        show(reason)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        finish(String(localized: "已退出。"))
        picker.remove(self)
    }
}
