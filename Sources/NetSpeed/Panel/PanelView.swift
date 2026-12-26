import SwiftUI

/// 版式：一整块面板，靠留白和细线分组，不给每段套卡片。
/// 颜色只有两种用途：区分大陆/海外两条线路，以及提示需要处理的状态。
struct PanelView: View {
    static let width: CGFloat = 340
    static let cornerRadius: CGFloat = 18
    private static let footerHeight: CGFloat = 41

    @ObservedObject var model: PanelModel
    let maxHeight: CGFloat
    let onHeight: (CGFloat) -> Void
    let close: () -> Void
    @State private var contentHeight: CGFloat = 400

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    AttentionSection(model: model)
                    LatencySection(model: model)
                    ThroughputSection(model: model)
                    Divider()
                    ProcessSection(model: model)
                    Divider()
                    TunnelSection(model: model)
                    if let subs = model.quota.status?.subscriptions, !subs.isEmpty {
                        Divider()
                        QuotaSection(subscriptions: subs)
                    }
                    Divider()
                    AwakeSection(model: model)
                    if !model.cpu.recentAlerts.isEmpty {
                        Divider()
                        AlertsSection(alerts: model.cpu.recentAlerts)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight, maxHeight - Self.footerHeight))
            footer
        }
        .frame(width: Self.width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        // 玻璃会透出背后窗口的亮度：深色模式下压在白色窗口上会变成中灰，小字看不清。垫一层底色保证对比度。
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6),
                    in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button(L10n.settingsMenuItem) {
                    close()
                    SettingsWindowController.shared.show()
                }
                .keyboardShortcut(",")
                Spacer()
                Button(L10n.quit) { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
        }
        .frame(height: Self.footerHeight)
    }
}

// MARK: - 组件

extension Color {
    /// 次要文字。系统的 `.secondary` 叠在玻璃材质上太淡，小字看不清。
    static let soft = Color.primary.opacity(0.68)
}

private let rowHeight: CGFloat = 23

/// 平时只是文字，悬停才显出底色。
private struct QuietButtonStyle: ButtonStyle {
    var tint: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, tint: tint)
    }

    private struct Label: View {
        let configuration: Configuration
        let tint: Color
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

private struct SectionTitle<Trailing: View>: View {
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 12, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .frame(minHeight: 22)
    }
}

private struct Meter: View {
    let fraction: Double
    /// nil = 正常，用中性色。
    var alert: Color?

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.primary.opacity(0.15))
                .overlay(alignment: .leading) {
                    Capsule().fill(alert ?? .primary.opacity(0.65))
                        .frame(width: geo.size.width * min(max(fraction, 0), 1))
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// 一行进程。悬停出现 ✕，点了之后整行变成确认，不会一点就杀。
private struct ProcessRow: View {
    @ObservedObject var model: PanelModel
    let pid: Int?
    let name: String
    let value: String
    var action = L10n.kill
    /// nil = 正常。
    var alert: Color?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if let pid, model.pendingKill?.pid == pid {
                Text(L10n.confirmProcessAction(action, name)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                HStack(spacing: 0) {
                    Button(L10n.lidCancel) { model.cancelKill() }.buttonStyle(QuietButtonStyle())
                    Button(action) { model.confirmKill() }.buttonStyle(QuietButtonStyle(tint: .red))
                }
                .padding(.trailing, -8)
            } else {
                Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(alert ?? .primary).help(name)
                Spacer(minLength: 4)
                if let pid, hovering {
                    Button { model.requestKill(pid: pid, name: name) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.soft)
                    }
                    .buttonStyle(.plain)
                    .help("\(action) \(name) (PID \(pid))")
                }
                Text(value).monospacedDigit().foregroundStyle(alert ?? .soft)
            }
        }
        .font(.system(size: 12))
        .frame(height: rowHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("\(action) \(name)")) {
            if let pid { model.requestKill(pid: pid, name: name) }
        }
    }
}

// MARK: - 需要处理的

/// 有异常才出现，放在最上面。
private struct AttentionSection: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let missing = model.watched.filter { $0.pid == nil }
        if !model.abnormal.isEmpty || !missing.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(missing) { item in
                    title(L10n.watchedNotRunningAlert(item.name), .red)
                }
                if !model.abnormal.isEmpty {
                    title("\(L10n.abnormal) · CPU ≥ \(Int(model.cpu.cpuThreshold))%", .orange)
                    ForEach(model.abnormal.prefix(5), id: \.pid) { p in
                        ProcessRow(model: model, pid: p.pid, name: p.name, value: String(format: "%.0f%%", p.cpu))
                    }
                }
            }
            Divider()
        }
    }

    private func title(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(height: rowHeight)
    }
}

