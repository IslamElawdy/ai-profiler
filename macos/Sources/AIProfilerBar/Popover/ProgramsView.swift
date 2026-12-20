import AppKit
import ProfilerBarCore
import SwiftUI

/// Every program on this Mac and what it uses, grouped by app: who is
/// behind the totals on the "This Mac" card. View only.
struct ProgramsView: View {
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue
    @State private var query = ""
    @State private var sortOrder = [KeyPathComparator(\ProgramUsage.memoryMb, order: .reverse)]
    private var monitor: SystemMonitor { .shared }

    var body: some View {
        VStack(spacing: 0) {
            totals
            Divider()
            Table(rows, sortOrder: $sortOrder) {
                TableColumn("Program", value: \.name) { program in
                    ProgramNameCell(program: program)
                }
                TableColumn("CPU", value: \.cpuSortKey) { program in
                    Text(cpuText(program.cpuPct)).monospacedDigit()
                }
                .width(min: 56, ideal: 64, max: 90)
                TableColumn("Memory", value: \.memoryMb) { program in
                    Text(Format.memory(mb: program.memoryMb)).monospacedDigit()
                }
                .width(min: 64, ideal: 76, max: 100)
                TableColumn("GPU", value: \.gpuSortKey) { program in
                    Text(gpuText(program.gpuPct)).monospacedDigit()
                }
                .width(min: 48, ideal: 56, max: 80)
            }
            Divider()
            footer
        }
        .frame(minWidth: 460, minHeight: 320)
        .searchable(text: $query, placement: .toolbar, prompt: "Filter programs")
        .onAppear { monitor.beginWatching(programs: true) }
        .onDisappear { monitor.endWatching(programs: true) }
    }

    private var rows: [ProgramUsage] {
        (monitor.programs?.filtered(query) ?? []).sorted(using: sortOrder)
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

private extension ProgramUsage {
    /// Unknown sorts below zero, so a program still without a figure ends
    /// up at the bottom of a "most first" column.
    var cpuSortKey: Double { cpuPct ?? -1 }
    var gpuSortKey: Double { gpuPct ?? -1 }
}
