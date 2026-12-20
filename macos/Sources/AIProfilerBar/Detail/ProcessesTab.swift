import ProfilerBarCore
import SwiftUI

/// What makes up a live session's CPU and memory: its processes grouped by
/// name, as the app measured them on the last refresh.
struct ProcessesTab: View {
    let session: LiveSession?
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue

    var body: some View {
        if let session, session.state.isLive, let groups = session.processes, !groups.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(caption(session))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            // The name column takes the free width, so CPU
                            // and memory stay together on the right.
                            Text("Process").frame(maxWidth: .infinity, alignment: .leading)
                            Text("CPU").gridColumnAlignment(.trailing).frame(minWidth: 50, alignment: .trailing)
                            Text("Memory").gridColumnAlignment(.trailing).frame(minWidth: 70, alignment: .trailing)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        Divider()
                        ForEach(groups, id: \.name) { group in
                            GridRow {
                                HStack(spacing: 4) {
                                    Text(group.name.isEmpty ? "Unnamed" : group.name)
                                    if group.count > 1 {
                                        Text("×\(group.count)").foregroundStyle(.secondary)
                                    }
                                }
                                .lineLimit(1)
                                Text(cpuText(group.cpuPct))
                                Text(Format.memory(mb: group.memoryMb))
                            }
                            .font(.system(size: 12))
                            .monospacedDigit()
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if session?.state.isLive == true {
            EmptyTabNote(symbol: "cpu", text: "Measuring the session's processes…")
        } else {
            EmptyTabNote(symbol: "cpu", text: "The session has ended, so it has no processes left to show.")
        }
    }

    private func caption(_ session: LiveSession) -> String {
        let base = "The session's processes by name, most CPU first. Updated with every refresh."
        return session.sharesProcess == true
            ? base + " This chat shares its Codex process with other open chats, so the list is the whole process."
            : base
    }

    private func cpuText(_ cpu: Double?) -> String {
        guard let cpu else { return "—" }
        let scale = CPUScale(rawValue: cpuScale) ?? .default
        return "\(Int(scale.percent(cpu, cores: CPUScale.cores).rounded()))%"
    }
}