// MARK: - 网络

private struct LatencySection: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                readout(L10n.latencyMainland, model.mainland, LatencyChart.mainlandColor)
                readout(L10n.latencyOverseas, model.overseas, LatencyChart.overseasColor)
            }
            LatencyChart(mainland: model.mainland.history, overseas: model.overseas.history,
                         capacity: model.mainland.maxHistory)
                .frame(height: 62)
        }
    }

    private func readout(_ title: String, _ monitor: LatencyMonitor, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Capsule().fill(color).frame(width: 10, height: 3)
                Text(title).font(.system(size: 12)).foregroundStyle(Color.soft)
            }
            Group {
                if let ms = monitor.current {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(verbatim: "\(Int(ms.rounded()))")
                            .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(verbatim: "ms").font(.system(size: 12)).foregroundStyle(Color.soft)
                    }
                } else {
                    // 还没测完第一轮和测了但全部超时，是两回事。
                    let pending = monitor.history.isEmpty
                    Text(pending ? "—" : L10n.latencyTimeout)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(pending ? Color.soft : Color.red)
                }
            }
            .frame(height: 36)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ThroughputSection: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                speed("arrow.down", model.net.downSpeed, L10n.download)
                speed("arrow.up", model.net.upSpeed, L10n.upload)
            }
            ThroughputChart(down: model.net.downHistory, up: model.net.upHistory, capacity: model.net.maxHistory)
                .frame(height: 46)
        }
    }

    private func speed(_ icon: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(Color.soft)
            Text(value).font(.system(size: 15, weight: .medium, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }
}

// MARK: - 进程

private struct ProcessSection: View {
    enum Tab: String { case cpu, memory, traffic, watched }

    @ObservedObject var model: PanelModel
    @AppStorage("panelProcessTab") private var tab = Tab.cpu
    @AppStorage("panelTrafficCumulative") private var cumulative = false

    private var mem: MemoryInfo { model.memory.info }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                gauge(L10n.cpu, String(format: "%.0f%%", model.cpu.cpuUsage), model.cpu.cpuUsage / 100)
                gauge(L10n.memory, memoryText, mem.usagePercent / 100, pressureColor)
            }
            Picker(L10n.processes, selection: $tab) {
                Text(L10n.cpu).tag(Tab.cpu)
                Text(L10n.memory).tag(Tab.memory)
                Text(L10n.trafficTab).tag(Tab.traffic)
                if !model.watched.isEmpty { Text(L10n.watchedTab).tag(Tab.watched) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: tab) { model.cancelKill() }

            VStack(alignment: .leading, spacing: 0) {
                switch tab {
                case .cpu: cpuList
                case .memory: memoryList
                case .traffic: trafficList
                case .watched: watchedList
                }
            }
            // 各标签页等高（一行说明 + 5 个进程），切换时面板不跳。
            .frame(height: rowHeight * 6, alignment: .top)
            // 名单在设置里清空后「关注」标签会消失，别停在一个没有标签的页上。
            .onChange(of: model.watched.isEmpty, initial: true) { _, empty in
                if empty && tab == .watched { tab = .cpu }
            }
        }
    }

    private var memoryText: String {
        let gb = 1_073_741_824.0
        return String(format: "%.1f / %.0f GB", Double(mem.used) / gb, Double(mem.total) / gb)
    }

    /// 与内存告警同一套判据：swap 过阈值或内核压力非正常才上色。
    private var pressureColor: Color? {
        if mem.swapUsed >= Preferences.shared.swapAlertBytes || mem.pressureLevel == .critical { return .red }
        return mem.pressureLevel == .warning ? .orange : nil
    }

    private func gauge(_ title: String, _ value: String, _ fraction: Double, _ alert: Color? = nil) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).foregroundStyle(Color.soft)
                Spacer()
                Text(value).monospacedDigit()
            }
            .font(.system(size: 12))
            Meter(fraction: fraction, alert: alert)
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ leading: String, _ trailing: String, _ alert: Color? = nil) -> some View {
        HStack {
            Text(leading)
            Spacer()
            Text(trailing)
        }
        .font(.system(size: 11)).monospacedDigit()
        .foregroundStyle(alert ?? .soft)
        .frame(height: rowHeight)
    }

    @ViewBuilder private var cpuList: some View {
        note(L10n.topCPU, L10n.cpuPerCoreNote)
        ForEach(model.topCPU, id: \.pid) { p in
            ProcessRow(model: model, pid: p.pid, name: p.name, value: String(format: "%.1f%%", p.cpu),
                       alert: model.cpu.sustainedPids.contains(p.pid) ? .red : nil)
        }
    }

    @ViewBuilder private var memoryList: some View {
        note("\(L10n.swap) \(MemoryMonitor.formatBytes(mem.swapUsed))",
             "\(L10n.memoryPressure) \(L10n.pressureName(mem.pressureLevel))", pressureColor)
            .help("\(L10n.app) \(MemoryMonitor.formatBytes(mem.appMemory)) · \(L10n.wired) \(MemoryMonitor.formatBytes(mem.wired)) · \(L10n.compressed) \(MemoryMonitor.formatBytes(mem.compressed))")
        ForEach(model.topMemory, id: \.pid) { p in
            ProcessRow(model: model, pid: p.pid, name: p.name, value: MemoryMonitor.formatBytes(p.mem))
        }
    }

    private var watchedList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(model.watched) { item in
                    ProcessRow(model: model, pid: item.pid, name: item.name,
                               value: item.pid == nil ? L10n.notRunning : L10n.running,
                               action: L10n.restart, alert: item.pid == nil ? .red : nil)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private var trafficList: some View {
        let items = cumulative ? model.traffic.topByCumulative : model.traffic.topByLive.filter { $0.speedTotal > 0 }
        HStack(spacing: 0) {
            Group {
                Button(L10n.trafficLive) { cumulative = false }
                    .buttonStyle(QuietButtonStyle(tint: cumulative ? .soft : .primary))
                    .accessibilityAddTraits(cumulative ? [] : .isSelected)
                Button(L10n.trafficCumulative) { cumulative = true }
                    .buttonStyle(QuietButtonStyle(tint: cumulative ? .primary : .soft))
                    .accessibilityAddTraits(cumulative ? .isSelected : [])
            }
            Spacer()
            if cumulative {
                Button(L10n.resetTraffic) { model.resetTraffic() }
                    .buttonStyle(QuietButtonStyle(tint: .accentColor))
                    .keyboardShortcut("r")
                    .help(model.traffic.resetTime.map { L10n.sinceDuration(Int(Date().timeIntervalSince($0))) } ?? "")
            }
        }
        .padding(.horizontal, -8)
        .frame(height: rowHeight)
        if items.isEmpty {
            Text(L10n.noTraffic).font(.system(size: 12)).foregroundStyle(Color.soft).frame(height: rowHeight)
        }
        ForEach(items, id: \.name) { p in
            HStack(spacing: 6) {
                Text(p.name).lineLimit(1).truncationMode(.middle).help(p.name)
                Spacer(minLength: 4)
                Group {
                    Text("↓ " + (cumulative ? TrafficMonitor.formatBytes(p.bytesIn) : TrafficMonitor.formatSpeed(p.speedIn)))
                    Text("↑ " + (cumulative ? TrafficMonitor.formatBytes(p.bytesOut) : TrafficMonitor.formatSpeed(p.speedOut)))
                }
                .monospacedDigit().foregroundStyle(Color.soft)
                .frame(width: 84, alignment: .trailing)
            }
            .font(.system(size: 12))
            .frame(height: rowHeight)
        }
    }
}

