import Foundation

/// A process an AI session started that kept running after it was cut off
/// from the session's process: a dev server, a headless browser, a test
/// runner left behind when its command or the session ended.
public struct Leftover: Equatable, Sendable, Identifiable {
    public let pid: Int32
    /// When the process started, in seconds since 1970; with `pid` it names
    /// this process and no later one that reuses the number.
    public let startedAt: TimeInterval
    public let name: String
    public let sessionId: String
    public let sessionTitle: String

    public var id: String { "\(pid)-\(startedAt)" }

    /// The name to show: the kernel can report none.
    public var displayName: String { name.isEmpty ? "Process \(pid)" : name }

    public init(pid: Int32, startedAt: TimeInterval, name: String, sessionId: String, sessionTitle: String) {
        self.pid = pid
        self.startedAt = startedAt
        self.name = name
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
    }
}

/// Finds leftovers. Once a process loses its parent, macOS hands it to
/// launchd and nothing links it to the session any more, so the tracker
/// remembers every process it sees below a session's process and reports it
/// once that process has not been among its ancestors for `grace` seconds.
/// It only knows what it saw: nothing from before the app started.
public struct LeftoverTracker: Sendable {
    /// A live session and the process the app measures for it.
    public struct Session: Sendable {
        public let id: String
        public let title: String
        public let root: Int32

        public init(id: String, title: String, root: Int32) {
            self.id = id
            self.title = title
            self.root = root
        }
    }

    private struct Key: Hashable, Sendable {
        let pid: Int32
        let startedAt: TimeInterval
    }

    private struct Origin: Sendable {
        let sessionId: String
        let sessionTitle: String
        let root: Key
        /// When it was first seen cut off from `root`; nil while it is not.
        var cutOffSince: Date?
    }

    private let grace: TimeInterval
    private let ownUid: uid_t
    private var remembered: [Key: Origin] = [:]
    /// Every process seen as a live session's process: never a leftover,
    /// even once the collector loses track of its session.
    private var sessionRoots: Set<Key> = []

    public init(grace: TimeInterval = 60, ownUid: uid_t = getuid()) {
        self.grace = grace
        self.ownUid = ownUid
    }

    /// The leftovers now, oldest process first. A leftover whose parent is
    /// also one is left out: it is part of its parent's tree.
    public mutating func update(table: [ProcessEntry], sessions: [Session], at now: Date) -> [Leftover] {
        let entries = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [Int32: [Int32]] = [:]
        for entry in table where entry.ppid != entry.pid {
            children[entry.ppid, default: []].append(entry.pid)
        }
        let roots = Set(sessions.map(\.root))
        sessionRoots = sessionRoots.filter { entries[$0.pid]?.startedAt == $0.startedAt }
        for session in sessions {
            if let entry = entries[session.root] {
                sessionRoots.insert(Key(pid: session.root, startedAt: entry.startedAt))
            }
        }

        // The parents, grandparents… of live sessions' processes: ending one
        // would end a session, so none of them is reported.
        var hostsLive: Set<Int32> = []
        for session in sessions {
            var current = entries[session.root].flatMap { entries[$0.ppid] }
            while let ancestor = current, ancestor.pid > 1, hostsLive.insert(ancestor.pid).inserted {
                current = entries[ancestor.ppid]
            }
        }

        // Everything inside a live session's tree now, and what to remember.
        // A walk stops at another session's process: what runs below it is
        // that session's, whichever of the two comes first.
        var inLive: Set<Int32> = []
        for session in sessions {
            guard let rootEntry = entries[session.root] else { continue }
            let root = Key(pid: session.root, startedAt: rootEntry.startedAt)
            var stack = [session.root]
            var visited: Set<Int32> = []
            while let pid = stack.popLast() {
                guard visited.insert(pid).inserted, let entry = entries[pid] else { continue }
                inLive.insert(pid)
                if pid != session.root, roots.contains(pid) { continue }
                stack.append(contentsOf: children[pid] ?? [])
                let key = Key(pid: pid, startedAt: entry.startedAt)
                guard pid != session.root, !sessionRoots.contains(key), entry.uid == ownUid else { continue }
                // The innermost live session that runs it, now; it is in a
                // live tree, so not cut off.
                remembered[key] = Origin(
                    sessionId: session.id,
                    sessionTitle: session.title,
                    root: root,
                    cutOffSince: nil
                )
            }
        }

        var found: [Key: (origin: Origin, name: String)] = [:]
        for (key, origin) in remembered {
            // Exited (a zombie too: nothing left to end or free), or the
            // number now belongs to another process; or it turned out to be
            // a session's own process.
            guard let entry = entries[key.pid], entry.startedAt == key.startedAt, !entry.isZombie,
                  !sessionRoots.contains(key)
            else {
                remembered[key] = nil
                continue
            }
            if inLive.contains(key.pid) || hostsLive.contains(key.pid)
                || Self.isBelow(entry, root: origin.root, in: entries)
            {
                remembered[key]?.cutOffSince = nil
                continue
            }
            let since = origin.cutOffSince ?? now
            remembered[key]?.cutOffSince = since
            // Named as it is now: `sh -c` may have become the server it ran.
            if now.timeIntervalSince(since) >= grace { found[key] = (origin, entry.name) }
        }

        // Folded into the leftover above it, even past a process the tracker
        // never remembered (another user's, like sudo).
        let foundPids = Set(found.keys.map(\.pid))
        return found
            .filter { key, _ in !Self.hasAncestor(of: key.pid, in: foundPids, entries: entries) }
            .map { key, value in
                Leftover(
                    pid: key.pid,
                    startedAt: key.startedAt,
                    name: value.name,
                    sessionId: value.origin.sessionId,
                    sessionTitle: value.origin.sessionTitle
                )
            }
            .sorted { ($0.startedAt, $0.pid) < ($1.startedAt, $1.pid) }
    }

