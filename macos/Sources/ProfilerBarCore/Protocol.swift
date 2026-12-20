import Foundation

/// Mirror of `src/live/protocol.ts`. Enums fall back to `.other` / `.unknown`
/// on a value they do not know, so a newer collector never breaks decoding.
public let supportedProtocolVersion = 1

public enum SessionSource: String, Decodable, Sendable {
    case cli, vscode, desktop, sdk, codex, chatgpt, claude, other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SessionSource(rawValue: raw) ?? .other
    }
}

public enum SessionState: String, Decodable, Sendable {
    case busy, waiting, idle, ended, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SessionState(rawValue: raw) ?? .unknown
    }

    public var isLive: Bool { self == .busy || self == .waiting || self == .idle }
}

public struct LiveTokens: Decodable, Equatable, Sendable {
    public let input: Int
    public let output: Int
    public let cacheRead: Int
    public let cacheCreate: Int

    public var total: Int { input + output + cacheRead + cacheCreate }
}

public struct LiveActivity: Decodable, Equatable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        case tool, permission, unknown

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .unknown
        }
    }

    public let kind: Kind
    public let tool: String
    /// Epoch milliseconds.
    public let since: Double
}

public struct ChatGPTMetrics: Decodable, Equatable, Sendable {
    public let client: String
    public let durationsMs: [Int]
    public let interrupted: Int
}

public struct LiveEstimate: Decodable, Equatable, Sendable {
    public let input: Int
    public let output: Int
    public let costUsd: Double
    public let basis: String
    public let models: [String]
    public var total: Int { input + output }

    public var explanation: String {
        let method = basis == "duration" ? "Observed time and prompt size" :
            (basis == "usage" ? "Reported usage" : "Reported usage and text length")
        return method + " · API reference rates " + models.joined(separator: ", ") + " · excludes subscription fees"
    }
}

public struct LiveSession: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String?
    public let cwd: String?
    public let source: SessionSource
    public let chatgpt: ChatGPTMetrics?
    public let claude: ChatGPTMetrics?
    public let estimate: LiveEstimate?

    public var tokenLabel: String {
        let extra = estimate?.total ?? 0
        return (extra > 0 ? "≈" : "") + Format.tokens(tokens.total + extra)
    }

    public var costLabel: String? {
        let extra = estimate?.costUsd ?? 0
        if extra > 0 { return "≈" + Format.usd((costUsd ?? 0) + extra) }
        return costUsd.map(Format.usd)
    }
    /// The collector's state; the app turns an `ended` Codex session whose
    /// file a running process still holds open into `idle`.
    public internal(set) var state: SessionState
    /// The process controls (release, end) may act on: Claude Code only.
    public let pid: Int?
    public let startedAt: Double?
    public let lastActivityAt: Double?
    public let model: String?
    public let tokens: LiveTokens
    public let tokensToday: Int
    public let contextTokens: Int?
    public let costUsd: Double?
    public let subagents: Int
    /// The collector sends `ps` figures; the app replaces them with its own
    /// measurement (`ProcessUsageSampler`): average CPU since the last
    /// snapshot, and memory as `phys_footprint` despite the wire name.
    public internal(set) var cpuPct: Double?
    public internal(set) var rssMb: Int?
    /// GPU time of the session's process tree since the last snapshot, as a
    /// share of that interval. Never on the wire: only the app measures it,
    /// and only while the menu bar shows it.
    public internal(set) var gpuPct: Double?
    /// The part of `cpuPct` that ran on performance cores (per core, like
    /// `cpuPct`); nil when not fully known. Only the app measures it.
    public internal(set) var pCorePct: Double?
    /// The session's processes grouped by name, as the app measured them.
    /// Optional so it never has to be on the wire.
    public internal(set) var processes: [ProcessGroup]?
    /// True when the session runs inside another session's process tree, so
    /// totals count its usage once, through the outer session. Nil until
    /// measured.
    public internal(set) var insideAnotherSession: Bool?
    /// The process the app measures for this session: Claude Code's own
    /// process, or the `codex` process holding a Codex session's file open.
    /// Never used for controls: one `codex` process can serve several chats.
    public internal(set) var measuredPid: Int32?
    /// Another session is measured through the same process, so the figures
    /// are that process's, not this chat's alone.
    public internal(set) var sharesProcess: Bool?
    public let activity: LiveActivity?
    public let burn: [Int]
    public let transcriptPath: String?

    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return projectName ?? String(id.prefix(8))
    }

    public var projectName: String? {
        guard let cwd else { return nil }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }
}

public struct LiveToday: Decodable, Equatable, Sendable {
    public struct Estimate: Decodable, Equatable, Sendable {
        public let tokens: Int
        public let costUsd: Double
    }
    public let estimate: Estimate?
    public var tokenLabel: String {
        let extra = estimate?.tokens ?? 0
        return (extra > 0 ? "≈" : "") + Format.tokens(tokens + extra)
    }
    public let tokens: Int
    public let sessions: Int
    public let costUsd: Double?
}

public struct LiveSnapshot: Decodable, Equatable, Sendable {
    public let v: Int
    public let at: Double
    public let hooksInstalled: Bool
    public let today: LiveToday
    public internal(set) var sessions: [LiveSession]

    public var busyCount: Int { sessions.filter { $0.state == .busy }.count }
    public var waitingCount: Int { sessions.filter { $0.state == .waiting }.count }
    public var liveCount: Int { sessions.filter { $0.state.isLive }.count }
}

public enum LiveMessage: Equatable, Sendable {
    case snapshot(LiveSnapshot)
    case profile(id: String, profile: Profile)
    case profileError(id: String, message: String)
    case error(String)

    private struct Envelope: Decodable {
        let v: Int
        let type: String
        let id: String?
        let message: String?
    }

    private struct ProfileEnvelope: Decodable {
        let id: String
        let profile: Profile
    }

    /// Nil for anything that is not a message this app understands — a
    /// login shell's banner on stdout, a newer protocol version.
    public static func decode(_ line: Data) -> LiveMessage? {
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: line),
              envelope.v == supportedProtocolVersion
        else { return nil }

        switch envelope.type {
        case "snapshot":
            return (try? decoder.decode(LiveSnapshot.self, from: line)).map(LiveMessage.snapshot)
        case "profile":
            guard let decoded = try? decoder.decode(ProfileEnvelope.self, from: line) else {
                // A profile this version cannot decode is reported, not dropped:
                // an empty detail window with no reason is worse than a message.
                return envelope.id.map { .profileError(id: $0, message: "This profile could not be decoded") }
            }
            return .profile(id: decoded.id, profile: decoded.profile)
        case "profile-error":
            guard let id = envelope.id else { return nil }
            return .profileError(id: id, message: envelope.message ?? "unknown error")
        case "error":
            return .error(envelope.message ?? "unknown error")
        default:
            return nil
        }
    }
}
