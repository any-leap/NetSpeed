import AppKit

final class StatusBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let netMonitor = NetMonitor()
    private let cpuMonitor = CPUMonitor()
    private let memoryGuard = MemoryGuard()
    private let memoryAlertPanel = MemoryAlertPanelController()
    private let vpnMonitor = VPNMonitor()
    private let latencyMonitorCN: LatencyMonitor
    private let latencyMonitorIntl: LatencyMonitor
    private let quotaMonitor = QuotaMonitor()
    private let notifier = NotificationHelper()
    private let vpnController: VPNController
    private let model: PanelModel
    private let panel: PanelController
    private var guardTimer: Timer?
    private var prefsObserver: NSObjectProtocol?

    override init() {
        let prefs = Preferences.shared
        latencyMonitorCN = LatencyMonitor(name: "mainland", targets: prefs.latencyTargetsCN)
        latencyMonitorIntl = LatencyMonitor(name: "overseas", targets: prefs.latencyTargetsIntl)
        vpnController = VPNController(monitor: vpnMonitor, notifier: notifier)
        model = PanelModel(
            net: netMonitor, cpu: cpuMonitor, memory: MemoryMonitor(), traffic: TrafficMonitor(),
            mainland: latencyMonitorCN, overseas: latencyMonitorIntl, vpn: vpnMonitor,
            vpnController: vpnController, quota: quotaMonitor, caffeine: CaffeineMonitor()
        )
        panel = PanelController(statusItem: statusItem, model: model)

        super.init()

        model.isVisible = { [weak self] in self?.panel.isOpen ?? false }
        let redraw: () -> Void = { [weak self] in self?.model.redraw() }
        vpnController.onToggleCompleted = redraw
        latencyMonitorCN.onUpdate = redraw
        latencyMonitorIntl.onUpdate = redraw
        quotaMonitor.onUpdate = redraw

        panel.onOpen = { [weak self] in
            guard let self else { return }
            self.latencyMonitorCN.setFastPolling(true)
            self.latencyMonitorIntl.setFastPolling(true)
            self.model.sync()
        }
        panel.onClose = { [weak self] in
            guard let self else { return }
            self.latencyMonitorCN.setFastPolling(false)
            self.latencyMonitorIntl.setFastPolling(false)
            self.model.panelDidClose()
        }

        latencyMonitorCN.start()
        latencyMonitorIntl.start()
        quotaMonitor.start()

        // 设置窗口改了测速地址 → 下一轮起用新地址。CPU 相关设置由 CPUMonitor 每次直接读取。
        prefsObserver = NotificationCenter.default.addObserver(
            forName: Preferences.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.latencyMonitorCN.setTargets(prefs.latencyTargetsCN)
            self.latencyMonitorIntl.setTargets(prefs.latencyTargetsIntl)
        }

        vpnMonitor.onDisconnect = { [weak self] in
            self?.notifier.send(
                title: L10n.tunnelDisconnectedTitle,
                message: L10n.tunnelDisconnectedMessage
            )
        }

        netMonitor.onChange = { [weak self] in
            guard let self else { return }
            self.vpnMonitor.update()
            self.updateLabel()
            // CPU/内存/流量排行要遍历全部进程，只有面板里看得到，面板关着就不扫（CPU 异常告警有自己的 10 秒扫描）。
            if self.panel.isOpen { self.model.sync() }
        }

        memoryGuard.onAlert = { [weak self] alert in
            self?.cpuMonitor.addAlert("\(alert.title) · \(alert.message)")
            self?.memoryAlertPanel.show(alert)
        }
        memoryGuard.onScan = { [weak self] processes in self?.memoryAlertPanel.refresh(processes) }

        // CPUGuard + 内存告警 check every 10 seconds
        guardTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.cpuMonitor.guardCheck()
            self?.memoryGuard.check()
        }
    }

    // MARK: - Menu Bar Label (network speed only)

    private func updateLabel() {
        guard let button = statusItem.button else { return }

        let font = NSFont.systemFont(ofSize: 9, weight: .medium)

        // Fixed width based on widest possible value "999.9 MB/s"
        let maxSpeedStr = NSAttributedString(string: "999.9 KB/s", attributes: [.font: font])
        let arrowStr = NSAttributedString(string: "↑ ", attributes: [.font: font])
        let fixedWidth = arrowStr.size().width + maxSpeedStr.size().width

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineSpacing = 0
        paragraphStyle.maximumLineHeight = 11
        paragraphStyle.minimumLineHeight = 11

        let tab = NSTextTab(textAlignment: .right, location: fixedWidth)
        paragraphStyle.tabStops = [tab]

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraphStyle,
        ]

        let upLine = "↑\t\(netMonitor.upSpeed)"
        let downLine = "↓\t\(netMonitor.downSpeed)"
        let text = "\(upLine)\n\(downLine)"
        let attrStr = NSMutableAttributedString(string: text, attributes: attrs)

        let w = ceil(fixedWidth) + 4
        let h: CGFloat = 22

        let image = NSImage(size: NSSize(width: w, height: h))
        image.lockFocusFlipped(true)
        attrStr.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        image.unlockFocus()
        image.isTemplate = true

        button.image = image
        button.title = ""
    }

    deinit {
        guardTimer?.invalidate()
        if let prefsObserver { NotificationCenter.default.removeObserver(prefsObserver) }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()
        statusBar = StatusBarController()
    }

    /// 菜单栏应用不显示主菜单，但设置窗口里的文本框要靠它才能响应
    /// ⌘C/⌘V/⌘X/⌘A/⌘Z 和 ⌘W。
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        return main
    }
}

// 纯 AppKit 入口，不用 SwiftUI App：SwiftUI 的 App 至少要一个 Scene，之前塞的空
// `Settings { EmptyView() }` 会被系统窗口恢复在开机/登录时弹出一个空白
// "NetSpeed Settings" 窗口。设置窗口改由面板「设置…」按需创建，见 SettingsWindow.swift。
@main
enum NetSpeedMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
