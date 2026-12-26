import AppKit
import SwiftUI

/// 给进程发信号前核对身份，避免 PID 被复用后杀错。
enum ProcessTerminator {
    enum Outcome { case sent, gone, denied }

    static func terminate(_ identity: ProcessIdentity, force: Bool) -> Outcome {
        guard ProcessLister.isAlive(identity) else { return .gone }
        if kill(pid_t(identity.pid), force ? SIGKILL : SIGTERM) == 0 { return .sent }
        return errno == ESRCH ? .gone : .denied
    }
}

/// 用管理员权限结束其他用户的进程。输密码可能花很久，期间 PID 可能已换主，
/// 所以由提权后的 shell 在 kill 前一刻再核对启动时间。
enum PrivilegedKill {
    /// 进程不存在时返回 nil。
    static func startStamp(pid: Int) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", stampCommand(pid: pid)]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let stamp = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        return stamp.isEmpty ? nil : stamp
    }

    static func command(pid: Int, startStamp: String) -> String {
        "[ \"$(\(stampCommand(pid: pid)))\" = '\(startStamp)' ] && /bin/kill \(pid)"
    }

    static func run(pid: Int, startStamp: String) {
        let escaped = command(pid: pid, startStamp: startStamp)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?
            .executeAndReturnError(&error)
    }

    private static func stampCommand(pid: Int) -> String {
        "LC_ALL=C TZ=UTC /bin/ps -o lstart= -p \(pid)"
    }
}

final class MemoryAlertModel: ObservableObject {
    enum RowState { case running, quitting, unresponsive, ended, denied }

    struct Row: Identifiable {
        let id: ProcessIdentity
        let name: String
        var bytes: UInt64
        var state: RowState = .running
    }

    @Published private(set) var title = ""
    @Published private(set) var message = ""
    @Published private(set) var time = Date()
    @Published private(set) var rows: [Row] = []

    /// 发 SIGTERM 后等多久还没退出就改为提供「强制结束」。
    private let graceSeconds: TimeInterval

    init(graceSeconds: TimeInterval = 5) { self.graceSeconds = graceSeconds }

    func load(_ alert: MemoryAlert) {
        title = alert.title
        message = alert.message
        time = Date()
        rows = alert.processes.map { Row(id: $0.identity, name: $0.name, bytes: $0.mem) }
    }

    /// 只更新已有行的数字和存活状态，不增删、不重排：行一动，正要点的按钮就可能换成别的进程。
    func refresh(_ processes: [MemProcess]) {
        let current = Dictionary(processes.map { ($0.identity, $0.mem) }, uniquingKeysWith: { a, _ in a })
        for i in rows.indices {
            if let bytes = current[rows[i].id] {
                rows[i].bytes = bytes
            } else {
                rows[i].state = .ended
            }
        }
    }

    func terminate(_ id: ProcessIdentity) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        switch ProcessTerminator.terminate(id, force: row.state == .unresponsive) {
        case .gone: setState(.ended, for: id)
        case .denied: setState(.denied, for: id)
        case .sent:
            setState(.quitting, for: id)
            DispatchQueue.main.asyncAfter(deadline: .now() + graceSeconds) { [weak self] in
                self?.setState(ProcessLister.isAlive(id) ? .unresponsive : .ended, for: id)
            }
        }
    }

    private func setState(_ state: RowState, for id: ProcessIdentity) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].state = state
    }
}

/// 内存告警窗口：浮在所有窗口和桌面空间之上，不抢键盘焦点，不会自动消失。
/// 不用系统通知：横幅几秒就没，经 osascript 发出的还记在「脚本编辑器」名下，也不能带按钮。
final class MemoryAlertPanelController {
    private let model = MemoryAlertModel()
    private var panel: NSPanel?

    func show(_ alert: MemoryAlert) {
        model.load(alert)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let content = panel.contentView {
            content.layoutSubtreeIfNeeded()
            panel.setContentSize(content.fittingSize)
        }
        // 已经开着就留在用户拖到的位置。
        if !panel.isVisible, let area = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - 16))
        }
        panel.orderFrontRegardless()
        NSSound(named: "Sosumi")?.play()
    }

    func refresh(_ processes: [MemProcess]) {
        guard panel?.isVisible == true else { return }
        model.refresh(processes)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.title = "NetSpeed"
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentView = FirstMouseHostingView(rootView: MemoryAlertView(model: model) { [weak panel] in
            panel?.close()
        })
        return panel
    }
}

/// 面板平时不是 key window，默认第一下点击只会激活它；这里让按钮一点就生效。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct MemoryAlertView: View {
    @ObservedObject var model: MemoryAlertModel
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title).font(.headline)
                    Text(model.message).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ForEach(model.rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Text(verbatim: "PID \(row.id.pid) · \(MemoryMonitor.formatBytes(row.bytes))")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    action(for: row)
                }
                .frame(height: 34)
            }
            Divider()
            HStack {
                Text(model.time, style: .time).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.alertDismiss, action: onDismiss)
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    @ViewBuilder
    private func action(for row: MemoryAlertModel.Row) -> some View {
        switch row.state {
        case .running: Button(L10n.alertQuitProcess) { model.terminate(row.id) }
        case .unresponsive: Button(L10n.alertForceQuit, role: .destructive) { model.terminate(row.id) }
        case .quitting: Text(L10n.alertQuitting).foregroundStyle(.secondary)
        case .ended: Text(L10n.alertEnded).foregroundStyle(.secondary)
        case .denied: Text(L10n.alertDenied).foregroundStyle(.red)
        }
    }
}
