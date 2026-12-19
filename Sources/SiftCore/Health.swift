import Darwin
import Foundation

/// Usage values are fractions in 0...1. Missing readings stay nil so they
/// can't be mistaken for an idle CPU or an empty disk.
public struct HealthSnapshot: Sendable {
    public let cpuUsage: Double?
    public let memoryUsed: Int64?
    public let memoryTotal: Int64
    public let diskAvailable: Int64?
    public let diskTotal: Int64?
    public let thermalState: ProcessInfo.ThermalState
    public let uptime: TimeInterval

    public init(
        cpuUsage: Double?, memoryUsed: Int64?, memoryTotal: Int64,
        diskAvailable: Int64?, diskTotal: Int64?,
        thermalState: ProcessInfo.ThermalState, uptime: TimeInterval
    ) {
        self.cpuUsage = cpuUsage
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.diskAvailable = diskAvailable
        self.diskTotal = diskTotal
        self.thermalState = thermalState
        self.uptime = uptime
    }

    public var memoryUsage: Double? {
        guard let memoryUsed, memoryTotal > 0, (0...memoryTotal).contains(memoryUsed) else { return nil }
        return Double(memoryUsed) / Double(memoryTotal)
    }

    public var diskUsage: Double? {
        guard let diskAvailable, let diskTotal, diskTotal > 0,
              (0...diskTotal).contains(diskAvailable) else { return nil }
        return Double(diskTotal - diskAvailable) / Double(diskTotal)
    }

    public var thermalLabel: String {
        switch thermalState {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    /// Practical prompts for a single reading. RAM usage alone doesn't
    /// indicate memory pressure, and short CPU spikes are normal.
    public var advice: [String] {
        var hints: [String] = []
        if thermalState == .serious || thermalState == .critical {
            hints.append("Pause demanding tasks and allow your Mac to cool.")
        }
        if let diskAvailable, let diskTotal, diskUsage != nil,
           diskAvailable < min(20_000_000_000, diskTotal / 10) {
            hints.append("Storage is low. Review large files and unused apps.")
        }
        if let cpuUsage, cpuUsage >= 0.90 {
            hints.append("If CPU use stays high, check the CPU tab in Activity Monitor.")
        }
        if let memoryUsage, memoryUsage >= 0.90 {
            hints.append("If apps feel slow, check Memory Pressure in Activity Monitor.")
        }
        return hints
    }
}

public enum HealthMonitor {
    public static func sample() async -> HealthSnapshot {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let start = cpuTicks(host)
        try? await Task.sleep(for: .milliseconds(450))
        let usage = start.flatMap { initial in
            Task.isCancelled ? nil : cpuTicks(host)?.usage(since: initial)
        }

        let process = ProcessInfo.processInfo
        let ram = Int64(process.physicalMemory)
        let volume = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(
            forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        )
        return HealthSnapshot(
            cpuUsage: usage,
            memoryUsed: memoryUsed(host, total: ram),
            memoryTotal: ram,
            diskAvailable: volume?.volumeAvailableCapacity.map { Int64($0) },
            diskTotal: volume?.volumeTotalCapacity.map { Int64($0) },
            thermalState: process.thermalState,
            uptime: process.systemUptime
        )
    }

    struct Ticks {
        let user, system, idle, nice: UInt32

        func usage(since start: Ticks) -> Double? {
            // The kernel's cumulative 32-bit counters can wrap independently.
            let busy = UInt64(user &- start.user) + UInt64(system &- start.system) + UInt64(nice &- start.nice)
            let total = busy + UInt64(idle &- start.idle)
            guard total > 0 else { return nil }
            return Double(busy) / Double(total)
        }
    }

    private static func cpuTicks(_ host: host_t) -> Ticks? {
        var info = host_cpu_load_info_data_t()
        let words = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == words else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return Ticks(user: user, system: system, idle: idle, nice: nice)
    }

    private static func memoryUsed(_ host: host_t, total: Int64) -> Int64? {
        var stats = vm_statistics64_data_t()
        let words = MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        // Older kernels can return fewer fields than the build SDK declares.
        // Only the fields preceding swapped_count (revision 1) are needed.
        guard result == KERN_SUCCESS,
              let requiredBytes = MemoryLayout<vm_statistics64_data_t>.offset(of: \.swapped_count),
              Int(count) * MemoryLayout<integer_t>.size >= requiredBytes,
              host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        return estimatedRAM(stats, pageSize: Int64(pageSize), total: total)
    }

    static func estimatedRAM(_ stats: vm_statistics64_data_t, pageSize: Int64, total: Int64) -> Int64 {
        // Estimate resident use without counting the file cache or the
        // uncompressed size of pages in the compressor.
        let appPages = max(0, Int64(stats.internal_page_count) - Int64(stats.purgeable_count))
        let pages = appPages + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        return min(total, pages * pageSize)
    }
}
