import Foundation
import Testing
@testable import ProfilerBarCore

/// One session as the collector sends it; `cpu` and `rss` are the app's own measurements.
private func session(_ id: String, _ state: String, cpu: Double? = nil, rss: Int? = nil, gpu: Double? = nil) throws -> LiveSession {
    let cpuJSON = cpu.map { "\($0)" } ?? "null"
    let rssJSON = rss.map { "\($0)" } ?? "null"
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":{"tokens":0,"sessions":0},"sessions":[{"id":"\#(id)","title":null,"cwd":null,"source":"cli","state":"\#(state)","pid":null,"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":\#(cpuJSON),"rssMb":\#(rssJSON),"activity":null,"burn":[],"transcriptPath":null}]}"#
    guard case .snapshot(let snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        throw CocoaError(.coderReadCorrupt)
    }
    var session = snapshot.sessions[0]
    session.gpuPct = gpu
    return session
}

private func snapshot(today: String = #"{"tokens":0,"sessions":0}"#, sessions: [LiveSession]) throws -> LiveSnapshot {
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":\#(today),"sessions":[]}"#
    guard case .snapshot(var snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        throw CocoaError(.coderReadCorrupt)
    }
    snapshot.sessions = sessions
    return snapshot
}

private let all = Set(MenuBarMetric.allCases)

@Test func showsTheCheckedValuesInFixedOrder() throws {
    let snap = try snapshot(
        today: #"{"tokens":1234567,"sessions":3,"costUsd":0.5}"#,
        sessions: [
            try session("a", "busy", cpu: 100, rss: 2048, gpu: 12.0),
            try session("b", "waiting", cpu: 46, rss: 1127, gpu: 0.4),
            try session("c", "idle"),
            try session("d", "ended", gpu: 80),
        ]
    )
    #expect(MenuBarText.make(snapshot: snap, metrics: all)
        == "2 · 1.2M · $0.50 · CPU 146% · 3.1 GB · GPU 12%")
}

@Test func nothingCheckedIsIconOnly() throws {
    let snap = try snapshot(sessions: [session("a", "busy", cpu: 10, rss: 100, gpu: 5)])
    #expect(MenuBarText.make(snapshot: snap, metrics: []) == nil)
}

@Test func noSnapshotIsIconOnly() {
    #expect(MenuBarText.make(snapshot: nil, metrics: all) == nil)
}

@Test func leavesOutCpuAndMemoryWithoutLiveFigures() throws {
    let snap = try snapshot(sessions: [
        try session("a", "idle"),
        try session("b", "ended", cpu: 50, rss: 900, gpu: 30),
    ])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu, .memory, .gpu]) == nil)
}

@Test func sumsOnlyTheSessionsThatHaveAFigure() throws {
    let snap = try snapshot(sessions: [
        try session("a", "idle", cpu: 30),
        try session("b", "busy"),
    ])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu]) == "CPU 30%")
}

@Test func countsANestedSessionOnceInTheTotals() throws {
    var outer = try session("a", "busy", cpu: 150, rss: 3000, gpu: 20)
    var inner = try session("b", "busy", cpu: 100, rss: 1000, gpu: 20)
    outer.insideAnotherSession = false
    inner.insideAnotherSession = true
    let snap = try snapshot(sessions: [outer, inner])
    // The outer tree already holds the inner session's processes.
    #expect(MenuBarText.make(snapshot: snap, metrics: [.sessions, .cpu, .memory, .gpu]) == "2 · CPU 150% · 2.9 GB · GPU 20%")
}

@Test func countsASharedProcessOnceInTheTotals() throws {
    var first = try session("a", "busy", cpu: 40, rss: 500)
    var second = try session("b", "idle", cpu: 40, rss: 500)
    var claude = try session("c", "idle", cpu: 10, rss: 100)
    first.measuredPid = 500
    second.measuredPid = 500
    claude.measuredPid = 100
    let snap = try snapshot(sessions: [first, second, claude])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu, .memory]) == "CPU 50% · 600 MB")
}

@Test func leavesOutCostThePopoverWouldNotShow() throws {
    let snap = try snapshot(today: #"{"tokens":10,"sessions":1,"costUsd":null}"#, sessions: [])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cost]) == nil)
}

@Test func leavesOutAnUnreadableGpu() throws {
    let snap = try snapshot(sessions: [session("a", "busy", cpu: 10)])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.gpu]) == nil)
}

