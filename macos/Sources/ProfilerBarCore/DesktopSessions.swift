import Foundation

/// The Claude app's own records of the Claude Code sessions it runs. Its
/// links take only its own session ids (`local_…`), never the Claude Code
/// session id the collector reports, so Go to Chat has to look one up here.
public enum DesktopSessions {
    /// Where the Claude app keeps one record per session:
    /// `claude-code-sessions/<account>/<organization>/local_….json`.
    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    }

    /// Both ids sit at the top of a record, which itself runs to a megabyte:
    /// reading the head keeps a click from parsing every record in full.
    static let headBytes = 4096

    /// The Claude app's id for the session whose Claude Code id is `cliSessionId`,
    /// or nil when no record names it (another account, an app too old to keep
    /// records, or a session the app did not start).
    public static func localId(forCliSessionId cliSessionId: String, under root: URL) -> String? {
        let files = FileManager.default.subpaths(atPath: root.path) ?? []
        for path in files where (path as NSString).lastPathComponent.hasPrefix("local_") && path.hasSuffix(".json") {
            guard let head = readHead(root.appendingPathComponent(path)),
                  let ids = ids(inRecordHead: head),
                  ids.cli == cliSessionId
            else { continue }
            return ids.local
        }
        return nil
    }

    private static func readHead(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headBytes) else { return nil }
        // A cut in the middle of a character is fine: the ids are ASCII.
        return String(decoding: data, as: UTF8.self)
    }

    static func ids(inRecordHead head: String) -> (local: String, cli: String)? {
        guard let local = firstMatch(#""sessionId"\s*:\s*"(local_[A-Za-z0-9-]{1,64})""#, in: head),
              let cli = firstMatch(#""cliSessionId"\s*:\s*"([^"]+)""#, in: head)
        else { return nil }
        return (local, cli)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}