// MARK: - 隧道与配额

private struct TunnelSection: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: L10n.vpn) {
                switch model.openVPNAction {
                case .none: EmptyView()
                case .connect: Button(L10n.vpnConnectAction) { model.toggleOpenVPN() }.controlSize(.small)
                case .disconnect: Button(L10n.vpnDisconnectAction) { model.toggleOpenVPN() }.controlSize(.small)
                }
            }
            if model.vpn.status.tunnels.isEmpty {
                Text(L10n.vpnDisconnected).font(.system(size: 12)).foregroundStyle(Color.soft)
            }
            ForEach(model.vpn.status.tunnels, id: \.interfaceName) { t in
                VStack(spacing: 2) {
                    HStack {
                        Text(t.interfaceName)
                        Spacer()
                        Text("↓ \(VPNMonitor.formatSpeed(t.speedIn))  ↑ \(VPNMonitor.formatSpeed(t.speedOut))")
                    }
                    .font(.system(size: 12))
                    HStack {
                        Text(t.localIP ?? "—")
                        Spacer()
                        Text("↓ \(VPNMonitor.formatBytes(t.bytesIn))  ↑ \(VPNMonitor.formatBytes(t.bytesOut))")
                    }
                    .font(.system(size: 11)).foregroundStyle(Color.soft)
                }
                .monospacedDigit()
            }
        }
    }
}

