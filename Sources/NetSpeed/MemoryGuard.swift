import Foundation

/// 内核给出的内存压力等级（sysctl `kern.memorystatus_vm_pressure_level` 的原值）。
enum MemoryPressureLevel: Int {
    case normal = 1
    case warning = 2
    case critical = 4
}

/// 内存告警的判定状态机。纯逻辑，不读系统、不发通知，便于单测。
///
/// 触发条件：swap 已用量 ≥ 阈值，或内核压力到 critical，并且连续 `sustainedSamples` 次采样都成立。
///
/// swap 用**绝对量**而不是「已用/总量」：macOS 的 swap 文件随用量伸缩，总量会跟着已用量
/// 一起涨落，比例长期贴近 100%，没有判别力。
///
/// 和 CPU 告警不同，swap 吃满是能持续好几天的状态：
/// - 首次越线并持续够久 → 告警一次；
/// - 一直没解除 → 每隔 `remindInterval` 再提醒一次（只响一次会被忘掉，照搬 CPU 的 5 分钟冷却又太吵）；
/// - 回落到阈值的 `clearRatio` 以下才算解除，避免在阈值附近来回抖动时反复告警。
struct MemoryAlertPolicy {
    enum Trigger: Equatable {
        case swap
        case pressure
    }

    var swapThresholdBytes: UInt64
    var sustainedSamples: Int
    var remindInterval: TimeInterval
    var clearRatio: Double

    private(set) var overCount = 0
    private(set) var isAlerting = false
    private var lastAlert: Date?

    init(swapThresholdBytes: UInt64, sustainedSamples: Int = 6,
         remindInterval: TimeInterval = 30 * 60, clearRatio: Double = 0.8) {
        self.swapThresholdBytes = swapThresholdBytes
        self.sustainedSamples = max(1, sustainedSamples)
        self.remindInterval = remindInterval
        self.clearRatio = clearRatio
    }

    /// 喂入一次采样。返回非 nil 表示这次该发通知。
    mutating func evaluate(swapUsed: UInt64, pressure: MemoryPressureLevel, now: Date) -> Trigger? {
        let swapOver = swapUsed >= swapThresholdBytes
        let pressureOver = pressure == .critical

        guard swapOver || pressureOver else {
            overCount = 0
            let clearBelow = UInt64(Double(swapThresholdBytes) * clearRatio)
            if swapUsed < clearBelow { isAlerting = false }
            return nil
        }

        overCount += 1
        guard overCount >= sustainedSamples else { return nil }

        if isAlerting, let last = lastAlert, now.timeIntervalSince(last) < remindInterval {
            return nil
        }
        isAlerting = true
        lastAlert = now
        return swapOver ? .swap : .pressure
    }
}

/// 每 10 秒读一次 swap 和内核压力，越线时发通知并点名占用大户。
///
/// 自己读 swap，不依赖 `MemoryMonitor.info`：后者只在菜单打开时刷新，平时是旧值。
final class MemoryGuard {
    /// 采样间隔 10 秒 × 6 = 持续 60 秒才告警，滤掉编译、解压这类短时尖峰。
    static let sustainedSamples = 6
    private static let topGroups = 3

    private let prefs: Preferences
    private let notifier: NotificationHelper
    private var policy: MemoryAlertPolicy
    /// 全进程扫描和 osascript 都放这条队列：告警恰好发生在机器换页抖动的时候，
    /// 在主线程同步做会把菜单栏卡住。lister 也只在这条队列上用（它不是线程安全的）。
    private let workQueue = DispatchQueue(label: "netspeed.memory-guard", qos: .utility)
    private let lister = ProcessLister()

    /// 告警文本回调，主线程调用。用来写进菜单的「最近告警」。
    var onAlert: ((String) -> Void)?

    init(prefs: Preferences = .shared, notifier: NotificationHelper = NotificationHelper()) {
        self.prefs = prefs
        self.notifier = notifier
        self.policy = MemoryAlertPolicy(swapThresholdBytes: prefs.swapAlertBytes,
                                        sustainedSamples: Self.sustainedSamples)
    }

    /// 主线程调用。
    func check() {
        // 阈值每次现读，设置窗口改了即时生效。
        policy.swapThresholdBytes = prefs.swapAlertBytes
        let swapUsed = MemoryMonitor.readSwapUsage().used
        let pressure = MemoryMonitor.readPressureLevel()
        guard let trigger = policy.evaluate(swapUsed: swapUsed, pressure: pressure, now: Date()) else { return }

        workQueue.async { [weak self] in
            guard let self else { return }
            // 只在真要发通知时才做全进程扫描。
            let groups = self.lister.topFootprintGroups(limit: Self.topGroups)
            let swapStr = MemoryMonitor.formatBytes(swapUsed)
            let hogs = groups.map(L10n.memoryGroup).joined(separator: L10n.listSeparator)
            let title = trigger == .swap ? L10n.swapAlertTitle(swapStr) : L10n.pressureAlertTitle
            let message = hogs.isEmpty ? L10n.swapAlertNoHogs(swapStr) : L10n.swapAlertMessage(hogs)
            DispatchQueue.main.async { self.onAlert?("\(title) · \(hogs)") }
            self.notifier.send(title: title, message: message)
        }
    }
}
