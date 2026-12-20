import Darwin
import Foundation

/// One row of the system's process table: enough to build the session trees
/// and to tell a reused pid from the process that had it before.
public struct ProcessEntry: Equatable, Sendable {
    public let pid: Int32
    public let ppid: Int32
    /// When the process started, in seconds since 1970.
    public let startedAt: TimeInterval
    /// The name of the program it runs: the kernel's short name (`p_comm`),
    /// read in full from the program's path when that stops at 16 characters.
    public let name: String
    /// The user the process runs as.
    public let uid: uid_t
    /// Exited, but its parent has not collected it yet: it holds no memory
    /// and runs nothing.
    public let isZombie: Bool

    public init(
        pid: Int32, ppid: Int32, startedAt: TimeInterval, name: String = "", uid: uid_t = getuid(),
        isZombie: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.startedAt = startedAt
        self.name = name
        self.uid = uid
        self.isZombie = isZombie
    }
}

/// The processes of one name inside a session's tree, e.g. 21 "Chrome
/// Helper" processes, with their CPU and memory added up.
public struct ProcessGroup: Codable, Equatable, Sendable {
    public let name: String
    public let count: Int
    /// Average CPU over the sampling interval, 100 is one core; nil on the
    /// first sample.
    public let cpuPct: Double?
    public let memoryMb: Int

    public init(name: String, count: Int, cpuPct: Double?, memoryMb: Int) {
        self.name = name
        self.count = count
        self.cpuPct = cpuPct
        self.memoryMb = memoryMb
    }
}

/// What the kernel counts for one process.
public struct ProcessCounters: Equatable, Sendable {
    /// User plus system CPU time since the process started, in nanoseconds.
    public var cpuNs: UInt64
    /// `phys_footprint`: the memory Activity Monitor shows as "Memory".
    public var footprintBytes: UInt64
    /// GPU time since the process opened the GPU, in nanoseconds; 0 for a
    /// process that never did, nil when the GPU was not read.
    public var gpuNs: UInt64?
    /// The part of `cpuNs` spent on performance cores, in nanoseconds; nil
    /// when the kernel did not report it.
    public var pCoreNs: UInt64?

    public init(cpuNs: UInt64, footprintBytes: UInt64, gpuNs: UInt64? = nil, pCoreNs: UInt64? = nil) {
        self.cpuNs = cpuNs
        self.footprintBytes = footprintBytes
        self.gpuNs = gpuNs
        self.pCoreNs = pCoreNs
    }
}

/// A session's process and every descendant, measured together: MCP servers,
/// Bash tool commands and the browsers a test run starts are its cost too.
public struct TreeUsage: Equatable, Sendable {
    /// Average CPU over the interval since the last sample; 100 is one core.
    /// Nil on the first sample, when there is no interval yet.
    public let cpuPct: Double?
    public let memoryMb: Int
    /// GPU time over the same interval as a share of it; 100 is the GPU busy
    /// throughout. Nil on the first sample, and when the GPU was not read.
    public let gpuPct: Double?
    /// This session's process runs inside another session's tree (a `claude`
    /// started from a tool command): the outer tree already holds its usage.
    public let insideAnotherSession: Bool
    /// The part of `cpuPct` that ran on performance cores, on the same scale;
    /// the rest ran on efficiency cores. Nil when any process of the tree had
    /// no performance-core time this interval, so the split is never partial.
    public let pCorePct: Double?
    /// The tree's processes grouped by name: most CPU first, then most memory.
    public let processes: [ProcessGroup]

    public init(
        cpuPct: Double?,
        memoryMb: Int,
        gpuPct: Double? = nil,
        insideAnotherSession: Bool = false,
        pCorePct: Double? = nil,
        processes: [ProcessGroup] = []
    ) {
        self.processes = processes
        self.cpuPct = cpuPct
        self.memoryMb = memoryMb
        self.gpuPct = gpuPct
        self.insideAnotherSession = insideAnotherSession
        self.pCorePct = pCorePct
    }
}

