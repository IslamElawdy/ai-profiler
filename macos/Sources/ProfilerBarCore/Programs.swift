import Darwin
import Foundation

/// One program and what all its processes use together: an app with its
/// helpers ("Google Chrome" ×21), or every process of one name outside an
/// app ("node" ×14).
public struct ProgramUsage: Identifiable, Equatable, Sendable {
    /// The app bundle's path, or "name:" and the process name.
    public let id: String
    public let name: String
    /// The outermost app bundle, for its icon; nil outside an app.
    public let bundlePath: String?
    public let count: Int
    /// Average CPU over the sampling interval, 100 is one core; nil on the
    /// first sample.
    public let cpuPct: Double?
    public let memoryMb: Int
    /// GPU time over the interval as a share of it; nil on the first sample
    /// and when the GPU was not read.
    public let gpuPct: Double?
    public let isAITool: Bool

    public init(
        id: String, name: String, bundlePath: String?, count: Int,
        cpuPct: Double?, memoryMb: Int, gpuPct: Double?, isAITool: Bool
    ) {
        self.id = id
        self.name = name
        self.bundlePath = bundlePath
        self.count = count
        self.cpuPct = cpuPct
        self.memoryMb = memoryMb
        self.gpuPct = gpuPct
        self.isAITool = isAITool
    }
}

/// Every program this app can measure, plus how many processes it could
/// not: other users' processes (system services) without admin rights.
public struct ProgramList: Equatable, Sendable {
    /// Most memory first, then by name.
    public let programs: [ProgramUsage]
    public let unreadable: Int

    public init(programs: [ProgramUsage], unreadable: Int) {
        self.programs = programs
        self.unreadable = unreadable
    }

    /// The programs whose name contains `query`, ignoring case; all of
    /// them for an empty query.
    public func filtered(_ query: String) -> [ProgramUsage] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return programs }
        return programs.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// What an empty list says when the filter matched nothing; nil while
    /// there is no filter or something matches.
    public func noMatchText(for query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, filtered(trimmed).isEmpty else { return nil }
        return "No programs match “\(trimmed)”"
    }
}

public enum ProgramGrouping {
    /// Which program a process belongs to: the outermost `.app` in its
    /// executable's path, so Chrome's helper apps nested inside Chrome count
    /// as Chrome; outside an app, its process name.
    public static func program(path: String?, name: String) -> (id: String, name: String, bundlePath: String?) {
        if let path, let range = path.range(of: ".app/") {
            let bundle = String(path[..<range.lowerBound]) + ".app"
            let appName = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            if !appName.isEmpty { return (bundle, appName, bundle) }
        }
        return ("name:" + name, name, nil)
    }

    /// The AI tools this app follows: the Claude and ChatGPT apps, Claude
    /// Code's `claude` and Codex's `codex`.
    public static func isAITool(_ name: String) -> Bool {
        // CodexCLI: the Codex app server's bundle (~/.codex, and inside ChatGPT).
        ["claude", "codex", "codexcli", "chatgpt"].contains(name.lowercased())
    }
}

/// Measures every process on each call and groups them into programs. CPU
/// and GPU are the time each process used since the previous call, so the
/// first call has memory only.
public struct ProgramSampler: Sendable {
    private struct Seen: Sendable {
        let startedAt: TimeInterval
        let cpuNs: UInt64
        let gpuNs: UInt64?
    }

    private struct Group {
        var program: (id: String, name: String, bundlePath: String?)
        var count = 0
        var footprint: UInt64 = 0
        var cpuNs: UInt64 = 0
        var gpuNs: UInt64 = 0
        var gpuKnown = false
    }

    private var previous: [Int32: Seen] = [:]
    private var previousAt: Date?
    /// The path each process is grouped by, kept while the same process
    /// holds the pid: it never changes, and reading 300 every 2 seconds would.
    private var paths: [Int32: (startedAt: TimeInterval, path: String?)] = [:]

    public init() {}

