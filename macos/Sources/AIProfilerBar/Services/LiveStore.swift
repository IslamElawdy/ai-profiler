import AppKit
import Foundation
import Observation
import os
import ProfilerBarCore

/// The app's single source of truth: the latest snapshot from the collector,
/// and the collector's own health. Restarts the collector with backoff when
/// it dies, and polls fast only while someone is looking.
@MainActor
@Observable
final class LiveStore {
    enum Status: Equatable {
        case starting
        case running
        case failed(String)
    }

    enum ProfileState: Equatable {
        case loading
        case loaded(Profile)
        case failed(String)
    }

    private(set) var snapshot: LiveSnapshot?
    private(set) var chatGPTStatus = "Off"
    @ObservationIgnored private let chatGPTMonitor = ChatGPTMonitor()
    /// Full profiles for the sessions whose detail windows are open.
    private(set) var profiles: [String: ProfileState] = [:]
    private(set) var status: Status = .starting
    private(set) var lastCollectorError: String?
    /// Processes AI sessions left running, with what they use now.
    private(set) var leftovers: [MeasuredLeftover] = []
    /// Leftovers being ended: asked to quit, and forced to after 5 seconds.
    /// Each stays here until the first list after its end finished, so its
    /// row never offers End again for a process that is already gone.
    private(set) var ending: Set<String> = []
    @ObservationIgnored private var endFinished: Set<String> = []
    /// How the sessions this app ended were ended, so an ended row can say so.
    private(set) var releaseHistory = LiveStore.loadReleaseHistory()

    @ObservationIgnored private var collector: CollectorProcess?
    /// The Codex files last reported to the collector; nil until the running
    /// collector has been told, so a restarted one hears it again.
    @ObservationIgnored private var reportedOpenCodex: Set<String>?
    @ObservationIgnored private var restartDelay: TimeInterval = 1
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored let command = CollectorCommand.resolve()
    @ObservationIgnored private var openWindowAction: ((String, String?) -> Void)?
    @ObservationIgnored private var watchedProfiles: [String: Int] = [:]
    @ObservationIgnored private var profileRequests: [String: (activityAt: Double, at: Date)] = [:]
    @ObservationIgnored private var autoReleaser = AutoReleaser()
    @ObservationIgnored private var usageSampler = ProcessUsageSampler()
    @ObservationIgnored private var leftoverTracker = LeftoverTracker()
    @ObservationIgnored private var leftoverSampler = ProcessUsageSampler()

    /// One store per app. The AppKit delegate needs to reach it from outside
    /// the SwiftUI scene tree, to open the window on reopen and first launch.
    static let shared = LiveStore()

    init() {}

    /// A store frozen on one snapshot, for `--render-png`.
    /// Rendered to an image rather than shown: views that build only
    /// while on screen build at once.
    private(set) var isPreview = false

    init(preview: LiveSnapshot, profile: (id: String, value: Profile)? = nil) {
        isPreview = true
        snapshot = preview
        status = .running
        releaseHistory = ReleaseHistory()
        if let profile {
            profiles[profile.id] = .loaded(profile.value)
            watchedProfiles[profile.id] = 1
        }
    }

    /// For `--render-png --tab processes`: two measurements a second apart,
    /// so the tab has CPU to show and not only memory.
    func measureForPreview() {
        guard let snapshot else { return }
        _ = measured(snapshot)
        Thread.sleep(forTimeInterval: 1)
        self.snapshot = measured(snapshot)
    }

    private static let log = Logger(subsystem: "io.github.islamelawdy.ai-profiler", category: "LiveStore")
    private static let fastRateMs = 1_000
    private static let slowRateMs = 5_000
    /// A busy session re-parses its whole transcript per profile, so a detail
    /// window follows it at a slower beat than the snapshot stream.
    private static let profileRefreshInterval: TimeInterval = 3

    func start() {
        guard collector == nil else { return }
        chatGPTMonitor.start { [weak self] status in
            self?.chatGPTStatus = status
            self?.collector?.refresh()
        }
        let process = CollectorProcess(command: command)
        process.onMessage = { [weak self] message in self?.handle(message) }
        process.onExit = { [weak self] code, stderr in self?.collectorExited(code: code, stderr: stderr) }
        do {
            try process.start()
            collector = process
            reportedOpenCodex = nil
            process.setRate(milliseconds: watchers > 0 ? Self.fastRateMs : Self.slowRateMs)
        } catch {
            status = .failed("Could not start \(command.description): \(error.localizedDescription)")
            scheduleRestart()
        }
    }

