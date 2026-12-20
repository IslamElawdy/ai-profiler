import Foundation

/// One value the menu bar item can show. `allCases` is the order they appear in.
public enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable {
    case sessions, tokens, cost, cpu, memory, gpu

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sessions: "Working sessions"
        case .tokens: "Today's tokens"
        case .cost: "Today's cost"
        case .cpu: "CPU (AI sessions)"
        case .memory: "Memory (AI sessions)"
        case .gpu: "GPU (AI sessions)"
        }
    }
}

/// The checked values, as stored in UserDefaults: their ids, comma-separated.
public enum MenuBarSelection {
    /// What the menu bar showed before it was configurable.
    public static let `default`: Set<MenuBarMetric> = [.sessions, .tokens]

    /// Ids this version does not know (a newer version wrote them) are skipped.
    public static func decode(_ raw: String) -> Set<MenuBarMetric> {
        Set(raw.split(separator: ",").compactMap { MenuBarMetric(rawValue: String($0)) })
    }

    public static func encode(_ metrics: Set<MenuBarMetric>) -> String {
        MenuBarMetric.allCases.filter(metrics.contains).map(\.rawValue).joined(separator: ",")
    }

    /// The single choice older versions stored under "menuBarStyle".
    public static func migrated(fromLegacyStyle raw: String?) -> Set<MenuBarMetric> {
        switch raw {
        case "tokensAndCount": [.sessions, .tokens]
        case "tokens": [.tokens]
        case "count": [.sessions]
        case "iconOnly": []
        default: self.default
        }
    }
}

/// The text beside the menu bar icon.
public enum MenuBarText {
    /// The checked values in their fixed order, joined with " · ". A value with
    /// nothing honest to show is left out rather than shown as zero; nil when
    /// nothing is left, so the item is the icon alone.
    public static func make(
        snapshot: LiveSnapshot?,
        metrics: Set<MenuBarMetric>,
        cpu scale: CPUScale = .default,
        cores: Int = CPUScale.cores
    ) -> String? {
        guard let snapshot else { return nil }
        let parts = MenuBarMetric.allCases
            .filter(metrics.contains)
            .compactMap { value(of: $0, in: snapshot, scale: scale, cores: cores) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func value(of metric: MenuBarMetric, in snapshot: LiveSnapshot, scale: CPUScale, cores: Int) -> String? {
        switch metric {
        case .sessions:
            let working = snapshot.busyCount + snapshot.waitingCount
            return working > 0 ? "\(working)" : nil
        case .tokens:
            return snapshot.today.tokenLabel
        case .cost:
            return costLabel(snapshot.today)
        case .cpu:
            return liveSum(snapshot, \.cpuPct).map { scale.text($0, cores: cores) }
        case .memory:
            return liveSum(snapshot) { $0.rssMb.map(Double.init) }.map { Format.memory(mb: Int($0)) }
        case .gpu:
            return liveSum(snapshot, \.gpuPct).map { "GPU \(Int($0.rounded()))%" }
        }
    }

    /// The popover's rule: shown once there is a price or an estimate for today.
    private static func costLabel(_ today: LiveToday) -> String? {
        let extra = today.estimate?.costUsd ?? 0
        guard today.costUsd != nil || extra > 0 else { return nil }
        return (extra > 0 ? "≈" : "") + Format.usd((today.costUsd ?? 0) + extra)
    }

    /// Sum over the live sessions that have a figure; nil when none has one.
    /// A session inside another's process tree is already in that tree's
    /// figure, and chats sharing one process count that process once.
    static func liveSum(_ snapshot: LiveSnapshot, _ figure: (LiveSession) -> Double?) -> Double? {
        var counted: Set<Int32> = []
        let figures = snapshot.sessions
            .filter { $0.state.isLive && $0.insideAnotherSession != true }
            .filter { session in session.measuredPid.map { counted.insert($0).inserted } ?? true }
            .compactMap(figure)
        return figures.isEmpty ? nil : figures.reduce(0, +)
    }
}

/// Texts of the "This Mac" card.
public enum ThisMacText {
    /// The AI sessions' part of the totals: "AI sessions 1.4 GB · CPU 150%",
    /// summed over the live sessions only, like the menu bar.
    public static func aiShare(snapshot: LiveSnapshot?, scale: CPUScale, cores: Int = CPUScale.cores) -> String {
        guard let snapshot, MenuBarText.liveSum(snapshot, { _ in 0 }) != nil else { return "No AI session running" }
        // Live but not measured yet (the first snapshot, or no process found).
        guard let memory = MenuBarText.liveSum(snapshot, { $0.rssMb.map(Double.init) }) else { return "AI sessions –" }
        let cpu = MenuBarText.liveSum(snapshot, \.cpuPct).map { " · " + scale.text($0, cores: cores) } ?? ""
        return "AI sessions " + Format.memory(mb: Int(memory)) + cpu
    }

    /// A gauge's value: "23%", or "–" before there is one.
    public static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "–"
    }
}
