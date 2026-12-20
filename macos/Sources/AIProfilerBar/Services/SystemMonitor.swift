import Foundation
import Observation
import ProfilerBarCore

/// The whole Mac's memory, CPU and GPU, and every program's share of them.
/// Measures every 2 seconds, and only while the "This Mac" card or the
/// Programs window is on screen; the programs only while the window is.
@MainActor
@Observable
final class SystemMonitor {
    static let shared = SystemMonitor()
    /// One minute of history at one sample every 2 seconds.
    nonisolated static let historyLength = 30
    private static let interval: TimeInterval = 2

    private(set) var memory: MemoryTotals?
    private(set) var pressure: MemoryPressure = .normal
    private(set) var cpuPct: Double?
    private(set) var gpuPct: Double?
    private(set) var memoryHistory = RecentValues(capacity: historyLength)
    private(set) var cpuHistory = RecentValues(capacity: historyLength)
    private(set) var gpuHistory = RecentValues(capacity: historyLength)
    private(set) var programs: ProgramList?

    @ObservationIgnored private var cardWatchers = 0
    @ObservationIgnored private var programWatchers = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTicks: CPUTicks?
    @ObservationIgnored private var sampler = ProgramSampler()

    func beginWatching(programs: Bool) {
        if programs {
            programWatchers += 1
            // CPU needs two samples; the second follows in a second rather
            // than a whole interval, so the column fills in quickly.
            if programWatchers == 1 {
                samplePrograms()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.programWatchers > 0 else { return }
                    self.samplePrograms()
                }
            }
        } else {
            cardWatchers += 1
        }
        guard timer == nil else { return }
        sampleTotals()
        // The CPU figure needs a second reading: a second later, not a whole
        // interval, so the ring fills while the popover is still being read.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.timer != nil else { return }
            self.sampleTotals()
        }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func endWatching(programs: Bool) {
        if programs {
            programWatchers = max(0, programWatchers - 1)
            if programWatchers == 0 {
                // A later window starts over rather than averaging over the
                // minutes it was closed.
                sampler = ProgramSampler()
                self.programs = nil
            }
        } else {
            cardWatchers = max(0, cardWatchers - 1)
        }
        guard cardWatchers == 0, programWatchers == 0 else { return }
        timer?.invalidate()
        timer = nil
        // Nothing carries over to the next look: the history would join
        // glances hours apart into one "last minute", and the CPU figure
        // would show the last glance's until the first new interval ends.
        lastTicks = nil
        cpuPct = nil
        memoryHistory = RecentValues(capacity: Self.historyLength)
        cpuHistory = RecentValues(capacity: Self.historyLength)
        gpuHistory = RecentValues(capacity: Self.historyLength)
    }

    /// Two samples a second apart, for `--render-png`.
    func sampleForPreview() {
        sampleTotals()
        samplePrograms()
        Thread.sleep(forTimeInterval: 1)
        sampleTotals()
        samplePrograms()
    }

    private func tick() {
        sampleTotals()
        if programWatchers > 0 { samplePrograms() }
    }

    private func sampleTotals() {
        if let memory = SystemTotalsReader.memory() {
            self.memory = memory
            memoryHistory.append(memory.fraction * 100)
        }
        pressure = SystemTotalsReader.pressure()
        let ticks = SystemTotalsReader.cpuTicks()
        if let ticks, let lastTicks, let busy = CPUTicks.busyPercent(from: lastTicks, to: ticks) {
            cpuPct = busy
            cpuHistory.append(busy)
        }
        lastTicks = ticks
        gpuPct = GPUTime.utilization()
        if let gpuPct { gpuHistory.append(gpuPct) }
    }

    private func samplePrograms() {
        let gpu = GPUTime.byProcess()
        programs = sampler.sample(
            table: SystemProcesses.table(),
            at: Date(),
            counters: { SystemProcesses.counters(pid: $0, gpuNs: gpu[$0] ?? 0) },
            path: SystemProcesses.path(pid:),
            responsible: SystemProcesses.responsiblePid(pid:)
        )
    }
}