/// Measures session process trees straight from the kernel, replacing the
/// collector's `ps` figures. `ps` reports resident size, which counts every
/// shared page once per process and leaves out compressed memory — off from
/// Activity Monitor by up to half in either direction — and a smoothed
/// `%cpu` that runs high on a loaded machine. Here memory is
/// `phys_footprint`, and CPU is the difference of the cumulative CPU time
/// between two samples: the exact average over that interval.
public struct ProcessUsageSampler: Sendable {
    private struct Seen: Sendable {
        let startedAt: TimeInterval
        let cpuNs: UInt64
        let gpuNs: UInt64?
        let pCoreNs: UInt64?
    }

    private var previous: [Int32: Seen] = [:]
    private var previousAt: Date?

    public init() {}

    /// Usage of each root's tree, keyed by root pid. A root that is not in
    /// `table` (the process has exited) gets no entry.
    public mutating func sample(
        roots: [Int32],
        table: [ProcessEntry],
        at now: Date,
        counters: (Int32) -> ProcessCounters?
    ) -> [Int32: TreeUsage] {
        let entries = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [Int32: [Int32]] = [:]
        for entry in table where entry.ppid != entry.pid {
            children[entry.ppid, default: []].append(entry.pid)
        }

        let windowStart = previousAt
        let seconds = windowStart.map { now.timeIntervalSince($0) } ?? 0
        var seen: [Int32: Seen] = [:]
        var usage: [Int32: TreeUsage] = [:]
        let rootSet = Set(roots)

        for root in roots where entries[root] != nil {
            var cpuNs: UInt64 = 0
            var pCoreNs: UInt64 = 0
            var pCoreKnown = true
            var gpuNs: UInt64 = 0
            var gpuKnown = false
            var footprint: UInt64 = 0
            var groups: [String: (count: Int, cpuNs: UInt64, footprint: UInt64)] = [:]
            var stack = [root]
            var visited: Set<Int32> = []
            while let pid = stack.popLast() {
                guard visited.insert(pid).inserted, let entry = entries[pid] else { continue }
                stack.append(contentsOf: children[pid] ?? [])
                guard let current = counters(pid) else { continue }
                footprint += current.footprintBytes
                groups[entry.name, default: (0, 0, 0)].count += 1
                groups[entry.name, default: (0, 0, 0)].footprint += current.footprintBytes
                seen[pid] = Seen(
                    startedAt: entry.startedAt,
                    cpuNs: current.cpuNs,
                    gpuNs: current.gpuNs,
                    pCoreNs: current.pCoreNs
                )
                guard let windowStart else { continue }
                let before = previous[pid]
                let cpuUsed = Self.timeInWindow(
                    current: current.cpuNs,
                    startedAt: entry.startedAt,
                    previous: before.map { ($0.startedAt, $0.cpuNs) },
                    windowStart: windowStart.timeIntervalSince1970
                )
                cpuNs += cpuUsed ?? 0
                groups[entry.name, default: (0, 0, 0)].cpuNs += cpuUsed ?? 0
                // Its CPU counted, so its performance-core part must be known
                // too, now and last time; otherwise the split is left out.
                if cpuUsed != nil {
                    if let currentP = current.pCoreNs, before == nil || before?.pCoreNs != nil,
                       let used = Self.timeInWindow(
                           current: currentP,
                           startedAt: entry.startedAt,
                           previous: before.flatMap { seen in seen.pCoreNs.map { (seen.startedAt, $0) } },
                           windowStart: windowStart.timeIntervalSince1970
                       ) {
                        pCoreNs += used
                    } else {
                        pCoreKnown = false
                    }
                }
                // Seen last time without its GPU read (the GPU box was just
                // checked): unknown for this interval, like a process the last
                // sample did not see. Its whole GPU time would be a spike.
                if let currentGpu = current.gpuNs, before?.gpuNs != nil || before == nil,
                   let used = Self.timeInWindow(
                       current: currentGpu,
                       startedAt: entry.startedAt,
                       previous: before.flatMap { seen in seen.gpuNs.map { (seen.startedAt, $0) } },
                       windowStart: windowStart.timeIntervalSince1970
                   ) {
                    gpuNs += used
                    gpuKnown = true
                }
            }
            let cpuPct = seconds > 0 ? Self.percent(cpuNs, of: seconds) : nil
            let gpuPct = seconds > 0 && gpuKnown ? Self.percent(gpuNs, of: seconds) : nil
            let pCorePct = seconds > 0 && pCoreKnown ? Self.percent(min(pCoreNs, cpuNs), of: seconds) : nil
            usage[root] = TreeUsage(
                cpuPct: cpuPct,
                memoryMb: Int((Double(footprint) / 1_048_576).rounded()),
                gpuPct: gpuPct,
                insideAnotherSession: Self.hasAncestor(of: root, in: rootSet, entries: entries),
                pCorePct: pCorePct,
                processes: Self.sorted(groups, seconds: seconds)
            )
        }

        previous = seen
        previousAt = now
        return usage
    }

