import AppKit
import IOKit

/// 面板的数据和动作。各 monitor 仍是数据源；`sync()` 重新采样并触发界面刷新。
final class PanelModel: ObservableObject {
    struct Watched: Identifiable {
        let name: String
        let pid: Int?
        var id: String { name }
    }

    /// 等待用户确认的结束操作。点 ✕ 那一刻就记下进程身份，确认前 PID 被复用也不会杀错。
    struct PendingKill: Equatable {
        let pid: Int
        let name: String
        /// 其他用户（通常是 root）的进程读不到，为 nil。
        let identity: ProcessIdentity?
        /// `ps` 报的启动时间，任何用户的进程都读得到；提权 kill 前靠它复核。
        let startStamp: String?
    }

    let net: NetMonitor
    let cpu: CPUMonitor
    let memory: MemoryMonitor
    let traffic: TrafficMonitor
    let mainland: LatencyMonitor
    let overseas: LatencyMonitor
    let vpn: VPNMonitor
    let quota: QuotaMonitor
    let caffeine: CaffeineMonitor
    let lid = LidSleepMonitor()
    private let vpnController: VPNController

    private(set) var topCPU: [TopProcess] = []
    private(set) var topMemory: [MemProcess] = []
    private(set) var abnormal: [TopProcess] = []
    private(set) var watched: [Watched] = []
    private(set) var openVPNAction: OpenVPNMenuAction = .none
    @Published private(set) var pendingKill: PendingKill?

    /// 面板关着时不刷新。
    var isVisible: () -> Bool = { false }

    init(net: NetMonitor, cpu: CPUMonitor, memory: MemoryMonitor, traffic: TrafficMonitor,
         mainland: LatencyMonitor, overseas: LatencyMonitor, vpn: VPNMonitor,
         vpnController: VPNController, quota: QuotaMonitor, caffeine: CaffeineMonitor) {
        self.net = net
        self.cpu = cpu
        self.memory = memory
        self.traffic = traffic
        self.mainland = mainland
        self.overseas = overseas
        self.vpn = vpn
        self.vpnController = vpnController
        self.quota = quota
        self.caffeine = caffeine

        lid.onUpdate = { [weak self] in self?.redraw() }
        lid.onError = { Self.showAlert(L10n.lidError, $0) }
    }

    /// 只重画，不重新扫描进程。
    func redraw() {
        if isVisible() { objectWillChange.send() }
    }

    /// 重新采样并刷新，只在面板打开时调用（要遍历全部进程）。
    func sync() {
        caffeine.update()
        cpu.update()
        memory.update()
        traffic.update()
        openVPNAction = vpnController.openVPNMenuAction
        // 确认期间冻结列表：行一动，正要点的按钮就可能换成别的进程。
        if pendingKill == nil {
            let names = cpu.watchedProcesses
            let running = names.isEmpty ? [] : cpu.readTopProcesses(count: .max)
            watched = names.map { name in Watched(name: name, pid: running.first { $0.name == name }?.pid) }
            topCPU = cpu.topProcesses
            topMemory = memory.topProcesses
            abnormal = cpu.abnormalProcesses
        }
        objectWillChange.send()
    }

    func panelDidClose() { pendingKill = nil }

    // MARK: - 进程

    func requestKill(pid: Int, name: String) {
        pendingKill = PendingKill(pid: pid, name: name, identity: ProcessLister.identity(pid: pid),
                                  startStamp: PrivilegedKill.startStamp(pid: pid))
    }

    func cancelKill() { pendingKill = nil }

    func confirmKill() {
        guard let target = pendingKill else { return }
        pendingKill = nil
        let outcome = target.identity.map { ProcessTerminator.terminate($0, force: false) } ?? .denied
        // 没有启动时间说明点 ✕ 时进程就已经退出，不能拿这个 PID 去提权。
        if outcome == .denied, let stamp = target.startStamp {
            PrivilegedKill.run(pid: target.pid, startStamp: stamp)
        }
        sync()
    }

    func resetTraffic() {
        traffic.reset()
        objectWillChange.send()
    }

    // MARK: - 隧道

    func toggleOpenVPN() {
        vpnController.toggle()
        openVPNAction = vpnController.openVPNMenuAction
        redraw()
    }

    // MARK: - 保持唤醒

    func setCaffeine(_ on: Bool) {
        let result = caffeine.setEnabled(on)
        objectWillChange.send()
        if result != kIOReturnSuccess { Self.showAlert(L10n.caffeineError, "macOS: \(result)") }
    }

    var lidIsOn: Bool { lid.phase == .active || lid.phase == .authorizing }

    var lidCanToggle: Bool {
        switch lid.phase {
        case .idle: return lid.systemSleepDisabled != nil
        case .active: return true
        case .authorizing, .stopping, .recovering: return false
        }
    }

    func setLid(_ on: Bool) {
        if on { lid.start() } else { lid.stop() }
        objectWillChange.send()
    }

    func recoverLid() {
        // This is a global setting of unknown ownership, so make its scope explicit.
        let alert = NSAlert()
        alert.messageText = L10n.lidRecovery
        alert.informativeText = L10n.lidRecoveryExplanation
        alert.addButton(withTitle: L10n.lidRestoreButton)
        alert.addButton(withTitle: L10n.lidCancel)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { lid.recover() }
    }

    private static func showAlert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
