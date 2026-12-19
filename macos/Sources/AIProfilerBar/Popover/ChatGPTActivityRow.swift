import ProfilerBarCore
import SwiftUI

struct ChatGPTActivityRow: View {
    let session: LiveSession
    let metrics: ChatGPTMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                StateDot(state: session.state)
                Text(session.displayTitle).fontWeight(.semibold)
                Spacer()
                if session.state == .busy, let since = session.lastActivityAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Responding · " + Format.ms(max(0, context.date.timeIntervalSince1970 * 1000 - since)))
                            .foregroundStyle(.green).monospacedDigit()
                    }
                } else {
                    Text(session.state == .idle ? "Ready" : "No longer visible").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12, weight: .medium))
            if let estimate = session.estimate, estimate.total > 0 {
                HStack {
                    Text(session.tokenLabel + " tokens")
                    Text("≈" + Format.tokens(estimate.input) + " in · ≈" + Format.tokens(estimate.output) + " out")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text((session.costLabel ?? "—") + " API")
                }
                .monospacedDigit()
                .help(estimate.explanation)
            }
            if let last = metrics.durationsMs.last {
                let average = Double(metrics.durationsMs.reduce(0, +)) / Double(metrics.durationsMs.count)
                HStack(spacing: 10) {
                    Text("Last " + Format.ms(Double(last)))
                    Text("Avg " + Format.ms(average))
                    Spacer()
                    Sparkline(values: Array(metrics.durationsMs.suffix(20)), color: .accentColor)
                        .frame(width: 76, height: 14)
                    Text("\(metrics.durationsMs.count) timed")
                }
                .monospacedDigit()
            } else {
                Text("No completed response yet")
            }
            if metrics.interrupted > 0 {
                Text("\(metrics.interrupted) interrupted measurements excluded")
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .help("Last 100 response times. ≈ indicates modeled usage and API cost for this client.")
    }
}
