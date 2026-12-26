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

/// 单个进程的 footprint 达到物理内存大小就告警，一次采样即触发：这种进程必然在拖着
/// 整机换页，等 swap 涨过阈值再报就晚了。纯逻辑，便于单测。
struct ProcessMemoryPolicy {
    var limitBytes: UInt64
    var remindInterval: TimeInterval = 30 * 60
    private var lastAlert: [ProcessIdentity: Date] = [:]

    init(limitBytes: UInt64) { self.limitBytes = limitBytes }

    /// 喂入一次全量扫描，返回这次该告警的进程。同一进程每 `remindInterval` 最多报一次。
    mutating func evaluate(_ processes: [MemProcess], now: Date) -> [MemProcess] {
        let alive = Set(processes.map(\.identity))
        lastAlert = lastAlert.filter { alive.contains($0.key) }
        let due = processes.filter { p in
            guard p.mem >= limitBytes else { return false }
            guard let last = lastAlert[p.identity] else { return true }
            return now.timeIntervalSince(last) >= remindInterval
        }
        for p in due { lastAlert[p.identity] = now }
        return due
    }
}

struct MemoryAlert {
    let title: String
    let message: String
    /// 占用最多的几个进程，按占用降序。
    let processes: [MemProcess]
}

/// 每 10 秒读一次 swap、内核压力和各进程占用，越线时回调。
///
/// 自己读 swap，不依赖 `MemoryMonitor.info`：后者只在菜单打开时刷新，平时是旧值。
final class MemoryGuard {
    /// 采样间隔 10 秒 × 6 = 持续 60 秒才告警，滤掉编译、解压这类短时尖峰。
    static let sustainedSamples = 6
    private static let topCount = 3

    private let prefs: Preferences
    /// 两个 policy 和 lister 只在 workQueue 上用。
    private var policy: MemoryAlertPolicy
    private var processPolicy: ProcessMemoryPolicy
    private let lister = ProcessLister()
    /// 告警恰好发生在机器换页抖动的时候，全进程扫描放主线程会把菜单栏卡住。
    private let workQueue = DispatchQueue(label: "netspeed.memory-guard", qos: .utility)
    /// 仅主线程读写。上一轮没跑完就跳过，免得抖动时越积越多。
    private var checking = false

    /// 该告警时回调，主线程调用。
    var onAlert: ((MemoryAlert) -> Void)?
    /// 每轮扫描结果，主线程调用。告警窗口据此更新占用数字。
    var onScan: (([MemProcess]) -> Void)?

    init(prefs: Preferences = .shared,
         processLimitBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.prefs = prefs
        self.policy = MemoryAlertPolicy(swapThresholdBytes: prefs.swapAlertBytes,
                                        sustainedSamples: Self.sustainedSamples)
        self.processPolicy = ProcessMemoryPolicy(limitBytes: processLimitBytes)
    }

    /// 主线程调用。
    func check() {
        guard !checking else { return }
        checking = true
        workQueue.async { [weak self] in
            guard let self else { return }
            let processes = self.lister.memoryProcesses()
            let alert = self.evaluate(processes, now: Date())
            DispatchQueue.main.async {
                self.checking = false
                self.onScan?(processes)
                if let alert { self.onAlert?(alert) }
            }
        }
    }

    private func evaluate(_ processes: [MemProcess], now: Date) -> MemoryAlert? {
        // 阈值每次现读，设置窗口改了即时生效。
        policy.swapThresholdBytes = prefs.swapAlertBytes
        let swapUsed = MemoryMonitor.readSwapUsage().used
        let trigger = policy.evaluate(swapUsed: swapUsed, pressure: MemoryMonitor.readPressureLevel(), now: now)
        // 两个 policy 每轮都要喂；同时触发时报更具体的那个：点名进程。
        let oversized = processPolicy.evaluate(processes, now: now)
        let swapStr = MemoryMonitor.formatBytes(swapUsed)
        let top = Array(processes.prefix(Self.topCount))

        if let worst = oversized.first {
            return MemoryAlert(
                title: L10n.processAlertTitle(worst.name, MemoryMonitor.formatBytes(worst.mem)),
                message: L10n.processAlertMessage(MemoryMonitor.formatBytes(processPolicy.limitBytes), swap: swapStr),
                processes: top)
        }
        guard let trigger else { return nil }
        let hogs = ProcessLister.groupByName(processes.map { ($0.name, $0.mem) }, limit: Self.topCount)
            .map(L10n.memoryGroup).joined(separator: L10n.listSeparator)
        return MemoryAlert(
            title: trigger == .swap ? L10n.swapAlertTitle(swapStr) : L10n.pressureAlertTitle,
            message: hogs.isEmpty ? L10n.swapAlertNoHogs(swapStr) : L10n.swapAlertMessage(hogs),
            processes: top)
    }
}
