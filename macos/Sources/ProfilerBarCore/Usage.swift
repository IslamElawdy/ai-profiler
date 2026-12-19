import Foundation

/// A random run ID identifies a replaceable daily aggregate. Omit the client,
/// individual timings, unfinished prompts and all message content.
public struct ChatSummary: Encodable {
    let id: String
    let startedAt, timedCount, timedMs, measuredCount, measuredInput, tokensPerSecond, promptTokens: Int
    let rateModel: String?

    public init(_ s: ChatGPTActivity) {
        id = s.id
        startedAt = s.startedAt
        timedCount = s.timedCount
        timedMs = s.timedMs
        measuredCount = s.measuredCount
        measuredInput = s.measuredInput
        tokensPerSecond = s.tokensPerSecond
        promptTokens = s.promptTokens
        rateModel = s.rateModel
    }

    public func save(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(id + ".json"), options: .atomic)
    }

    public static func prune(in directory: URL, now: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        for url in files where url.pathExtension == "json" {
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("claude-") || name.hasPrefix("chatgpt-"),
                  UUID(uuidString: String(name.suffix(36))) != nil,
                  let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Double(now) / 1000 - date.timeIntervalSince1970 > 35 * 86400 else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public struct UsageReport: Decodable, Sendable {
    public struct Row: Decodable, Sendable {
        public let tool: String
        public let tokens: Int
        public let costUsd: Double
        public let estimatedTokens, estimatedCost, observed: Bool
    }
    public struct Period: Decodable, Sendable {
        public let label: String
        public let start: Double
        public let rows: [Row]
        public let total: Row
    }
    public let asOf: Double
    public let periods: [Period]
    public let skipped: Int
}

public enum UsageInterval {
    public static let key = "usageRefreshSeconds"
    public static let defaultSeconds = 5
    // Zero disables polling. Limit the duration to a safe number of nanoseconds.
    public static let range = 0...Int(Int32.max)

    public static func parse(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              range.contains(value) else { return nil }
        return value
    }
}
