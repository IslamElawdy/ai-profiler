import ApplicationServices
import ProfilerBarCore
import ServiceManagement
import SwiftUI

extension AutoReleaser.Scope {
    var label: String {
        switch self {
        case .cli: "Terminal only"
        case .all: "All"
        }
    }
}

struct SettingsView: View {
    /// One checkbox of "Menu bar": adds or removes its value from the stored set.
    private func shows(_ metric: MenuBarMetric) -> Binding<Bool> {
        Binding(
            get: { MenuBarSelection.decode(menuBarMetrics).contains(metric) },
            set: { on in
                var metrics = MenuBarSelection.decode(menuBarMetrics)
                if on { metrics.insert(metric) } else { metrics.remove(metric) }
                menuBarMetrics = MenuBarSelection.encode(metrics)
            }
        )
    }

    @AppStorage(SettingsKey.menuBarMetrics) private var menuBarMetrics = MenuBarSelection.encode(MenuBarSelection.default)
    @AppStorage(SettingsKey.cpuScale) private var cpuScale = CPUScale.default.rawValue
    @AppStorage(SettingsKey.showThisMac) private var showThisMac = true
    @AppStorage(SettingsKey.notifyFinished) private var notifyFinished = true
    @AppStorage(SettingsKey.notifyPermission) private var notifyPermission = true
    @AppStorage(SettingsKey.finishedThresholdSeconds) private var finishedThreshold = 60.0
    @AppStorage(SettingsKey.autoRelease) private var autoRelease = false
    @AppStorage(SettingsKey.autoReleaseIdleSeconds) private var autoReleaseIdleSeconds = AutoReleaser.Policy.default.minimumIdleDuration
    @AppStorage(SettingsKey.autoReleaseMinimumRssMb) private var autoReleaseMinimumRssMb = AutoReleaser.Policy.default.minimumRssMb
    @AppStorage(SettingsKey.autoReleaseScope) private var autoReleaseScope = AutoReleaser.Policy.default.scope
    @AppStorage(SettingsKey.notifyAutoRelease) private var notifyAutoRelease = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage("chatGPTLive") private var chatGPTLive = false
    @AppStorage("claudeLive") private var claudeLive = false
    @AppStorage("chatGPTRateModel") private var chatGPTRateModel = "gpt-6.2-sol"
    @AppStorage("claudeRateModel") private var claudeRateModel = "claude-sonnet-4-6"
    @AppStorage("chatGPTSpeed") private var chatGPTSpeed = 25
    @AppStorage("claudeSpeed") private var claudeSpeed = 25
    @AppStorage("chatGPTPrompt") private var chatGPTPrompt = 100
    @AppStorage("claudePrompt") private var claudePrompt = 100
    @State private var loginError: String?
    @Environment(LiveStore.self) private var store

