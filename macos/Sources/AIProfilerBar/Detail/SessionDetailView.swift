import ProfilerBarCore
import SwiftUI

/// One session in full: the live header from the snapshot stream, and below
/// it the same tabs the terminal UI has, rendered from the same profile
/// artifact the CLI builds.
struct SessionDetailView: View {
    let sessionId: String
    /// Set by `--render-png --tab <name>` so a screenshot can pick a tab.
    var initialTab: Tab = .overview
    /// Set by `--render-png --turn <n>`, for a screenshot of an expanded turn.
    var initialTurn: Int?
    @Environment(LiveStore.self) private var store
    @State private var tab: Tab?
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue
    /// Set when a Task call is opened from the Tools tab, so the Subagents tab
    /// can scroll to that subagent instead of making the reader find it.
    @State private var focusedSubagent: String?
    @State private var showingInfo = false

    enum Tab: String, CaseIterable, Identifiable {
        case overview, tools, model, timeline, context, hooks, subagents, processes

        var id: String { rawValue }

        var label: String {
            switch self {
            case .overview: "Overview"
            case .tools: "Tools"
            case .model: "Model"
            case .timeline: "Timeline"
            case .context: "Context"
            case .hooks: "Hooks"
            case .subagents: "Subagents"
            case .processes: "Processes"
            }
        }

        var symbol: String {
            switch self {
            case .overview: "chart.pie"
            case .tools: "wrench.and.screwdriver"
            case .model: "brain"
            case .timeline: "list.bullet.indent"
            case .context: "chart.xyaxis.line"
            case .hooks: "bolt"
            case .subagents: "person.2"
            case .processes: "cpu"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            body(for: store.profiles[sessionId])
        }
        .frame(minWidth: 880, minHeight: 520)
        .navigationTitle(store.session(id: sessionId)?.displayTitle ?? "Session")
        .toolbar { toolbarItems }
        .onAppear {
            store.beginWatching()
            store.beginProfile(id: sessionId)
        }
        .onDisappear {
            store.endWatching()
            store.endProfile(id: sessionId)
        }
    }

    // MARK: Header

    /// What this session is and what it cost, kept to what one reads at a
    /// glance: state, title, project, and four figures. The session id, full
    /// path, start time, turns and requests are one click away in
    /// `SessionInfoView` (the toolbar's ⓘ); the actions live in the window
    /// toolbar. The terminal UI's header (src/tui/App.tsx) still shows every
    /// field inline.
    @ViewBuilder
    private var header: some View {
        let live = store.session(id: sessionId)
        let profile = loadedProfile

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let live {
                    StateDot(state: live.state)
                    Text(live.state.label.capitalized).foregroundStyle(live.state.color)
                    SourceBadge(source: live.source)
                    if let activity = live.activity { ActivityText(activity: activity) }
                }
                Spacer()
                if let live, live.state.isLive, let usage = live.detailUsageLabel(cpu: CPUScale(rawValue: cpuScale) ?? .default) {
                    Text(usage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .font(.system(size: 12, weight: .medium))

            VStack(alignment: .leading, spacing: 3) {
                Text(live?.displayTitle ?? profile?.session.title ?? sessionId)
                    .font(.title3.bold())
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let project = profile?.session.projectPath ?? live?.cwd {
                        Text(URL(fileURLWithPath: project).lastPathComponent).help(project)
                    }
                    if let branch = profile?.session.gitBranch {
                        Text("·")
                        Label(branch, systemImage: "arrow.trianglehead.branch").labelStyle(.titleAndIcon)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 24) {
                if let profile {
                    KeyValue(label: "Span", value: Format.ms(profile.timeline.spanMs))
                    KeyValue(label: "Tokens", value: live?.tokenLabel ?? Format.tokens(profile.tokens.totals.total))
                    KeyValue(
                        label: "Cost",
                        value: live?.costLabel ?? profile.cost.map { Format.usd($0.totalCostUSD) } ?? "—",
                        help: live?.estimate?.explanation ?? (profile.cost == nil && profile.session.provider != "codex"
                            ? "Claude Code records the cost when the session exits, so a running or killed session has none."
                            : nil)
                    )
                    KeyValue(label: "Model", value: profile.session.models.map(Format.model).joined(separator: ", "))
                } else if let live {
                    KeyValue(label: "Tokens", value: live.tokenLabel)
                    KeyValue(label: "Context", value: live.contextTokens.map(Format.tokens) ?? "—")
                }
                if let live, let released = store.releaseHistory.record(for: live) {
                    KeyValue(label: "Ended", value: released.title, help: released.explanation)
                }
                Spacer()
            }

            if let profile, profile.session.provider != "codex" { ToolTimingCaveat(profile: profile, hooksInstalled: store.snapshot?.hooksInstalled ?? true) }

            Picker("", selection: Binding(get: { tab ?? initialTab }, set: { tab = $0 })) {
                ForEach(Tab.allCases) { tab in
                    Label(tab.label, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(16)
    }

    // MARK: Toolbar

    /// Rebuild, info, the one action people come for, and everything else
    /// behind ⋯ — the same list as the popover row's menu.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        let live = store.session(id: sessionId)
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                store.reloadProfile(id: sessionId)
            } label: {
                Label("Rebuild", systemImage: "arrow.clockwise")
            }
            .help("Rebuild the profile now")

            Button {
                showingInfo.toggle()
            } label: {
                Label("Info", systemImage: "info.circle")
            }
            .help("Session details")
            .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
                SessionInfoView(sessionId: sessionId, profile: loadedProfile, live: live)
            }

            if let live {
                Button(live.state.isLive ? "Go to Chat" : "Resume Chat", systemImage: "arrow.up.forward.app") {
                    Actions.goToChat(live)
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.bordered)

                Menu {
                    SessionMenuItems(
                        session: live,
                        release: live.state.isLive && live.pid != nil ? { store.release(live) } : nil,
                        includesGoToChat: false
                    )
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
        }
    }

    private var loadedProfile: Profile? {
        if case .loaded(let profile) = store.profiles[sessionId] { return profile }
        return nil
    }

    // MARK: Tabs

    @ViewBuilder
    private func body(for state: LiveStore.ProfileState?) -> some View {
        // Measured by the app, so it needs no profile.
        if tab ?? initialTab == .processes {
            ProcessesTab(session: store.session(id: sessionId))
        } else {
            profileTab(for: state)
        }
    }

    @ViewBuilder
    private func profileTab(for state: LiveStore.ProfileState?) -> some View {
        switch state {
        case .loaded(let profile):
            switch tab ?? initialTab {
            case .overview: OverviewTab(profile: profile, selectTab: { tab = $0 })
            case .tools:
                ToolsTab(profile: profile, openSubagent: { agentId in
                    focusedSubagent = agentId
                    tab = .subagents
                })
            case .model: ModelTab(profile: profile)
            case .timeline: TimelineTab(profile: profile, initialExpanded: initialTurn)
            case .context: ContextTab(profile: profile)
            case .hooks: HooksTab(profile: profile)
            case .subagents: SubagentsTab(profile: profile, focused: focusedSubagent)
            case .processes: ProcessesTab(session: store.session(id: sessionId))
            }
        case .failed(let message):
            EmptyTabNote(symbol: "exclamationmark.triangle", text: message)
        default:
            VStack(spacing: 10) {
                ProgressView()
                Text("Building the profile…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
