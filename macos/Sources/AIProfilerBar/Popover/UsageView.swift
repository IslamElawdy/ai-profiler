import SwiftUI
import ProfilerBarCore

struct UsageView: View {
    @State var report: UsageReport?
    var preview = false
    @State private var loading = false
    @State private var failed = false
    @State private var byCost = false
    @AppStorage(UsageInterval.key) private var seconds = UsageInterval.defaultSeconds

    @State private var collector: CollectorProcess?

    private func stop() {
        collector?.onUsage = nil
        collector?.onExit = nil
        collector?.stop()
        collector = nil
        loading = false
    }

    private func refresh() {
        guard !loading else { return }
        if collector == nil {
            let process = CollectorProcess(command: .resolve())
            process.onUsage = { next in
                loading = false
                failed = next == nil
                if let next { report = next }
            }
            process.onExit = { _, _ in
                stop()
                failed = true
            }
            do {
                try process.start()
                collector = process
            } catch {
                failed = true
                return
            }
        }
        loading = true
        collector?.refresh()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Usage by tool").font(.title2.bold())
                    if let report {
                        Text("\(seconds == 0 ? "Manual" : "Updated") · \(Date(timeIntervalSince1970: report.asOf / 1000).formatted(date: .abbreviated, time: .standard))")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("Auto-scan (s)").foregroundStyle(.secondary)
                    UsageIntervalControl()
                }
                Divider().frame(height: 20)
                Text("Compare").foregroundStyle(.secondary)
                Picker("Bar share", selection: $byCost) {
                    Text("Tokens").tag(false)
                    Text("Cost").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 132)
                Button { refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("Refresh usage").keyboardShortcut("r").disabled(loading)
            }
            if let report {
                matrix(report)
            } else {
                VStack(spacing: 12) {
                    if loading { ProgressView() }
                    Text(loading ? "Reading local usage…" : "No report available")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text("≈ Includes estimates     — No data     •     Tokens include cache usage. Costs are in USD.")
                Spacer()
                if loading && report == nil { ProgressView().controlSize(.small) }
                if failed { Text(seconds == 0 ? "Refresh failed" : "Retrying…").foregroundStyle(.orange) }
                else if let skipped = report?.skipped, skipped > 0 {
                    Text("\(skipped) unreadable items").foregroundStyle(.orange)
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 820, height: 548)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { if !preview { refresh() } }
        .task(id: seconds) {
            let interval = seconds
            guard !preview, interval > 0, UsageInterval.range.contains(interval) else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                guard !Task.isCancelled else { return }
                refresh()
            }
        }
        .onDisappear { stop() }
    }

    private func matrix(_ report: UsageReport) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                Text("AI tool").frame(width: 148, alignment: .leading)
                ForEach(report.periods, id: \.label) { period in
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(period.label)
                        let first = Date(timeIntervalSince1970: period.start / 1000)
                        let last = Date(timeIntervalSince1970: report.asOf / 1000)
                        let format = Date.FormatStyle().month(.abbreviated).day()
                        Text(first.formatted(format) + (Calendar.current.isDate(first, inSameDayAs: last) ? "" : " – " + last.formatted(format)))
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(width: 188, alignment: .trailing)
                }
            }.font(.headline).frame(height: 52)
            ForEach(report.periods.first?.rows ?? [], id: \.tool) { tool in
                Divider()
                let tint = color(tool.tool)
                GridRow {
                    HStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 10, height: 10)
                        Text(tool.tool).fontWeight(.medium)
                    }.frame(width: 148, alignment: .leading)
                    ForEach(report.periods, id: \.label) { period in
                        if let row = period.rows.first(where: { $0.tool == tool.tool }) {
                            cell(row, total: period.total, tint: tint)
                        }
                    }
                }.frame(height: 71)
            }
            Divider()
            GridRow {
                Text("All tools").font(.headline).frame(width: 148, alignment: .leading)
                ForEach(report.periods, id: \.label) { period in
                    cell(period.total, total: nil, tint: .primary)
                }
            }.frame(height: 62)
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
    }

    private func color(_ name: String) -> Color {
        switch name {
        case "Claude Code": .orange
        case "Codex": .blue
        case "ChatGPT": .teal
        default: .purple
        }
    }

    private func cell(_ row: UsageReport.Row, total: UsageReport.Row?, tint: Color) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            if row.observed {
                let money = row.costUsd > 0 && row.costUsd < 0.01 ? "<$0.01" : "$" + row.costUsd.formatted(.number.precision(.fractionLength(2)))
                Text(row.tokens == 0 ? "—" : (row.estimatedTokens ? "≈ " : "") + row.tokens.formatted())
                    .font(.system(size: total == nil ? 17 : 15, weight: .semibold))
                Text((row.estimatedCost ? "≈ " : "") + money).foregroundStyle(.secondary)
                if let total {
                    let part = byCost ? row.costUsd : Double(row.tokens)
                    let whole = byCost ? total.costUsd : Double(total.tokens)
                    let share = whole > 0 ? min(1, part / whole) : 0
                    Capsule().fill(.quaternary).frame(width: 142, height: 4)
                        .overlay(alignment: .leading) {
                            Capsule().fill(tint).frame(width: share > 0 ? max(3, 142 * share) : 0)
                        }.padding(.top, 3)
                        .help(share.formatted(.percent.precision(.fractionLength(1))) + (byCost ? " of cost" : " of tokens"))
                }
            } else { Text("—").foregroundStyle(.secondary) }
        }.monospacedDigit().frame(width: 188, alignment: .trailing)
    }
}

struct UsageIntervalControl: View {
    @AppStorage(UsageInterval.key) private var seconds = UsageInterval.defaultSeconds
    @State private var draft = ""
    @FocusState private var editing: Bool

    private func commit() {
        if let value = UsageInterval.parse(draft) { seconds = value }
        draft = String(seconds)
    }

    var body: some View {
        HStack(spacing: 5) {
            TextField("Seconds", text: $draft)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 62)
                .focused($editing)
                .onSubmit { commit(); editing = false }
                .onChange(of: editing) { _, focused in if !focused { commit() } }
                .onAppear { draft = String(seconds) }
                .onChange(of: seconds) { _, value in draft = String(value) }
                .accessibilityLabel("Auto-scan interval in seconds")
            Stepper("Auto-scan interval", value: $seconds, in: UsageInterval.range)
                .labelsHidden()
            Button {
                editing = false
                draft = String(UsageInterval.defaultSeconds)
                seconds = UsageInterval.defaultSeconds
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.borderless)
            .help("Reset to 5 seconds")
            .accessibilityLabel("Reset to 5 seconds")
        }
        .help("Enter whole seconds and press Return. Use 0 for manual refresh only.")
    }
}