    var body: some View {
        Form {
            Section("Usage by tool") {
                LabeledContent("Auto-scan (s)") { UsageIntervalControl() }
                Text("Set the interval in whole seconds. Enter 0 for manual refresh only.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Live chat monitoring") {
                Toggle("Monitor ChatGPT on Mac and in browsers", isOn: $chatGPTLive)
                    .onChange(of: chatGPTLive) { _, enabled in
                        if enabled { requestChatGPTAccess() }
                    }
                Toggle("Monitor Claude on Mac and in browsers", isOn: $claudeLive)
                    .onChange(of: claudeLive) { _, enabled in
                        if enabled { requestChatGPTAccess() }
                    }
                if chatGPTLive || claudeLive {
                    LabeledContent("Status", value: store.chatGPTStatus)
                    if !AXIsProcessTrusted() {
                        Button("Open Accessibility Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
                Text("Uses Accessibility for response timing and input length. No message text is saved. Claude Code uses its own logs automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if chatGPTLive {
                Section("ChatGPT estimates") {
                    Picker("API reference", selection: $chatGPTRateModel) {
                        Text("GPT-6.3 Astra").tag("gpt-6.3-astra")
                        Text("GPT-6.2 Sol").tag("gpt-6.2-sol")
                        Text("GPT-6.1 Terra").tag("gpt-6.1-terra")
                        Text("GPT-6 Luna").tag("gpt-6-luna")
                    }
                    assumptions(speed: $chatGPTSpeed, prompt: $chatGPTPrompt)
                }
            }
            if claudeLive {
                Section("Claude chat estimates") {
                    Picker("API reference", selection: $claudeRateModel) {
                        Text("Sonnet 4.6").tag("claude-sonnet-4-6")
                        Text("Sonnet 5.5").tag("claude-sonnet-5-5")
                        Text("Opus 4.6").tag("claude-opus-4-6")
                        Text("Opus 5.5").tag("claude-opus-5-5")
                        Text("Haiku 4.5").tag("claude-haiku-4-5")
                    }
                    assumptions(speed: $claudeSpeed, prompt: $claudePrompt)
                }
            }
            Section("Menu bar") {
                ForEach(MenuBarMetric.allCases) { metric in
                    Toggle(metric.label, isOn: shows(metric))
                }
                Picker("Count CPU", selection: $cpuScale) {
                    ForEach(CPUScale.allCases) { scale in
                        Text(scale.label).tag(scale.rawValue)
                    }
                }
                Text(CPUScale.explanation(cores: CPUScale.cores)
                    + " Applies to the menu bar, the session list and the session window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("""
                macOS hides menu bar items when the bar runs out of room, without saying so.                 If the icon is missing, uncheck every value, quit another menu bar app, or open                 the session window with: open -a "AI Profiler"
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                Toggle("When Claude needs approval", isOn: $notifyPermission)
                Toggle("When an AI session finishes a long run", isOn: $notifyFinished)
                if notifyFinished {
                    Picker("Long run means at least", selection: $finishedThreshold) {
                        Text("30 seconds").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("5 minutes").tag(300.0)
                    }
                }
                Text("Approval alerts need the profiler hooks: ai-profiler install-hooks")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Memory") {
                Toggle("Free idle sessions automatically", isOn: $autoRelease)
                if autoRelease {
                    Picker("After idle for", selection: $autoReleaseIdleSeconds) {
                        ForEach(AutoReleaser.Policy.idleDurationOptions, id: \.self) { Text(idleLabel($0)).tag($0) }
                    }
                    Picker("Only if using at least", selection: $autoReleaseMinimumRssMb) {
                        ForEach(AutoReleaser.Policy.minimumRssMbOptions, id: \.self) { Text(rssLabel($0)).tag($0) }
                    }
                    Picker("Sessions", selection: $autoReleaseScope) {
                        ForEach(AutoReleaser.Scope.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Notify when a session is freed", isOn: $notifyAutoRelease)
                }
                Text("""
                Does what Free does once a session has sat idle for a while: quits its Claude Code \
                process and keeps the chat, to continue with claude --resume. Idle time counts while \
                this app runs, so turning this on can free sessions that are already idle that long. \
                Sessions with an open window are kept.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Show This Mac on the home page", isOn: $showThisMac)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                LabeledContent("Collector", value: store.command.description)
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .frame(height: 620)
    }

    @ViewBuilder
    private func assumptions(speed: Binding<Int>, prompt: Binding<Int>) -> some View {
        Stepper("Output · \(speed.wrappedValue) tokens/s", value: speed, in: 1...300)
        Stepper("Unknown input · \(prompt.wrappedValue) tokens", value: prompt, in: 0...10000, step: 25)
        Text("≈ uses these assumptions for this run, including earlier replies. API comparisons exclude subscription fees.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func requestChatGPTAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private func idleLabel(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute]
        return formatter.string(from: seconds) ?? Format.duration(seconds: seconds)
    }

    private func rssLabel(_ megabytes: Int) -> String {
        megabytes >= 1_000 ? "\(megabytes / 1_000) GB" : "\(megabytes) MB"
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Only works for the bundled app (scripts/bundle.sh): \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