    /// The groups as the session window lists them: most CPU first, then
    /// most memory, then by name.
    private static func sorted(
        _ groups: [String: (count: Int, cpuNs: UInt64, footprint: UInt64)],
        seconds: TimeInterval
    ) -> [ProcessGroup] {
        groups.map { name, group in
            ProcessGroup(
                name: name,
                count: group.count,
                cpuPct: seconds > 0 ? percent(group.cpuNs, of: seconds) : nil,
                memoryMb: Int((Double(group.footprint) / 1_048_576).rounded())
            )
        }
        .sorted { a, b in
            if (a.cpuPct ?? 0) != (b.cpuPct ?? 0) { return (a.cpuPct ?? 0) > (b.cpuPct ?? 0) }
            if a.memoryMb != b.memoryMb { return a.memoryMb > b.memoryMb }
            return a.name < b.name
        }
    }

    /// Whether a parent, grandparent… of `pid` is one of `roots`.
    private static func hasAncestor(of pid: Int32, in roots: Set<Int32>, entries: [Int32: ProcessEntry]) -> Bool {
        var current = entries[pid]?.ppid
        var steps = 0
        while let ancestor = current, ancestor > 1, steps < entries.count {
            if roots.contains(ancestor) { return true }
            current = entries[ancestor]?.ppid
            steps += 1
        }
        return false
    }

    /// Nanoseconds of work over an interval, in percent with one decimal.
    private static func percent(_ ns: UInt64, of seconds: TimeInterval) -> Double {
        (Double(ns) / 1e9 / seconds * 1_000).rounded() / 10
    }

    /// The CPU (or GPU) time one process used inside the sampling window, in ns.
    ///
    /// - current: its cumulative CPU time now.
    /// - startedAt: when this process started (seconds since 1970).
    /// - previous: what the last sample saw under the same pid — its start
    ///   time and cumulative CPU then — or nil if the last sample did not see it.
    /// - windowStart: when the last sample was taken (seconds since 1970).
    ///
    /// Nil adds nothing to the tree's total: a process whose share of the
    /// window is unknown (it ran before the window but the last sample did
    /// not see it — unreadable then, or it just moved into this tree) is left
    /// out for one interval and counted exactly from the next. Counting its
    /// whole lifetime instead would put hours of an MCP server's CPU into one
    /// second: a spike of thousands of percent that would also restart the
    /// auto-release idle clock.
    static func timeInWindow(
        current: UInt64,
        startedAt: TimeInterval,
        previous: (startedAt: TimeInterval, cpuNs: UInt64)?,
        windowStart: TimeInterval
    ) -> UInt64? {
        // The same process as last time; a pid reused by a newer one has a later start.
        if let previous, previous.startedAt == startedAt {
            let (delta, wentBackwards) = current.subtractingReportingOverflow(previous.cpuNs)
            return wentBackwards ? nil : delta
        }
        // Born inside the window: all of its CPU time was spent in it.
        if startedAt >= windowStart { return current }
        return nil
    }
}