    /// Called when a popover or detail window appears / disappears.
    func beginWatching() {
        watchers += 1
        if watchers == 1 {
            collector?.setRate(milliseconds: Self.fastRateMs)
            collector?.refresh()
        }
    }

    func endWatching() {
        watchers = max(0, watchers - 1)
        if watchers == 0 { collector?.setRate(milliseconds: Self.slowRateMs) }
    }

    /// SwiftUI's `openWindow` only exists inside a scene, so the menu bar
    /// label — the one view that is always rendered — hands it over here.
    func bindWindowOpener(_ action: @escaping (String, String?) -> Void) {
        openWindowAction = action
    }

    /// The way in when the menu bar icon is not reachable: macOS hides items
    /// when the bar is full, and says nothing about it.
    func openSessionsWindow() {
        openWindowAction?("sessions", nil)
        NSApp.activate()
    }

    func openUsageWindow() {
        openWindowAction?("usage", nil)
        NSApp.activate()
    }

    func openProgramsWindow() {
        openWindowAction?("programs", nil)
        NSApp.activate()
    }

    func openSessionWindow(id: String) {
        openWindowAction?("session", id)
        NSApp.activate()
    }

    func session(id: String) -> LiveSession? {
        snapshot?.sessions.first { $0.id == id }
    }

    /// Ends a live session's process, then asks the collector for a snapshot
    /// right away so the row moves to "Earlier today".
    func release(_ session: LiveSession) {
        performRelease(session, trigger: .manual) { result in
            if case .failure(let failure) = result { Actions.reportReleaseFailure(failure) }
        }
    }

    private func performRelease(
        _ session: LiveSession,
        trigger: ReleaseHistory.Record.Trigger,
        onResult: @escaping @MainActor (Result<Void, SessionRelease.Failure>) -> Void
    ) {
        guard let pid = session.pid, session.state.isLive else { return }
        let id = session.id
        Task.detached {
            let result = SessionRelease.release(pid: Int32(pid), sessionId: id)
            await MainActor.run {
                if case .success = result {
                    self.recordRelease(ReleaseHistory.Record(trigger: trigger, at: Date(), rssMb: session.rssMb), sessionId: id)
                }
                onResult(result)
                self.collector?.refresh()
            }
        }
    }

    /// Ends leftover processes and their children, all at once, then asks
    /// for a snapshot so the list catches up.
    func end(_ leftovers: [Leftover]) {
        let leftovers = leftovers.filter { !ending.contains($0.id) }
        guard !leftovers.isEmpty else { return }
        let ids = Set(leftovers.map(\.id))
        ending.formUnion(ids)
        // A session may have started below a leftover since it was listed.
        let sessions = Set((snapshot?.sessions ?? []).compactMap { $0.state.isLive ? $0.measuredPid : nil })
        // Not on the Swift task pool: each end waits up to 5 seconds.
        DispatchQueue.global(qos: .userInitiated).async {
            DispatchQueue.concurrentPerform(iterations: leftovers.count) { index in
                _ = ProcessEnd.endTree(
                    pid: leftovers[index].pid,
                    startedAt: leftovers[index].startedAt,
                    sparing: sessions
                )
            }
            Task { @MainActor in
                self.endFinished.formUnion(ids)
                self.collector?.refresh()
            }
        }
    }

    /// Releases the sessions that sat idle past the Memory settings' threshold.
    /// A failure gets no modal alert nobody asked for — it is logged, and the
    /// session just stays.
    private func releaseIdleSessions(in snapshot: LiveSnapshot) {
        let due = autoReleaser.sessionsToRelease(
            in: snapshot,
            policy: AutoReleaser.Policy(defaults: .standard),
            watched: Set(watchedProfiles.keys)
        )
        for session in due {
            performRelease(session, trigger: .auto) { [notifier] result in
                switch result {
                case .success: notifier.notifyReleased(session)
                case .failure(let failure): Self.log.error("Could not release idle session \(session.id, privacy: .public): \(String(describing: failure), privacy: .public)")
                }
            }
        }
    }