@Test func formatsMemory() {
    #expect(Format.memory(mb: 850) == "850 MB")
    #expect(Format.memory(mb: 1024) == "1.0 GB")
    #expect(Format.memory(mb: 3174) == "3.1 GB")
    #expect(Format.memory(mb: 12_288) == "12 GB")
}

@Test func roundTripsTheSelection() {
    #expect(MenuBarSelection.decode(MenuBarSelection.encode([.gpu, .sessions])) == [.gpu, .sessions])
    #expect(MenuBarSelection.encode([.gpu, .sessions]) == "sessions,gpu")
    #expect(MenuBarSelection.decode("sessions,future") == [.sessions])
    #expect(MenuBarSelection.decode("") == [])
}

@Test func migratesTheOldSingleChoice() {
    #expect(MenuBarSelection.migrated(fromLegacyStyle: "tokensAndCount") == [.sessions, .tokens])
    #expect(MenuBarSelection.migrated(fromLegacyStyle: "tokens") == [.tokens])
    #expect(MenuBarSelection.migrated(fromLegacyStyle: "count") == [.sessions])
    #expect(MenuBarSelection.migrated(fromLegacyStyle: "iconOnly") == [])
    #expect(MenuBarSelection.migrated(fromLegacyStyle: nil) == MenuBarSelection.default)
    #expect(MenuBarSelection.migrated(fromLegacyStyle: "garbage") == MenuBarSelection.default)
}

@Test func readsTheCreatorsPid() {
    #expect(GPUTime.pid(fromCreator: "pid 2159, Claude") == 2159)
    #expect(GPUTime.pid(fromCreator: "garbage") == nil)
}

@Test func sumsAProcessesGpuTime() {
    let usage: [[String: Any]] = [["accumulatedGPUTime": 5], ["accumulatedGPUTime": 7], ["API": "Metal"]]
    #expect(GPUTime.accumulatedNs(appUsage: usage) == 12)
}

@Test func showsCPUAsAShareOfTheWholeMac() throws {
    let snap = try snapshot(sessions: [
        try session("a", "busy", cpu: 300, rss: 500),
        try session("b", "idle", cpu: 100, rss: 100),
    ])
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu], cpu: .perCore, cores: 10) == "CPU 400%")
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu], cpu: .wholeMac, cores: 10) == "CPU 40%")
    #expect(MenuBarText.make(snapshot: snap, metrics: [.cpu], cpu: .wholeMac, cores: 8) == "CPU 50%")
}

@Test func cpuScaleNamesWhatOneHundredPercentMeans() {
    #expect(CPUScale.perCore.label == "Per core")
    #expect(CPUScale.wholeMac.label == "Whole Mac")
    #expect(CPUScale.explanation(cores: 10)
        == "Per core: 100% is one core, like Activity Monitor. Whole Mac: 100% is all 10 cores.")
    #expect(CPUScale(rawValue: "nonsense") == nil)
    #expect(CPUScale.default == .perCore)
    #expect(CPUScale.wholeMac.percent(250, cores: 0) == 250)
}

@Test func theAIShareCountsLiveSessionsOnly() throws {
    let live = try session("a", "busy", cpu: 120, rss: 1_000)
    let other = try session("b", "idle", cpu: 30, rss: 434)
    let ended = try session("c", "ended", cpu: 500, rss: 9_000)
    let snap = try snapshot(sessions: [live, other, ended])
    #expect(ThisMacText.aiShare(snapshot: snap, scale: .perCore, cores: 10) == "AI sessions 1.4 GB · CPU 150%")
    #expect(ThisMacText.aiShare(snapshot: snap, scale: .wholeMac, cores: 10) == "AI sessions 1.4 GB · CPU 15%")
    #expect(ThisMacText.aiShare(snapshot: try snapshot(sessions: [ended]), scale: .perCore, cores: 10) == "No AI session running")
    #expect(ThisMacText.aiShare(snapshot: nil, scale: .perCore, cores: 10) == "No AI session running")
}

@Test func aGaugeShowsAWholePercentOrADash() {
    #expect(ThisMacText.percent(23.4) == "23%")
    #expect(ThisMacText.percent(nil) == "–")
}

@Test func liveSessionsNotYetMeasuredAreNotNone() throws {
    let snap = try snapshot(sessions: [try session("a", "busy")])
    #expect(ThisMacText.aiShare(snapshot: snap, scale: .perCore, cores: 10) == "AI sessions –")
}
