import AppKit
import ApplicationServices
import ProfilerBarCore

/// Read control roles, page origins, button labels and composer lengths. Never request the
/// value of a text field, message, window title, clipboard or browser cookie.
enum ChatGPTProbe {
    static let apps = ["com.openai.chat", "com.openai.codex"]
    static let browsers = [
        "com.apple.Safari": "Safari", "com.google.Chrome": "Chrome",
        "com.microsoft.edgemac": "Edge", "com.brave.Browser": "Brave",
        "company.thebrowser.Browser": "Arc", "org.mozilla.firefox": "Firefox",
        "com.openai.atlas": "Atlas", "com.vivaldi.Vivaldi": "Vivaldi"
    ]

    private static func attribute(_ element: AXUIElement, _ key: String) -> AnyObject? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    /// The selected tab in each browser window and the main desktop window.
    /// A missing result is loss of visibility, never a completed response.
    struct Reading {
        var client: String
        var claude: Bool
        var busy: Bool
        var length: Int?
    }

    static func sample(chatGPT: Bool, claude: Bool) -> [String: Reading] {
        var readings: [String: Reading] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier else { continue }
            let nativeClaude = bundle == "com.anthropic.claudefordesktop"
            let nativeGPT = apps.contains(bundle) && (bundle != "com.openai.codex" || app.localizedName == "ChatGPT")
            let desktop = nativeClaude || nativeGPT
            guard (nativeClaude && claude) || (nativeGPT && chatGPT) || browsers[bundle] != nil else { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.15)
            guard let windows = attribute(root, "AXWindows") as? [AXUIElement] else { continue }
            let client = browsers[bundle] ?? "Mac"
            for window in windows.prefix(desktop ? 1 : 8) {
                guard let reading = inspect(window, client: client, native: desktop ? nativeClaude : nil,
                                            chatGPT: chatGPT, claude: claude) else { continue }
                let key = (reading.claude ? "Claude · " : "ChatGPT · ") + client
                if readings[key]?.busy != true { readings[key] = reading }
            }
        }
        return readings
    }

    private static func inspect(_ window: AXUIElement, client: String, native: Bool?,
                                chatGPT: Bool, claude: Bool) -> Reading? {
        // nil means outside an allowed document. true selects Claude, false ChatGPT.
        var stack: [(AXUIElement, Bool?)] = [(window, native)]
        var composer: Reading?
        var remaining = 1200
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        while let (element, allowed) = stack.popLast() {
            remaining -= 1
            guard remaining > 0, ProcessInfo.processInfo.systemUptime < deadline else { break }
            guard let role = attribute(element, "AXRole") as? String else { continue }
            var inside = allowed
            if role == "AXWebArea" {
                let raw = attribute(element, "AXURL")
                let url = raw as? URL ?? (raw as? String).flatMap(URL.init(string:))
                guard let url else { continue }
                if native != nil && url.scheme == "app" { inside = native }
                else if chatGPT && ChatGPTActivity.isChatGPT(url) { inside = false }
                else if claude && ChatGPTActivity.isClaude(url) { inside = true }
                else { continue }
            }
            if let inside, role == "AXTextArea" {
                // Use only the length exposed by the control, never AXValue.
                let length = attribute(element, "AXNumberOfCharacters") as? Int
                composer = Reading(client: client, claude: inside, busy: false, length: length)
                remaining = min(remaining, 48)
                continue
            }
            if role == "AXButton" {
                if let inside {
                    for key in ["AXDescription", "AXTitle", "AXHelp"] {
                        if let label = attribute(element, key) as? String, ChatGPTActivity.isStop(label) {
                            return Reading(client: client, claude: inside, busy: true)
                        }
                    }
                }
                continue
            }
            if ["AXStaticText", "AXTextField", "AXLink", "AXImage", "AXMenuBar", "AXToolbar", "AXPopUpButton"].contains(role) { continue }
            // Visit the composer at the end of the document first.
            if let children = attribute(element, "AXChildren") as? [AXUIElement] {
                stack.append(contentsOf: children.map { ($0, inside) })
            }
        }
        return composer
    }
}

final class ChatGPTMonitor {
    private let queue = DispatchQueue(label: "ai-profiler.chatgpt", qos: .utility)
    private var sessions: [String: ChatGPTActivity] = [:]
    private var lastSeen: [String: Int] = [:]
    private var drafts: [String: (length: Int, at: Int)] = [:]
    private var lastWrite = 0
    private var timer: DispatchSourceTimer?
    private let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".ai-profiler/live/chatgpt.json")

    func start(onChange: @escaping @MainActor (String) -> Void) {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if let status = self.poll() { DispatchQueue.main.async { onChange(status) } }
        }
        timer = source
        source.resume()
    }

    private let history = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".ai-profiler/usage/chats")
    private var cleanedDay = 0

    private var status = ""
    private func poll() -> String? {
        let defaults = UserDefaults.standard
        let chatGPT = defaults.bool(forKey: "chatGPTLive")
        let claude = defaults.bool(forKey: "claudeLive")
        let enabled = chatGPT || claude
        let trusted = enabled && AXIsProcessTrusted()
        var next = enabled ? "Allow Accessibility access" : "Off"
        var changed = false
        if !trusted {
            if status != next && lastWrite != 0 {
                sessions.removeAll()
                lastSeen.removeAll()
                drafts.removeAll()
                lastWrite = 0
                try? FileManager.default.removeItem(at: file)
            }
        } else {
            let sample = ChatGPTProbe.sample(chatGPT: chatGPT, claude: claude)
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let previous = sessions
            let midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
            for key in Array(sessions.keys) {
                if (lastSeen[key] ?? 0) < midnight || !(key.hasPrefix("Claude") ? claude : chatGPT) {
                    sessions[key] = nil
                    drafts[key] = nil
                } else if now - (lastSeen[key] ?? 0) > 3500 {
                    sessions[key]?.update(busy: nil, now: now)
                    drafts[key] = nil
                }
            }
            for (key, reading) in sample {
                let prefix = reading.claude ? "claude" : "chatGPT"
                var session = sessions[key] ?? ChatGPTActivity(client: reading.client, busy: false, now: now, claude: reading.claude)
                session.rateModel = defaults.string(forKey: prefix + "RateModel")
                session.tokensPerSecond = defaults.object(forKey: prefix + "Speed") as? Int ?? 25
                session.promptTokens = defaults.object(forKey: prefix + "Prompt") as? Int ?? 100
                let length = drafts[key].flatMap { now - $0.at <= 3000 ? $0.length : nil }
                session.update(busy: reading.busy, now: now, promptLength: length)
                if reading.busy { drafts[key] = nil }
                else if let size = reading.length, (1...400000).contains(size) { drafts[key] = (size, now) }
                sessions[key] = session
                lastSeen[key] = now
            }
            next = sample.isEmpty ? "Waiting for a visible chat" : "Monitoring " + sample.keys.sorted().joined(separator: ", ")
            changed = previous != sessions
            if changed || (now - lastWrite > 5000 && !sessions.isEmpty) {
                do {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    try JSONEncoder().encode(Array(sessions.values)).write(to: file, options: .atomic)
                    if cleanedDay != midnight {
                        ChatSummary.prune(in: history, now: now)
                        cleanedDay = midnight
                    }
                    for (key, session) in sessions where session.timedCount > 0 && previous[key] != session {
                        try ChatSummary(session).save(in: history)
                    }
                    lastWrite = now
                } catch { next = "Cannot save local activity" }
            }
        }
        guard changed || status != next else { return nil }
        status = next
        return next
    }
}
