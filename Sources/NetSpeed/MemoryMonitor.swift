import Foundation
import Darwin

struct MemoryInfo {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var free: UInt64 = 0
    var appMemory: UInt64 = 0    // active + inactive
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    /// 内核判定的压力等级，和上面按占用百分比估的 `pressure` 不是一回事。
    var pressureLevel: MemoryPressureLevel = .normal

    var usagePercent: Double {
        total > 0 ? Double(used) / Double(total) * 100 : 0
    }

    var pressure: String {
        let pct = usagePercent
        if pct < 70 { return "Normal" }
        if pct < 85 { return "Warning" }
        return "Critical"
    }
}

/// 同名进程合并后的内存占用（footprint 口径）。
struct MemGroup: Equatable {
    let name: String
    let count: Int
    let bytes: UInt64
}

/// PID 会被系统复用，单凭 PID 可能杀错进程；加上启动时刻才能唯一确定一个进程。
struct ProcessIdentity: Hashable {
    let pid: Int
    let startTime: UInt64  // mach absolute time
}

struct MemProcess: Equatable {
    let identity: ProcessIdentity
    var pid: Int { identity.pid }
    let name: String
    let mem: UInt64  // phys_footprint in bytes（含压缩和换出的部分）
}

class MemoryMonitor {
    var info = MemoryInfo()
    var topProcesses: [MemProcess] = []
    private let lister = ProcessLister()

    func update() {
        info = readMemoryInfo()
        topProcesses = lister.topMemoryProcesses(limit: 5)
    }

    private func readMemoryInfo() -> MemoryInfo {
        var info = MemoryInfo()

        // Total RAM
        var size = MemoryLayout<UInt64>.size
        var totalMem: UInt64 = 0
        sysctlbyname("hw.memsize", &totalMem, &size, nil, 0)
        info.total = totalMem

        // VM statistics
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return info }

        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(vmStats.active_count) * pageSize
        let inactive = UInt64(vmStats.inactive_count) * pageSize
        let wired = UInt64(vmStats.wire_count) * pageSize
        let compressed = UInt64(vmStats.compressor_page_count) * pageSize
        let free = UInt64(vmStats.free_count) * pageSize

        info.appMemory = active + inactive
        info.wired = wired
        info.compressed = compressed
        info.free = free
        info.used = active + wired + compressed
        let swap = Self.readSwapUsage()
        info.swapUsed = swap.used
        info.swapTotal = swap.total
        info.pressureLevel = Self.readPressureLevel()
        return info
    }

    /// swap 已用/总量（sysctl `vm.swapusage`）。读失败返回 0。
    static func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (usage.xsu_used, usage.xsu_total)
    }

    /// 内核内存压力等级。读失败或遇到未知值按 normal 处理（宁可不报也不误报）。
    static func readPressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressureLevel(rawValue: Int(level)) ?? .normal
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b < 1024 * 1024 {
            return String(format: "%.1f KB", b / 1024)
        } else if b < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", b / 1024 / 1024)
        } else {
            return String(format: "%.2f GB", b / 1024 / 1024 / 1024)
        }
    }
}
