import Darwin
import Foundation

/// Ends a leftover process and everything below it.
public enum ProcessEnd {
    /// SIGTERM to `pid` and its descendants, top first, so a server can shut
    /// its workers down itself; SIGKILL for any still there after `grace`.
    /// Every process is checked by its start time right before each signal,
    /// so a pid that exited and was handed to a new process is never hit.
    /// The processes in `sparing` (live sessions) and everything below them
    /// are left alone. Returns false, and signals nothing, when `pid` no
    /// longer started at `startedAt` or is spared. Blocks for up to `grace`,
    /// so call it off the main thread.
    public static func endTree(pid: Int32, startedAt: TimeInterval, grace: TimeInterval = 5, sparing: Set<Int32> = []) -> Bool {
        let table = SystemProcesses.table()
        guard let root = table.first(where: { $0.pid == pid }), sameStart(root.startedAt, startedAt),
              !sparing.contains(pid)
        else {
            return false
        }
        var children: [Int32: [ProcessEntry]] = [:]
        for entry in table where entry.ppid != entry.pid {
            children[entry.ppid, default: []].append(entry)
        }
        // Top first: breadth-first from the root.
        var tree = [root]
        var seen: Set<Int32> = [root.pid]
        var next = 0
        while next < tree.count {
            for child in children[tree[next].pid] ?? []
            where !sparing.contains(child.pid) && seen.insert(child.pid).inserted
            {
                tree.append(child)
            }
            next += 1
        }

        for entry in tree where isRunning(entry) { kill(entry.pid, SIGTERM) }
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline {
            if !tree.contains(where: isRunning) { return true }
            usleep(100_000)
        }
        for entry in tree where isRunning(entry) { kill(entry.pid, SIGKILL) }
        return true
    }

    /// Whether the process `entry` names is still there: same pid, same
    /// start time, and not a zombie waiting for its parent to reap it.
    private static func isRunning(_ entry: ProcessEntry) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, entry.pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
        let start = info.kp_proc.p_un.__p_starttime
        let startedAt = TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1e6
        return sameStart(startedAt, entry.startedAt) && info.kp_proc.p_stat != SZOMB
    }

    /// Start times come in microseconds; a millisecond covers rounding.
    private static func sameStart(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        abs(a - b) < 0.001
    }
}