private struct QuotaSection: View {
    let subscriptions: [QuotaStatus.Subscription]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: L10n.quotaTitle) { EmptyView() }
            ForEach(subscriptions, id: \.name) { sub in
                HStack(spacing: 8) {
                    Text(sub.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text("\(L10n.quotaToday) \(QuotaMonitor.formatGB(sub.todayBytes))").foregroundStyle(Color.soft)
                    if let pct = sub.remainingPct {
                        Meter(fraction: pct / 100, alert: alert(pct)).frame(width: 44)
                        Text(L10n.quotaRemaining(Int(pct)))
                            .foregroundStyle(alert(pct) ?? .primary)
                            .frame(width: 56, alignment: .trailing)
                    }
                }
                .font(.system(size: 12)).monospacedDigit()
                .help(detail(sub))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func alert(_ remaining: Double) -> Color? {
        remaining < 15 ? .red : remaining < 30 ? .orange : nil
    }

    private func detail(_ sub: QuotaStatus.Subscription) -> String {
        guard let used = sub.usedBytes, let total = sub.totalBytes else { return "" }
        return "\(QuotaMonitor.formatGB(used)) / \(QuotaMonitor.formatGB(total))"
            + (sub.resetsMonthly == true ? " \(L10n.quotaMonthly)" : "")
    }
}

// MARK: - 保持唤醒

private struct AwakeSection: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(L10n.awakeTitle, caffeineStatus, help: L10n.caffeineExplanation) {
                toggle(L10n.awakeTitle, isOn: model.caffeine.isEnabled) { model.setCaffeine($0) }
            }
            row(L10n.lidTitle, lidStatus, help: L10n.lidExplanation) {
                if model.lid.recoveryNeeded {
                    Button(L10n.lidRestoreButton) { model.recoverLid() }.controlSize(.small)
                } else {
                    toggle(L10n.lidTitle, isOn: model.lidIsOn) { model.setLid($0) }
                        .disabled(!model.lidCanToggle)
                }
            }
        }
    }

    private func toggle(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: set))
            .toggleStyle(.switch).controlSize(.small).labelsHidden()
    }

    private func row<Control: View>(_ title: String, _ status: String, help: String,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12))
                Text(status).font(.system(size: 11)).foregroundStyle(Color.soft)
            }
            Spacer()
            control()
        }
        .help(help)
    }

    private var caffeineStatus: String {
        if model.caffeine.isEnabled { return L10n.awakeOwn }
        guard let awake = model.caffeine.systemIsAwake else { return L10n.statusUnknown }
        return awake ? L10n.awakeExternal : L10n.awakeOff
    }

    private var lidStatus: String {
        switch model.lid.phase {
        case .authorizing: return L10n.lidStatusAuthorizing
        case .active: return L10n.lidStatusActive
        case .stopping, .recovering: return L10n.lidStatusRestoring
        case .idle:
            if model.lid.recoveryNeeded { return L10n.lidStatusRecovery }
            return model.lid.systemSleepDisabled == nil ? L10n.statusUnknown : L10n.lidStatusOff
        }
    }
}

// MARK: - 最近告警

private struct AlertsSection: View {
    let alerts: [AlertRecord]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: L10n.recentAlerts) {
                if alerts.count > 1 {
                    Button(expanded ? L10n.showLess : L10n.showAll(min(alerts.count, 5))) { expanded.toggle() }
                        .buttonStyle(QuietButtonStyle(tint: .accentColor))
                        .padding(.trailing, -8)
                }
            }
            ForEach(Array(alerts.prefix(expanded ? 5 : 1).enumerated()), id: \.offset) { _, alert in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(alert.time).monospacedDigit().foregroundStyle(Color.soft)
                    Text(alert.message).lineLimit(2).help(alert.message)
                }
                .font(.system(size: 11))
            }
        }
    }
}
