import AppKit
import SwiftUI

/// 点菜单栏图标弹出的面板。
///
/// 不用 NSMenu：菜单项只能堆富文本，放不下图表、开关和分段控件，刷新还要整份重建。
/// 不用 NSPopover：它带箭头，且要激活 App 才能点外面关闭，会抢走用户正在用的窗口的焦点。
final class PanelController: NSObject, NSWindowDelegate {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var isOpen: Bool { panel.isVisible }

    private let model: PanelModel
    private let statusItem: NSStatusItem
    private let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 400),
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
    private var outsideClickMonitor: Any?
    private var closedAt = Date.distantPast
    private static let cornerRadius: CGFloat = 18
    private static let screenMargin: CGFloat = 8

    init(statusItem: NSStatusItem, model: PanelModel) {
        self.statusItem = statusItem
        self.model = model
        super.init()

        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .utilityWindow
        panel.setAccessibilityLabel("NetSpeed")
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }

        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    @objc private func toggle() {
        // 点图标时面板可能已经因为失去焦点先关了，这一下就是「关」，不能又打开。
        if isOpen { close() } else if Date().timeIntervalSince(closedAt) > 0.25 { open() }
    }

    private func open() {
        guard let anchor = anchorFrame(), let screen = screen(for: anchor) else { return }
        onOpen?()

        let maxHeight = anchor.minY - screen.visibleFrame.minY - Self.screenMargin * 2
        let root = PanelView(model: model, maxHeight: maxHeight,
                             onHeight: { [weak self] height in
                                 // 回调发生在布局过程中，此时改窗口大小，内容不会跟着重排。
                                 DispatchQueue.main.async { self?.resize(to: height) }
                             },
                             close: { [weak self] in self?.close() })
        let hosting = FirstMouseHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = Self.background(containing: hosting)

        let area = screen.visibleFrame
        let x = min(max(anchor.midX - PanelView.width / 2, area.minX + Self.screenMargin),
                    area.maxX - PanelView.width - Self.screenMargin)
        let height = min(panel.frame.height, maxHeight)
        panel.setFrame(NSRect(x: x, y: anchor.minY - 6 - height, width: PanelView.width, height: height), display: true)
        panel.makeKeyAndOrderFront(nil)

        // 按下事件处理完后系统会清掉高亮，所以放到下一轮再设。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen else { return }
            self.statusItem.button?.highlight(true)
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            guard let self else { return }
            // 图标自己的点击交给 toggle()。
            if let anchor = self.anchorFrame(), anchor.contains(NSEvent.mouseLocation) { return }
            self.close()
        }
    }

    func close() {
        guard isOpen else { return }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        closedAt = Date()
        panel.orderOut(nil)
        panel.contentView = nil  // 关着时不留视图树
        statusItem.button?.highlight(false)
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// 内容增减时顶边不动，只向下伸缩。
    private func resize(to height: CGFloat) {
        var frame = panel.frame
        guard height > 0, abs(frame.height - height) > 0.5 else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func anchorFrame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func screen(for anchor: NSRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
    }

    private static func background(containing content: NSView) -> NSView {
        // 用约束钉住四边：NSGlassEffectView 不会按 autoresizingMask 摆放 contentView，内容会错位。
        let holder = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: holder.topAnchor),
            content.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
        ])
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = holder
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        holder.autoresizingMask = [.width, .height]
        holder.frame = effect.bounds
        effect.addSubview(holder)
        return effect
    }
}

/// 无边框窗口默认不能成为 key window，那样开关和按钮会显示成未激活的灰色。
private final class KeyablePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