    /// - responsible: the process macOS holds responsible for a process,
    ///   as Activity Monitor groups them: for a system service such as
    ///   Safari's web pages (`com.apple.WebKit.WebContent`), the app that
    ///   started it.
    public mutating func sample(
        table: [ProcessEntry],
        at now: Date,
        counters: (Int32) -> ProcessCounters?,
        path: (Int32) -> String?,
        responsible: (Int32) -> Int32? = { _ in nil }
    ) -> ProgramList {
        let windowStart = previousAt.map(\.timeIntervalSince1970)
        let seconds = previousAt.map { now.timeIntervalSince($0) } ?? 0
        var seen: [Int32: Seen] = [:]
        var knownPaths: [Int32: (startedAt: TimeInterval, path: String?)] = [:]
        var groups: [String: Group] = [:]
        var unreadable = 0

        for entry in table where !entry.isZombie {
            guard let current = counters(entry.pid) else {
                // Another user's process; one of the user's own that is
                // missing here has just exited.
                if entry.uid != getuid() { unreadable += 1 }
                continue
            }
            let cached = paths[entry.pid].flatMap { $0.startedAt == entry.startedAt ? $0 : nil }
            let executable = cached ?? (entry.startedAt, Self.groupingPath(pid: entry.pid, path: path, responsible: responsible))
            // xpcproxy is what a system service runs as for the moment
            // before it becomes itself: never kept, or the service would stay
            // grouped under that name until it exits.
            if executable.path != Self.serviceLauncher { knownPaths[entry.pid] = executable }
            let program = ProgramGrouping.program(path: executable.path, name: entry.name)

            var group = groups[program.id] ?? Group(program: program)
            group.count += 1
            group.footprint += current.footprintBytes
            // GPU time that went backwards is a failed read (the process was
            // missing from the GPU walk): unknown this interval, and the last
            // good figure stays the baseline, or the next read would count
            // the process's whole GPU time as this interval's.
            let before = previous[entry.pid]
            let failedGPURead = before.map { seen in
                seen.startedAt == entry.startedAt && (current.gpuNs ?? 0) < (seen.gpuNs ?? 0)
            } ?? false
            seen[entry.pid] = Seen(
                startedAt: entry.startedAt,
                cpuNs: current.cpuNs,
                gpuNs: failedGPURead ? before?.gpuNs : current.gpuNs
            )
            if let windowStart {
                group.cpuNs += ProcessUsageSampler.timeInWindow(
                    current: current.cpuNs,
                    startedAt: entry.startedAt,
                    previous: before.map { ($0.startedAt, $0.cpuNs) },
                    windowStart: windowStart
                ) ?? 0
                // Seen last time without its GPU read: unknown this interval,
                // or its whole GPU time would show as a spike.
                if !failedGPURead, let gpu = current.gpuNs, before == nil || before?.gpuNs != nil,
                   let used = ProcessUsageSampler.timeInWindow(
                       current: gpu,
                       startedAt: entry.startedAt,
                       previous: before.flatMap { seen in seen.gpuNs.map { (seen.startedAt, $0) } },
                       windowStart: windowStart
                   ) {
                    group.gpuNs += used
                    group.gpuKnown = true
                }
            }
            groups[program.id] = group
        }

        previous = seen
        previousAt = now
        paths = knownPaths

        let programs = groups.values.map { group in
            ProgramUsage(
                id: group.program.id,
                name: group.program.name,
                bundlePath: group.program.bundlePath,
                count: group.count,
                cpuPct: seconds > 0 ? Self.percent(group.cpuNs, of: seconds) : nil,
                memoryMb: Int((Double(group.footprint) / 1_048_576).rounded()),
                gpuPct: seconds > 0 && group.gpuKnown ? Self.percent(group.gpuNs, of: seconds) : nil,
                isAITool: ProgramGrouping.isAITool(group.program.name)
            )
        }
        .sorted { a, b in
            a.memoryMb != b.memoryMb ? a.memoryMb > b.memoryMb : a.name < b.name
        }
        return ProgramList(programs: programs, unreadable: unreadable)
    }

    private static let serviceLauncher = "/usr/libexec/xpcproxy"

    /// The executable a process is grouped by: its own, or for a system
    /// service outside any app (a `.xpc` bundle), its responsible app's.
    private static func groupingPath(
        pid: Int32,
        path: (Int32) -> String?,
        responsible: (Int32) -> Int32?
    ) -> String? {
        let own = path(pid)
        guard let own, own.contains(".xpc/"), !own.contains(".app/"),
              let owner = responsible(pid), owner != pid,
              let ownerPath = path(owner), ownerPath.contains(".app/")
        else { return own }
        return ownerPath
    }

    /// Nanoseconds of work over an interval, in percent with one decimal.
    private static func percent(_ ns: UInt64, of seconds: TimeInterval) -> Double {
        (Double(ns) / 1e9 / seconds * 1_000).rounded() / 10
    }
}

extension SystemProcesses {
    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t

    /// `responsibility_get_pid_responsible_for_pid`: not in the SDK's
    /// headers, but what Activity Monitor groups by; nil where it is missing.
    private static let responsibleFunction: ResponsibleFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    /// The process macOS holds responsible for `pid`, or nil when unknown.
    public static func responsiblePid(pid: Int32) -> Int32? {
        guard let responsibleFunction else { return nil }
        let owner = responsibleFunction(pid)
        return owner > 0 ? owner : nil
    }

    /// The executable a process runs, or nil when it is gone.
    public static func path(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}

/// A column of the Programs window, and how it orders the programs.
public enum ProgramColumn: String, CaseIterable, Sendable {
    case name, cpu, memory, gpu

    /// Figures start with the largest first; names from A.
    public var startsDescending: Bool { self != .name }

    /// Ordered by this column. A program without a figure yet goes last
    /// either way, and ties go by name.
    public func sorted(_ programs: [ProgramUsage], descending: Bool) -> [ProgramUsage] {
        programs.sorted { a, b in
            if self == .name {
                let order = a.name.localizedStandardCompare(b.name)
                return order != .orderedSame ? (order == .orderedAscending) != descending : a.id < b.id
            }
            switch (figure(a), figure(b)) {
            case (nil, nil): break
            case (nil, _): return false
            case (_, nil): return true
            case let (x?, y?) where x != y: return descending ? x > y : x < y
            default: break
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private func figure(_ program: ProgramUsage) -> Double? {
        switch self {
        case .name: nil
        case .cpu: program.cpuPct
        case .memory: Double(program.memoryMb)
        case .gpu: program.gpuPct
        }
    }
}
