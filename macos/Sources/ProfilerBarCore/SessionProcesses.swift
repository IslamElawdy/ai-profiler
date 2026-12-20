import Foundation

/// Finds the process behind each session. Claude Code registers its own pid;
/// Codex writes none, but its `codex` process keeps the session file
/// (`rollout-….jsonl`) open while the chat is loaded.
public enum SessionProcesses {
    /// Session file name → the process holding it open. Names are unique,
    /// so differing path spellings do not matter. Should two processes hold
    /// one file, the lowest pid wins, so the choice never flickers.
    public static func holders(openFiles: [Int32: [String]]) -> [String: Int32] {
        var holders: [String: Int32] = [:]
        for (pid, paths) in openFiles {
            for path in paths {
                let name = (path as NSString).lastPathComponent
                guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
                holders[name] = min(holders[name] ?? pid, pid)
            }
        }
        return holders
    }
}

extension LiveSession {
    /// The popover row's text: "CPU 250% · 2.5 cores · 512 MB", with
    /// " · shared" when other chats are measured through the same process;
    /// nil before there is a CPU figure.
    public var usageLabel: String? { usageLabel() }

    /// The row's text with CPU counted in `scale`. The core count stays the
    /// same in every scale: it is how many cores the session keeps busy.
    /// Without `showingCores`, for a row short of room: memory matters more.
    public func usageLabel(
        cpu scale: CPUScale = .default,
        cores: Int = CPUScale.cores,
        showingCores: Bool = true
    ) -> String? {
        guard let cpu = cpuPct else { return nil }
        return scale.text(cpu, cores: cores)
            + (showingCores ? String(format: " · %.1f cores", cpu / 100) : "")
            + tail
    }

    /// The session window's text: "CPU 250% · P-cores 180% · E-cores 70% ·
    /// 512 MB", each part in `scale`. The parts add up to the shown total;
    /// without a known performance-core share the split is left out.
    public func detailUsageLabel(cpu scale: CPUScale = .default, cores: Int = CPUScale.cores) -> String? {
        guard let cpu = cpuPct else { return nil }
        var text = scale.text(cpu, cores: cores)
        if let pCore = pCorePct {
            let total = Int(scale.percent(cpu, cores: cores).rounded())
            let performance = min(Int(scale.percent(pCore, cores: cores).rounded()), total)
            text += " · P-cores \(performance)% · E-cores \(total - performance)%"
        }
        return text + tail
    }

    /// " · 512 MB · shared", as far as known.
    private var tail: String {
        (rssMb.map { " · \($0) MB" } ?? "") + (sharesProcess == true ? " · shared" : "")
    }
}

extension LiveSnapshot {
    /// Sets each session's `measuredPid` and `sharesProcess`: a live Claude
    /// Code session is measured through its own pid, a Codex session through
    /// the process holding its file. An `ended` Codex session whose file is
    /// still held is open in the client, so it becomes `idle`.
    public func withProcesses(holders: [String: Int32]) -> LiveSnapshot {
        var copy = self
        copy.sessions = sessions.map { session in
            var session = session
            if session.source == .codex {
                let file = session.transcriptPath.map { ($0 as NSString).lastPathComponent }
                session.measuredPid = file.flatMap { holders[$0] }
                if session.measuredPid != nil, session.state == .ended { session.state = .idle }
            } else {
                session.measuredPid = session.state.isLive ? session.pid.map(Int32.init) : nil
            }
            return session
        }
        var users: [Int32: Int] = [:]
        for pid in copy.sessions.compactMap(\.measuredPid) { users[pid, default: 0] += 1 }
        for index in copy.sessions.indices {
            copy.sessions[index].sharesProcess = copy.sessions[index].measuredPid.map { users[$0, default: 0] > 1 } ?? false
        }
        return copy
    }
}
