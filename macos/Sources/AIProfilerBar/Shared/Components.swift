import AppKit
import ProfilerBarCore
import SwiftUI

extension SessionState {
    var color: Color {
        switch self {
        case .waiting: .orange
        case .busy: .green
        case .idle: .secondary
        case .ended, .unknown: .secondary.opacity(0.5)
        }
    }

    var label: String {
        switch self {
        case .waiting: "needs approval"
        case .busy: "working"
        case .idle: "idle"
        case .ended: "ended"
        case .unknown: "—"
        }
    }
}

extension SessionSource {
    var label: String {
        switch self {
        case .cli: "CLI"
        case .vscode: "VS Code"
        case .desktop: "Desktop"
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .codex: "Codex"
        case .sdk: "SDK"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .cli: "terminal"
        case .vscode: "chevron.left.forwardslash.chevron.right"
        case .desktop: "macwindow"
        case .claude, .chatgpt: "bubble.left"
        case .codex: "terminal"
        case .sdk: "shippingbox"
        case .other: "questionmark.circle"
        }
    }
}

/// Status dot; a working session pulses so the eye finds it in the list.
struct StateDot: View {
    let state: SessionState

    var body: some View {
        ZStack {
            if state == .busy || state == .waiting {
                PulseRing(color: NSColor(state.color.opacity(0.35)))
                    .frame(width: 14, height: 14)
            }
            if state == .ended {
                Circle().strokeBorder(state.color, lineWidth: 1.5).frame(width: 8, height: 8)
            } else {
                Circle().fill(state.color).frame(width: 8, height: 8)
            }
        }
        .frame(width: 14, height: 14)
        .help(state.label)
    }
}

/// The ring that grows and fades behind a working session's dot. A Core
/// Animation layer rather than a SwiftUI animation: SwiftUI re-ran the
/// popover's whole view graph on every frame of a repeating animation,
/// about a sixth of a core while the popover was open. Still when the user
/// asked macOS to reduce motion.
private struct PulseRing: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> PulseView { PulseView() }

    func updateNSView(_ view: PulseView, context: Context) {
        view.color = color
    }

    final class PulseView: NSView {
        private let ring = CAShapeLayer()

        var color: NSColor = .clear {
            didSet { ring.fillColor = color.cgColor }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(ring)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: bounds, transform: nil)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            ring.removeAllAnimations()
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.5
            scale.toValue = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let pulse = CAAnimationGroup()
            pulse.animations = [scale, fade]
            pulse.duration = 1.4
            pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pulse.repeatCount = .infinity
            // A soft pulse reads the same at 20 frames a second; at the
            // display's 120 it kept the GPU a quarter busy while open.
            pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20)
            ring.add(pulse, forKey: "pulse")
        }
    }
}

struct SourceBadge: View {
    let source: SessionSource

    var body: some View {
        Label(source.label, systemImage: source.symbol)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
            .foregroundStyle(.secondary)
    }
}

/// Tokens per minute as a filled line, scaled to its own peak.
struct Sparkline: View {
    let values: [Int]
    var color: Color = .accentColor

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, let peak = values.max(), peak > 0 else {
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
                baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
                context.stroke(baseline, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                return
            }
            let step = size.width / CGFloat(values.count - 1)
            let points = values.enumerated().map { index, value in
                CGPoint(x: CGFloat(index) * step, y: size.height - CGFloat(value) / CGFloat(peak) * (size.height - 1))
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.18)))
            context.stroke(line, with: .color(color), lineWidth: 1.2)
        }
    }
}

/// "Bash · 42s", ticking every second while the tool runs.
struct ActivityText: View {
    let activity: LiveActivity

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = context.date.timeIntervalSince1970 - activity.since / 1_000
            HStack(spacing: 3) {
                Image(systemName: activity.kind == .permission ? "hand.raised.fill" : "gearshape.fill")
                Text("\(activity.tool) · \(Format.duration(seconds: elapsed))")
                    .monospacedDigit()
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(activity.kind == .permission ? Color.orange : Color.secondary)
        }
    }
}

/// The line a waiting session gets of its own in the popover:
/// "Needs approval · Bash · 12s". It wraps rather than truncates, because
/// the tool name is the reason to open the popover at all.
struct NeedsApprovalText: View {
    let activity: LiveActivity?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Image(systemName: "hand.raised.fill")
                Text(label(now: context.date)).monospacedDigit()
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.orange)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func label(now: Date) -> String {
        guard let activity else { return "Needs approval" }
        let elapsed = now.timeIntervalSince1970 - activity.since / 1_000
        return "Needs approval · \(activity.tool) · \(Format.duration(seconds: elapsed))"
    }
}

struct Metric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
    }
}