    private func recordRelease(_ record: ReleaseHistory.Record, sessionId: String) {
        var history = releaseHistory.pruned()
        history.add(record, sessionId: sessionId)
        releaseHistory = history
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: SettingsKey.releaseHistory)
        }
    }

    private static func loadReleaseHistory() -> ReleaseHistory {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.releaseHistory),
              let history = try? JSONDecoder().decode(ReleaseHistory.self, from: data)
        else { return ReleaseHistory() }
        return history.pruned()
    }

    /// Starts following one session's full profile — the same artifact the
    /// terminal UI renders. Refreshed as the session writes more transcript.
    func beginProfile(id: String) {
        watchedProfiles[id, default: 0] += 1
        if profiles[id] == nil {
            profiles[id] = .loading
            requestProfile(id: id)
        }
    }

    func endProfile(id: String) {
        guard let count = watchedProfiles[id] else { return }
        if count <= 1 {
            watchedProfiles.removeValue(forKey: id)
            profiles.removeValue(forKey: id)
            profileRequests.removeValue(forKey: id)
        } else {
            watchedProfiles[id] = count - 1
        }
    }

    func reloadProfile(id: String) {
        profiles[id] = .loading
        requestProfile(id: id)
    }

    private func requestProfile(id: String) {
        profileRequests[id] = (session(id: id)?.lastActivityAt ?? 0, Date())
        collector?.requestProfile(id: id)
    }

    /// Re-requests a watched profile once its session has written more.
    private func refreshWatchedProfiles(for next: LiveSnapshot) {
        let now = Date()
        for id in watchedProfiles.keys {
            let activityAt = next.sessions.first { $0.id == id }?.lastActivityAt ?? 0
            guard let last = profileRequests[id] else {
                requestProfile(id: id)
                continue
            }
            guard activityAt != last.activityAt,
                  now.timeIntervalSince(last.at) >= Self.profileRefreshInterval
            else { continue }
            requestProfile(id: id)
        }
    }

    private func handle(_ message: LiveMessage) {
        switch message {
        case .snapshot(let collected):
            let next = measured(collected)
            notifier.compare(previous: snapshot, next: next)
            refreshWatchedProfiles(for: next)
            releaseIdleSessions(in: next)
            snapshot = next
            status = .running
            restartDelay = 1
            lastCollectorError = nil
        case .profile(let id, let profile):
            guard watchedProfiles[id] != nil else { return }
            profiles[id] = .loaded(profile)
        case .profileError(let id, let message):
            guard watchedProfiles[id] != nil else { return }
            profiles[id] = .failed(message)
        case .error(let text):
            lastCollectorError = text
        }
    }

    /// The snapshot with CPU and memory measured here rather than by `ps`,
    /// before anything — the auto-release threshold included — reads them.
    private func measured(_ snapshot: LiveSnapshot) -> LiveSnapshot {
        let table = SystemProcesses.table()
        // Codex registers no pid; its codex process holds the session file open.
        var openFiles: [Int32: [String]] = [:]
        for entry in table where entry.name == "codex" {
            openFiles[entry.pid] = SystemProcesses.openFiles(pid: entry.pid)
        }
        let holders = SessionProcesses.holders(openFiles: openFiles)
        let open = Set(holders.keys)
        if open != reportedOpenCodex {
            collector?.reportOpenCodexFiles(open)
            reportedOpenCodex = open
        }
        let resolved = snapshot.withProcesses(holders: holders)
        let roots = Array(Set(resolved.sessions.compactMap { $0.state.isLive ? $0.measuredPid : nil }))
        // GPU time is read only while the menu bar shows it; unread, the
        // sampler reports it as unknown rather than as zero.
        let gpu = AppSettings.menuBarMetrics.contains(.gpu) ? GPUTime.byProcess() : nil
        let counters: (Int32) -> ProcessCounters? = { pid in
            SystemProcesses.counters(pid: pid, gpuNs: gpu.map { $0[pid] ?? 0 })
        }
        let now = Date()
        let usage = usageSampler.sample(roots: roots, table: table, at: now, counters: counters)

        let live = resolved.sessions.compactMap { session -> LeftoverTracker.Session? in
            guard session.state.isLive, let root = session.measuredPid else { return nil }
            return LeftoverTracker.Session(id: session.id, title: session.displayTitle, root: root)
        }
        let found = leftoverTracker.update(table: table, sessions: live, at: now)
        let leftoverUsage = leftoverSampler.sample(roots: found.map(\.pid), table: table, at: now, counters: counters)
        leftovers = found.map { MeasuredLeftover(leftover: $0, usage: leftoverUsage[$0.pid]) }
        // Read after the end finished: gone, or (it survived) offered again.
        if !endFinished.isEmpty {
            ending.subtract(endFinished)
            endFinished = []
        }
        return resolved.withUsage(usage)
    }

    private func collectorExited(code: Int32, stderr: String) {
        collector = nil
        let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        status = .failed(detail.isEmpty ? "Collector exited with status \(code)" : detail)
        scheduleRestart()
    }

    private func scheduleRestart() {
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.start()
        }
    }
}

/// A leftover process and what its tree uses now; no usage when the process
/// exited between reading the table and measuring it.
struct MeasuredLeftover: Identifiable {
    let leftover: Leftover
    let usage: TreeUsage?

    var id: String { leftover.id }
}
