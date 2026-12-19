import ProfilerBarCore
import SwiftUI

/// Everything one can do with a session, in one list shared by the popover
/// row's `⋯` menu, its right-click menu and the detail window's toolbar, so
/// the three can never drift apart. Freeing memory comes last, behind a
/// divider and a confirmation.
struct SessionMenuItems: View {
    let session: LiveSession
    /// Set when the session's process can be quit (live, with a known pid).
    var release: (() -> Void)?
    /// False where a Go to Chat button already sits beside this menu (a popover
    /// row, the detail toolbar): the same action twice reads as two actions.
    var includesGoToChat = true

    var body: some View {
        if includesGoToChat && session.source != .codex {
            Button(session.state.isLive ? "Go to Chat" : "Resume Chat") { Actions.goToChat(session) }
        }
        Button("Open in Profiler") { Actions.openInProfiler(session) }
        Button("Reveal Transcript") { Actions.revealTranscript(session) }
            .disabled(session.transcriptPath == nil)
        Button("Copy Session ID") { Actions.copy(session.id) }
        Button("Copy Resume Command") {
            Actions.copy(session.source == .codex ? "codex resume \(session.id)" : SessionRelease.resumeCommand(sessionId: session.id))
        }
        if let release {
            Divider()
            Button(ReleasePrompt.menuLabel(rssMb: session.rssMb)) {
                Actions.confirmRelease(session, release: release)
            }
        }
    }
}
