import AppKit

final class VPNSection: MenuSection {
    private let monitor: VPNMonitor
    private let vpnController: VPNController
    private let actions: MenuActions

    // 每个 tunnel 一行（即时速度 + 累计流量并排），用于 refresh 原地更新。
    private struct TunnelRow {
        let interfaceName: String
        let item: NSMenuItem
    }
    private var rows: [TunnelRow] = []

    init(monitor: VPNMonitor, vpnController: VPNController, actions: MenuActions) {
        self.monitor = monitor
        self.vpnController = vpnController
        self.actions = actions
    }

    var structureSignature: String {
        let conn = monitor.status.connected ? "TC" : "TD"
        let ifaces = monitor.status.tunnels.map(\.interfaceName).joined(separator: ",")
        return "\(conn)[\(ifaces)]\(vpnController.openVPNMenuAction)"
    }

    func addItems(to menu: NSMenu) -> Bool {
        let vpn = monitor.status
        let headerFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

        rows = []

        if vpn.connected {
            let header = "\(L10n.vpn): \(L10n.vpnConnected)"
            addHeader(header, font: headerFont, to: menu)

            for tunnel in vpn.tunnels {
                addTunnelBlock(tunnel: tunnel, to: menu)
            }

            applyRows()

            addOpenVPNAction(vpnController.openVPNMenuAction, to: menu)
        } else {
            let header = "\(L10n.vpn): \(L10n.vpnDisconnected)"
            let item = NSMenuItem(title: header, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.attributedTitle = NSAttributedString(string: header, attributes: [
                .font: headerFont,
                .foregroundColor: NSColor.systemRed,
            ])
            menu.addItem(item)

            addOpenVPNAction(vpnController.openVPNMenuAction, to: menu)
        }
        return true
    }

    func refresh() {
        applyRows()
    }

    // MARK: - helpers

    private func addOpenVPNAction(_ action: OpenVPNMenuAction, to menu: NSMenu) {
        let label: String
        let color: NSColor
        switch action {
        case .none:
            return
        case .connect:
            label = L10n.vpnConnectAction
            color = .systemGreen
        case .disconnect:
            label = L10n.vpnDisconnectAction
            color = .systemRed
        }

        let item = NSMenuItem(title: label, action: #selector(MenuActions.toggleVPN), keyEquivalent: "")
        item.target = actions
        item.attributedTitle = NSAttributedString(string: "  \(label)", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: color,
        ])
        menu.addItem(item)
    }

    private func addTunnelBlock(tunnel: TunnelInfo, to menu: NSMenu) {
        if let ip = tunnel.localIP {
            let detailStr = "  \(tunnel.interfaceName)  \(ip)"
            let item = NSMenuItem(title: detailStr, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.attributedTitle = NSAttributedString(string: detailStr, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: NSColor.systemGreen,
            ])
            menu.addItem(item)
        }

        let item = NSMenuItem()
        item.isEnabled = false
        menu.addItem(item)

        rows.append(TunnelRow(
            interfaceName: tunnel.interfaceName,
            item: item
        ))
    }

    private func applyRows() {
        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let tunnelsByName = Dictionary(uniqueKeysWithValues: monitor.status.tunnels.map { ($0.interfaceName, $0) })

        for row in rows {
            guard let tunnel = tunnelsByName[row.interfaceName] else { continue }

            let sp = "  ↓ \(VPNMonitor.formatSpeed(tunnel.speedIn))  ↑ \(VPNMonitor.formatSpeed(tunnel.speedOut))"
            let tt = "↓ \(VPNMonitor.formatBytes(tunnel.bytesIn))  ↑ \(VPNMonitor.formatBytes(tunnel.bytesOut))"

            let line = NSMutableAttributedString()
            line.append(NSAttributedString(string: sp, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            line.append(NSAttributedString(string: "   ·   ", attributes: [
                .font: font, .foregroundColor: NSColor.quaternaryLabelColor,
            ]))
            line.append(NSAttributedString(string: tt, attributes: [
                .font: font, .foregroundColor: NSColor.tertiaryLabelColor,
            ]))
            row.item.attributedTitle = line
        }
    }

    @discardableResult
    private func addHeader(_ title: String, font: NSFont, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        menu.addItem(item)
        return item
    }
}
