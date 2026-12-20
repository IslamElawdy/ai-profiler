import ProfilerBarCore
import SwiftUI

/// The whole Mac at a glance, on top of the home page: memory, CPU and GPU
/// as rings with the last minute beneath, and the AI sessions' share. A
/// click opens the Programs window, which says who uses the rest.
struct ThisMacCard: View {
    @Environment(LiveStore.self) private var store
    @AppStorage(SettingsKey.thisMacCollapsed) private var collapsed = false
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue
    private var monitor: SystemMonitor { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title
            if !collapsed {
                Button { store.openProgramsWindow() } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Gauge(
                                name: "Memory",
                                fraction: monitor.memory?.fraction,
                                detail: monitor.memory?.text ?? "–",
                                history: monitor.memoryHistory.values,
                                color: monitor.pressure.color
                            )
                            .accessibilityLabel(memoryLabel)
                            Gauge(
                                name: "CPU",
                                fraction: monitor.cpuPct.map { $0 / 100 },
                                detail: "\(CPUScale.cores) cores",
                                history: monitor.cpuHistory.values,
                                color: .blue
                            )
                            .accessibilityLabel("CPU \(ThisMacText.percent(monitor.cpuPct)) of the whole Mac")
                            Gauge(
                                name: "GPU",
                                fraction: monitor.gpuPct.map { $0 / 100 },
                                detail: "in use",
                                history: monitor.gpuHistory.values,
                                color: .purple
                            )
                            .accessibilityLabel("GPU \(ThisMacText.percent(monitor.gpuPct)) busy")
                        }
                        Text(ThisMacText.aiShare(snapshot: store.snapshot, scale: CPUScale(rawValue: cpuScale) ?? .default))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Programs: what each program uses")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, collapsed ? 6 : 10)
        .whileOnScreen(
            start: { monitor.beginWatching(programs: false) },
            stop: { monitor.endWatching(programs: false) }
        )
    }

    private var title: some View {
        HStack(spacing: 4) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                    Text("THIS MAC")
                    if collapsed {
                        Text("· \(monitor.memory?.text ?? "–") · CPU \(ThisMacText.percent(monitor.cpuPct)) · GPU \(ThisMacText.percent(monitor.gpuPct))")
                            .monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Show This Mac" : "Hide This Mac")
            Spacer()
            Button { store.openProgramsWindow() } label: {
                HStack(spacing: 2) {
                    Text("Programs")
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Programs")
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.tertiary)
    }

    private var memoryLabel: String {
        guard let memory = monitor.memory else { return "Memory not read yet" }
        return "Memory \(memory.text.replacingOccurrences(of: " / ", with: " of ")) used, pressure \(monitor.pressure.name)"
    }
}

/// A ring with the value in its middle, and beside it the name, a detail
/// line and the last minute as a sparkline.
private struct Gauge: View {
    let name: String
    let fraction: Double?
    let detail: String
    let history: [Double]
    let color: Color

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().stroke(color.opacity(0.18), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: min(max(fraction ?? 0, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // No animation: easing three rings every 2 seconds re-laid
                // out the whole popover on each frame, about a tenth of a core.
                Text(ThisMacText.percent(fraction.map { $0 * 100 }))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 11, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                LoadHistory(values: history)
                    .fill(color.opacity(0.25))
                    .overlay(LoadHistory(values: history, closed: false).stroke(color, lineWidth: 1))
                    .frame(width: 64, height: 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
    }
}

/// Values 0…100 left to right, the newest at the right edge; a filled area
/// when `closed`, the line alone otherwise.
private struct LoadHistory: Shape {
    let values: [Double]
    var closed = true

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let step = rect.width / CGFloat(SystemMonitor.historyLength - 1)
        let start = rect.maxX - step * CGFloat(values.count - 1)
        let points = values.enumerated().map { index, value in
            CGPoint(
                x: start + step * CGFloat(index),
                y: rect.maxY - rect.height * CGFloat(min(max(value, 0), 100) / 100)
            )
        }
        path.move(to: points[0])
        points.dropFirst().forEach { path.addLine(to: $0) }
        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: start, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

extension MemoryPressure {
    /// Activity Monitor's colors for its memory pressure graph.
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }

    var name: String {
        switch self {
        case .normal: "normal"
        case .warning: "high"
        case .critical: "critical"
        }
    }
}
