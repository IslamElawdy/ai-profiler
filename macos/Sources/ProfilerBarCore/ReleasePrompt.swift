/// The words around freeing a session's memory by hand: the menu entry and
/// the confirmation that comes before the process is quit.
public enum ReleasePrompt {
    public static let confirmButton = "Free Memory"

    /// "Free 412 MB…", or "Free Memory…" when the size is unknown.
    public static func menuLabel(rssMb: Int?) -> String {
        rssMb.map { "Free \($0) MB…" } ?? "Free Memory…"
    }

    public static func title(rssMb: Int?) -> String {
        rssMb.map { "Free \($0) MB?" } ?? "Free this session's memory?"
    }

    public static func message(sessionTitle: String) -> String {
        "This quits the Claude Code process for \"\(sessionTitle)\". The chat is kept — continue it later with claude --resume."
    }
}
