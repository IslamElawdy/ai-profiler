import AppKit
import ProfilerBarCore
import SwiftUI

/// Every program on this Mac and what it uses, grouped by app: who is
/// behind the totals on the "This Mac" card. View only.
struct ProgramsView: View {
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue
    @State private var query = ""
    @State private var column = ProgramColumn.memory
    @State private var descending = true
    private var monitor: SystemMonitor { .shared }

    /// Widths of the figure columns; the program name takes the rest.
    private static let cpuWidth: CGFloat = 70
    private static let memoryWidth: CGFloat = 80
    private static let gpuWidth: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            totals
            Divider()
            header
            Divider()
            // Plain SwiftUI rather than `Table`: a table backed by AppKit
            // builds a view for every row an accessibility client asks for,
            // and with all rows changing every 2 seconds it kept gigabytes
            // of them once a client had walked it.
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, program in
                        row(program)
                            .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.04))
                    }
                }
            }
            .overlay {
                if let text = monitor.programs?.noMatchText(for: query) {
                    Text(text)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 460, minHeight: 320)
        .searchable(text: $query, placement: .toolbar, prompt: "Filter programs")
        .whileOnScreen(
            start: { monitor.beginWatching(programs: true) },
            stop: { monitor.endWatching(programs: true) }
        )
    }

    private var rows: [ProgramUsage] {
        column.sorted(monitor.programs?.filtered(query) ?? [], descending: descending)
    }

    private var header: some View {
        HStack(spacing: 0) {
            sortButton("Program", .name).frame(maxWidth: .infinity, alignment: .leading)
            sortButton("CPU", .cpu).frame(width: Self.cpuWidth, alignment: .trailing)
            sortButton("Memory", .memory).frame(width: Self.memoryWidth, alignment: .trailing)
            sortButton("GPU", .gpu).frame(width: Self.gpuWidth, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private func sortButton(_ title: String, _ target: ProgramColumn) -> some View {
        Button {
            if column == target {
                descending.toggle()
            } else {
                column = target
                descending = target.startsDescending
            }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if column == target {
                    Image(systemName: descending ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .bold))
                }
            }
            .foregroundStyle(column == target ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(column == target ? "\(title), sorted \(descending ? "descending" : "ascending")" : "Sort by \(title)")
    }

    private func row(_ program: ProgramUsage) -> some View {
        HStack(spacing: 0) {
            ProgramNameCell(program: program).frame(maxWidth: .infinity, alignment: .leading)
            Text(cpuText(program.cpuPct)).frame(width: Self.cpuWidth, alignment: .trailing)
            Text(Format.memory(mb: program.memoryMb)).frame(width: Self.memoryWidth, alignment: .trailing)
            Text(gpuText(program.gpuPct)).frame(width: Self.gpuWidth, alignment: .trailing)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(program.name)\(program.count > 1 ? ", \(program.count) processes" : "")\(program.isAITool ? ", AI tool" : ""), "
                + "CPU \(cpuText(program.cpuPct)), memory \(Format.memory(mb: program.memoryMb)), GPU \(gpuText(program.gpuPct))"
        )
    }

    private var totals: some View {
        HStack(spacing: 14) {
            Label(monitor.memory?.text ?? "–", systemImage: "memorychip")
                .foregroundStyle(monitor.pressure.color)
            Label("CPU \(ThisMacText.percent(monitor.cpuPct))", systemImage: "cpu")
            Label("GPU \(ThisMacText.percent(monitor.gpuPct))", systemImage: "square.stack.3d.up")
            Spacer()
            if let count = monitor.programs?.programs.count {
                Text("\(count) programs").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        Text(footerText)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
    }

    private var footerText: String {
        let unreadable = monitor.programs?.unreadable ?? 0
        guard unreadable > 0 else { return "Updated every 2 seconds." }
        return "\(unreadable) system processes are in the totals only: macOS shares their figures only with admin rights. Updated every 2 seconds."
    }

    /// In the CPU scale the sessions use: "57%" per core, or the share of
    /// the whole Mac. One decimal below 10, where it still says something.
    private func cpuText(_ value: Double?) -> String {
        guard let value else { return "–" }
        let scaled = (CPUScale(rawValue: cpuScale) ?? .default).percent(value, cores: CPUScale.cores)
        return String(format: scaled < 10 ? "%.1f%%" : "%.0f%%", scaled)
    }

    private func gpuText(_ value: Double?) -> String {
        guard let value else { return "–" }
        return String(format: value < 10 ? "%.1f%%" : "%.0f%%", value)
    }
}

private struct ProgramNameCell: View {
    let program: ProgramUsage

    var body: some View {
        HStack(spacing: 6) {
            AppIcon(bundlePath: program.bundlePath)
            Text(program.name).lineLimit(1).truncationMode(.middle)
            if program.count > 1 {
                Text("×\(program.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            if program.isAITool {
                Text("AI")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Color.accentColor))
                    .accessibilityLabel("AI tool")
            }
        }
        .help(program.bundlePath ?? program.name)
    }
}

/// The app's own icon, or a terminal symbol for a program outside an app.
private struct AppIcon: View {
    let bundlePath: String?

    var body: some View {
        if let bundlePath {
            Image(nsImage: AppIcons.icon(for: bundlePath)).resizable().frame(width: 16, height: 16)
        } else {
            Image(systemName: "terminal")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        }
    }
}

/// Icons by bundle path: the table redraws every 2 seconds, and an icon
/// never changes while the app runs.
@MainActor
private enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundlePath: String) -> NSImage {
        if let icon = cache[bundlePath] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: bundlePath)
        cache[bundlePath] = icon
        return icon
    }
}