    /// Whether a parent, grandparent… of `pid` is one of `pids`.
    private static func hasAncestor(of pid: Int32, in pids: Set<Int32>, entries: [Int32: ProcessEntry]) -> Bool {
        var current = entries[pid]?.ppid
        var steps = 0
        while let ancestor = current, ancestor > 1, steps < entries.count {
            if pids.contains(ancestor) { return true }
            current = entries[ancestor]?.ppid
            steps += 1
        }
        return false
    }

    /// Whether `root` (the same process, not a reused pid) is a parent,
    /// grandparent… of `entry`.
    private static func isBelow(_ entry: ProcessEntry, root: Key, in entries: [Int32: ProcessEntry]) -> Bool {
        var current = entries[entry.ppid]
        var steps = 0
        while let ancestor = current, ancestor.pid > 1, steps < entries.count {
            if ancestor.pid == root.pid { return ancestor.startedAt == root.startedAt }
            current = entries[ancestor.ppid]
            steps += 1
        }
        return false
    }
}

/// The confirmation before the app ends leftovers.
public enum LeftoverPrompt {
    public static let confirmButton = "End"

    public static func title(_ leftovers: [Leftover]) -> String {
        leftovers.count == 1 ? "End \(leftovers[0].displayName)?" : "End \(leftovers.count) leftover processes?"
    }

    /// What VoiceOver says for a row's End button: every row's reads "End"
    /// on screen, so the label names the process and its session.
    public static func endLabel(_ leftover: Leftover) -> String {
        "End \(leftover.displayName), started by \(leftover.sessionTitle)"
    }

    /// What VoiceOver says for a row while its process is being ended.
    public static func endingLabel(_ leftover: Leftover) -> String {
        "Ending \(leftover.displayName), started by \(leftover.sessionTitle)"
    }

    public static func endAllLabel(count: Int) -> String {
        "End all \(count) leftover processes"
    }

    public static func message(_ leftovers: [Leftover], memoryMb: Int) -> String {
        let what = leftovers.count == 1
            ? "“\(leftovers[0].sessionTitle)” started it. It and the processes it started are"
            : "They and the processes they started are"
        return "\(what) asked to quit, and forced to after 5 seconds. "
            + "Frees about \(Format.memory(mb: memoryMb)); anything they had not saved is lost."
    }
}
