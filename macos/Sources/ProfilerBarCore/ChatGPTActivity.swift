import Foundation

/// One observed surface, never a transcript or a server-side conversation ID.
public struct ChatGPTActivity: Codable, Equatable, Sendable {
    public let id: String
    public let client: String
    public let startedAt: Int
    public var changedAt: Int
    public var state: String
    public var durationsMs: [Int] = []
    public var interrupted = 0
    public var timedCount = 0
    public var timedMs = 0
    public var measuredCount = 0
    public var measuredInput = 0
    public var currentInput: Int?
    public var rateModel: String?
    public var tokensPerSecond = 25
    public var promptTokens = 100

    public init(client: String, busy: Bool, now: Int, claude: Bool = false) {
        id = (claude ? "claude-" : "chatgpt-") + UUID().uuidString.lowercased()
        self.client = client
        startedAt = now
        changedAt = now
        state = busy ? "busy" : "idle"
    }

    public mutating func update(busy: Bool?, now: Int, promptLength: Int? = nil) {
        let next = busy.map { $0 ? "busy" : "idle" } ?? "ended"
        guard state != next else { return }
        if state == "busy" {
            if next == "idle", now >= changedAt {
                timedCount += 1
                timedMs += now - changedAt
                if let currentInput {
                    measuredInput += currentInput
                    measuredCount += 1
                }
                durationsMs.append(now - changedAt)
                if durationsMs.count > 100 { durationsMs.removeFirst() }
            } else {
                interrupted += 1
            }
        }
        currentInput = next == "busy" ? promptLength.map { ($0 + 3) / 4 } : nil
        changedAt = now
        state = next
    }

    public static func isChatGPT(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "chatgpt.com"
            && (url.port == nil || url.port == 443)
    }

    public static func isClaude(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "claude.ai"
            && (url.port == nil || url.port == 443)
    }

    public static func isStop(_ label: String) -> Bool {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["stop", "stoppen", "anhalten", "stop generating", "stop generation", "stop response",
                "stop streaming", "stop generating response", "stop generating answer", "antwort beenden", "stop answering", "antwort stoppen", "generierung stoppen",
                "generierung anhalten", "antwort anhalten", "streaming beenden", "streaming stoppen",
                "antwortgenerierung stoppen", "generieren beenden", "generieren stoppen", "detener", "arrêter", "إيقاف"].contains(normalized)
    }
}
