import ProfilerBarCore
import SwiftUI

/// One process a session left running: what it is, where it came from, what
/// it uses, and a button to end it.
struct LeftoverRow: View {
    let item: MeasuredLeftover
    let now: Date
    let end: () -> Void
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue

    var body: some View {
        let leftover = item.leftover
        HStack(spacing: 8) {
            Image(systemName: "gearshape.2")
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(leftover.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text("from \(leftover.sessionTitle) · \(Format.duration(seconds: now.timeIntervalSince1970 - leftover.startedAt))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let usage = usageText {
                Text(usage)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            Button("End", action: end)
                .controlSize(.small)
                .help("Quit this process and the processes it started")
                .accessibilityLabel(LeftoverPrompt.endLabel(leftover))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    /// CPU (once there are two samples to measure it) and memory of the
    /// process and its children.
    private var usageText: String? {
        guard let usage = item.usage else { return nil }
        let memory = Format.memory(mb: usage.memoryMb)
        guard let cpu = usage.cpuPct else { return memory }
        let scale = CPUScale(rawValue: cpuScale) ?? .default
        return "\(scale.text(cpu, cores: CPUScale.cores)) · \(memory)"
    }
}
