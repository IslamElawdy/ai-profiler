import ProfilerBarCore
import SwiftUI

/// What the detail header used to show all the time and now keeps one click
/// away behind the toolbar's ⓘ: the session's identity and its counts.
struct SessionInfoView: View {
    let sessionId: String
    let profile: Profile?
    let live: LiveSession?

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                label("Session ID")
                HStack(spacing: 6) {
                    Text(sessionId)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        Actions.copy(sessionId)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy Session ID")
                }
            }
            GridRow {
                label("Project")
                // All of it, wrapped: the start of a path is what tells two
                // checkouts of the same project apart.
                Text(profile?.session.projectPath ?? live?.cwd ?? "—")
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                label("Branch")
                Text(profile?.session.gitBranch ?? "—")
            }
            GridRow {
                label("Started")
                Text(profile.map { Format.dateTime($0.session.startedAt) } ?? "—")
            }
            GridRow {
                label("Turns")
                Text(profile.map { "\($0.session.turnCount)" } ?? "—")
            }
            GridRow {
                label("Requests")
                Text(profile.map { Format.tokens($0.modelBreakdown.requests.count) } ?? "—")
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .padding(14)
        .frame(width: 380, alignment: .leading)
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }
}
