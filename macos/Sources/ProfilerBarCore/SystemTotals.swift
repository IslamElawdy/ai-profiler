import Darwin
import Foundation

/// How hard macOS is working to find memory, as Activity Monitor colors its
/// memory pressure graph: green, yellow, red.
public enum MemoryPressure: Sendable {
    case normal, warning, critical

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    /// A level this version does not know reads as normal.
    public init(level: Int32) {
        switch level {
        case 2: self = .warning
        case 4: self = .critical
        default: self = .normal
        }
    }
}

/// The Mac's memory in use, counted the way Activity Monitor's "Memory Used"
/// is: app memory, wired memory and the compressor's pages. The sum of every
/// process's footprint is not this figure: shared pages count once per
/// process there, and compressed memory is counted differently.
public struct MemoryTotals: Equatable, Sendable {
    public let usedBytes: UInt64
    public let totalBytes: UInt64

    public init(usedBytes: UInt64, totalBytes: UInt64) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }

    /// App memory is the anonymous pages minus those an app marked as
    /// purgeable (caches macOS may drop at any time).
    public static func make(
        pageSize: UInt64,
        internalPages: UInt64,
        purgeablePages: UInt64,
        wiredPages: UInt64,
        compressorPages: UInt64,
        totalBytes: UInt64
    ) -> MemoryTotals {
        let app = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let used = (app + wiredPages + compressorPages) * pageSize
        return MemoryTotals(usedBytes: min(used, totalBytes), totalBytes: totalBytes)
    }

    /// Used as a share of the total, 0…1.
    public var fraction: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }

    /// "9.1 / 16 GB" (1 GB = 1024³ bytes, like the memory figures elsewhere).
    public var text: String {
        let gib = 1_073_741_824.0
        return String(format: "%.1f", Double(usedBytes) / gib) + " / \(Int((Double(totalBytes) / gib).rounded())) GB"
    }
}

/// The host's CPU ticks since boot, summed over every core.
public struct CPUTicks: Equatable, Sendable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// The share of the whole Mac busy between two readings, 0…100 with one
    /// decimal. Nil when no tick passed, or when a counter went backwards
    /// (the kernel's 32-bit counters wrapped): a guess there would be a spike.
    public static func busyPercent(from before: CPUTicks, to after: CPUTicks) -> Double? {
        guard after.user >= before.user, after.system >= before.system,
              after.idle >= before.idle, after.nice >= before.nice
        else { return nil }
        let busy = (after.user - before.user) + (after.system - before.system) + (after.nice - before.nice)
        let total = busy + (after.idle - before.idle)
        guard total > 0 else { return nil }
        return (Double(busy) / Double(total) * 1_000).rounded() / 10
    }
}

/// The last few values of one measurement, oldest first, for a sparkline.
public struct RecentValues: Equatable, Sendable {
    public let capacity: Int
    public private(set) var values: [Double] = []

    public init(capacity: Int) {
        self.capacity = capacity
    }

    public mutating func append(_ value: Double) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
}

/// Reads the totals from the kernel. Readable without admin rights.
public enum SystemTotalsReader {
    /// `mach_host_self()` hands out a new send right on every call.
    private static let host = mach_host_self()

    public static func memory() -> MemoryTotals? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        var total: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &total, &length, nil, 0) == 0 else { return nil }
        return MemoryTotals.make(
            pageSize: UInt64(pageSize),
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            totalBytes: total
        )
    }

    public static func pressure() -> MemoryPressure {
        var level: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 else { return .normal }
        return MemoryPressure(level: level)
    }

    public static func cpuTicks() -> CPUTicks? {
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = load.cpu_ticks
        return CPUTicks(
            user: UInt64(ticks.0),   // CPU_STATE_USER
            system: UInt64(ticks.1), // CPU_STATE_SYSTEM
            idle: UInt64(ticks.2),   // CPU_STATE_IDLE
            nice: UInt64(ticks.3)    // CPU_STATE_NICE
        )
    }
}