/// Reads the process table and per-process counters from the kernel.
public enum SystemProcesses {
    /// Every process on the machine, from one `sysctl` call.
    public static func table() -> [ProcessEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // Room for processes started between the two calls.
        size += size / 8
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, UInt32(mib.count), &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride).map { proc in
            let start = proc.kp_proc.p_un.__p_starttime
            let short = withUnsafeBytes(of: proc.kp_proc.p_comm) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            let name = short.utf8.count >= Int(MAXCOMLEN) ? fullName(pid: proc.kp_proc.p_pid, short: short) : short
            return ProcessEntry(
                pid: proc.kp_proc.p_pid,
                ppid: proc.kp_eproc.e_ppid,
                startedAt: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1e6,
                name: name,
                uid: proc.kp_eproc.e_ucred.cr_uid,
                isZombie: proc.kp_proc.p_stat == SZOMB
            )
        }
    }

    /// The whole name of a program whose short name the kernel cut off, from
    /// its path ("Google Chrome He" → "Google Chrome Helper (Renderer)").
    /// The short name when the path is unreadable or names another program.
    static func fullName(pid: Int32, short: String) -> String {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return short }
        let file = (String(cString: path) as NSString).lastPathComponent
        return file.hasPrefix(short) ? file : short
    }

    /// Paths of the files a process has open, or none when it is gone or not
    /// readable (another user's process). About 0.2 ms for a busy process.
    public static func openFiles(pid: Int32) -> [String] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, size)
        guard used > 0 else { return [] }
        return fds.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride).compactMap { fd in
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let read = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard read == Int32(MemoryLayout<vnode_fdinfowithpath>.size) else { return nil }
            return withUnsafeBytes(of: info.pvip.vip_path) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
    }

    /// CPU time and footprint of one process, or nil when it is gone or not
    /// readable (another user's process).
    public static func counters(pid: Int32, gpuNs: UInt64? = nil) -> ProcessCounters? {
        // V6 adds the time on performance cores; V2 is the fallback without it.
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        if result == 0 {
            return ProcessCounters(
                cpuNs: nanoseconds(info.ri_user_time + info.ri_system_time),
                footprintBytes: info.ri_phys_footprint,
                gpuNs: gpuNs,
                pCoreNs: performanceCoreNs(ticks: info.ri_user_ptime + info.ri_system_ptime, coreKinds: coreKinds)
            )
        }
        var old = rusage_info_v2()
        let oldResult = withUnsafeMutablePointer(to: &old) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard oldResult == 0 else { return nil }
        return ProcessCounters(
            cpuNs: nanoseconds(old.ri_user_time + old.ri_system_time),
            footprintBytes: old.ri_phys_footprint,
            gpuNs: gpuNs
        )
    }

    /// The time on performance cores, or nil on a Mac with one kind of core
    /// (Intel): the kernel still fills the field there, and a split into
    /// performance and efficiency cores would be made up.
    static func performanceCoreNs(ticks: UInt64, coreKinds: Int) -> UInt64? {
        coreKinds >= 2 ? nanoseconds(ticks) : nil
    }

    /// How many kinds of core this Mac has: 2 on Apple silicon (performance
    /// and efficiency), 1 on Intel; 1 when the kernel does not say.
    private static let coreKinds: Int = {
        var levels: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.nperflevels", &levels, &size, nil, 0) == 0 ? Int(levels) : 1
    }()

    /// The CPU times are Mach ticks, not nanoseconds: 1:1 on Intel, but
    /// 125/3 ns per tick on Apple silicon.
    private static func nanoseconds(_ ticks: UInt64) -> UInt64 {
        ticks.multipliedReportingOverflow(by: UInt64(timebase.numer)).partialValue / UInt64(timebase.denom)
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()
}

extension LiveSnapshot {
    /// This snapshot with each live session's CPU and memory replaced by
    /// `usage`, keyed by pid. A session with no measurement shows none, rather
    /// than the collector's `ps` figures.
    public func withUsage(_ usage: [Int32: TreeUsage]) -> LiveSnapshot {
        var copy = self
        copy.sessions = sessions.map { session in
            var session = session
            let measured = session.measuredPid.flatMap { usage[$0] }
            session.cpuPct = measured?.cpuPct
            session.rssMb = measured?.memoryMb
            session.gpuPct = measured?.gpuPct
            session.insideAnotherSession = measured?.insideAnotherSession
            session.pCorePct = measured?.pCorePct
            session.processes = measured?.processes
            return session
        }
        return copy
    }
}
