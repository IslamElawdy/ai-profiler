import Foundation
import Testing
@testable import ProfilerBarCore

/// One session as the collector sends it.
private func session(_ id: String, source: String, state: String, pid: Int? = nil, file: String? = nil) -> String {
    let pidJSON = pid.map { "\($0)" } ?? "null"
    let pathJSON = file.map { #""/Users/me/.codex/sessions/2026/12/20/\#($0)""# } ?? "null"
    return #"{"id":"\#(id)","title":null,"cwd":null,"source":"\#(source)","state":"\#(state)","pid":\#(pidJSON),"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":null,"rssMb":null,"activity":null,"burn":[],"transcriptPath":\#(pathJSON)}"#
}

private func snapshot(_ sessions: [String]) throws -> LiveSnapshot {
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":{"tokens":0,"sessions":0},"sessions":[\#(sessions.joined(separator: ","))]}"#
    guard case .snapshot(let snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        throw CocoaError(.coderReadCorrupt)
    }
    return snapshot
}

private let rolloutA = "rollout-2026-12-20T10-00-00-aaaa.jsonl"
private let rolloutB = "rollout-2026-12-20T11-00-00-bbbb.jsonl"

@Test func codexSessionGetsTheProcessHoldingItsFile() throws {
    let snap = try snapshot([session("c", source: "codex", state: "busy", file: rolloutA)])
    let resolved = snap.withProcesses(holders: [rolloutA: 500])
    #expect(resolved.sessions[0].measuredPid == 500)
    // Controls never act on a shared codex process.
    #expect(resolved.sessions[0].pid == nil)
}

@Test func openCodexSessionIsIdle() throws {
    let snap = try snapshot([
        session("open", source: "codex", state: "ended", file: rolloutA),
        session("closed", source: "codex", state: "ended", file: rolloutB),
    ])
    let resolved = snap.withProcesses(holders: [rolloutA: 500])
    #expect(resolved.sessions[0].state == .idle)
    #expect(resolved.sessions[1].state == .ended)
    #expect(resolved.sessions[1].measuredPid == nil)
}

@Test func endedClaudeSessionStaysEnded() throws {
    let snap = try snapshot([
        session("live", source: "cli", state: "busy", pid: 100),
        session("gone", source: "cli", state: "ended", pid: 101, file: rolloutA),
    ])
    let resolved = snap.withProcesses(holders: [rolloutA: 101])
    #expect(resolved.sessions[0].measuredPid == 100)
    #expect(resolved.sessions[1].state == .ended)
    #expect(resolved.sessions[1].measuredPid == nil)
}

@Test func codexWithoutFileIsUnmeasured() throws {
    let snap = try snapshot([session("c", source: "codex", state: "busy")])
    let resolved = snap.withProcesses(holders: [rolloutA: 500])
    #expect(resolved.sessions[0].measuredPid == nil)
    #expect(resolved.sessions[0].state == .busy)
}

@Test func sessionsOnOneProcessAreShared() throws {
    let snap = try snapshot([
        session("a", source: "codex", state: "busy", file: rolloutA),
        session("b", source: "codex", state: "ended", file: rolloutB),
        session("claude", source: "cli", state: "idle", pid: 100),
    ])
    let resolved = snap.withProcesses(holders: [rolloutA: 500, rolloutB: 500])
    #expect(resolved.sessions[0].sharesProcess == true)
    #expect(resolved.sessions[1].sharesProcess == true)
    #expect(resolved.sessions[2].sharesProcess == false)
}

@Test func holdersPickTheLowestPidAndOnlyRollouts() {
    let holders = SessionProcesses.holders(openFiles: [
        700: ["/x/\(rolloutA)", "/x/other.jsonl", "/x/rollout-notes.txt"],
        600: ["/private/x/\(rolloutA)"],
        800: ["/y/\(rolloutB)"],
    ])
    #expect(holders == [rolloutA: 600, rolloutB: 800])
}

@Test func usageFollowsTheMeasuredPid() throws {
    let snap = try snapshot([session("c", source: "codex", state: "busy", file: rolloutA)])
    let measured = snap.withProcesses(holders: [rolloutA: 500])
        .withUsage([500: TreeUsage(cpuPct: 12, memoryMb: 300)])
    #expect(measured.sessions[0].cpuPct == 12)
    #expect(measured.sessions[0].rssMb == 300)
}

@Test func usageLabelSaysWhenTheProcessIsShared() throws {
    let snap = try snapshot([
        session("a", source: "codex", state: "busy", file: rolloutA),
        session("b", source: "codex", state: "busy", file: rolloutB),
        session("claude", source: "cli", state: "busy", pid: 100),
    ])
    let measured = snap.withProcesses(holders: [rolloutA: 500, rolloutB: 500])
        .withUsage([500: TreeUsage(cpuPct: 12.4, memoryMb: 512), 100: TreeUsage(cpuPct: 3, memoryMb: 90)])
    #expect(measured.sessions[0].usageLabel == "CPU 12% · 0.1 cores · 512 MB · shared")
    #expect(measured.sessions[2].usageLabel == "CPU 3% · 0.0 cores · 90 MB")
    #expect(snap.sessions[2].usageLabel == nil)
}

@Test func openCodexCommandListsTheFileNamesSorted() throws {
    let line = CollectorProcess.codexOpenCommand(files: [rolloutB, rolloutA])
    let parsed = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    #expect(parsed["cmd"] as? String == "codex-open")
    #expect(parsed["files"] as? [String] == [rolloutA, rolloutB])
    #expect(!line.contains("\n"))
    #expect(CollectorProcess.codexOpenCommand(files: []) == #"{"cmd":"codex-open","files":[]}"#)
}

@Test func usageLabelFollowsTheCPUScale() throws {
    let snap = try snapshot([session("claude", source: "cli", state: "busy", pid: 100)])
    let measured = snap.withProcesses(holders: [:]).withUsage([100: TreeUsage(cpuPct: 250, memoryMb: 90)])
    #expect(measured.sessions[0].usageLabel(cpu: .perCore, cores: 10) == "CPU 250% · 2.5 cores · 90 MB")
    #expect(measured.sessions[0].usageLabel(cpu: .wholeMac, cores: 10) == "CPU 25% · 2.5 cores · 90 MB")
}

@Test func performanceCoreShareReachesTheSession() throws {
    let snap = try snapshot([session("claude", source: "cli", state: "busy", pid: 100)])
    let measured = snap.withProcesses(holders: [:])
        .withUsage([100: TreeUsage(cpuPct: 150, memoryMb: 1, pCorePct: 100)])
    #expect(measured.sessions[0].pCorePct == 100)
}

private func measured(cpu: Double, pCore: Double?) throws -> LiveSession {
    let snap = try snapshot([session("claude", source: "cli", state: "busy", pid: 100)])
    return snap.withProcesses(holders: [:])
        .withUsage([100: TreeUsage(cpuPct: cpu, memoryMb: 90, pCorePct: pCore)])
        .sessions[0]
}

@Test func detailUsageLabelSplitsPerformanceAndEfficiencyCores() throws {
    let live = try measured(cpu: 250, pCore: 180)
    #expect(live.detailUsageLabel(cpu: .perCore, cores: 10) == "CPU 250% · P-cores 180% · E-cores 70% · 90 MB")
    #expect(live.detailUsageLabel(cpu: .wholeMac, cores: 10) == "CPU 25% · P-cores 18% · E-cores 7% · 90 MB")
}

@Test func detailUsageLabelLeavesTheSplitOutWhenUnknown() throws {
    let live = try measured(cpu: 250, pCore: nil)
    #expect(live.detailUsageLabel(cpu: .perCore, cores: 10) == "CPU 250% · 90 MB")
}

@Test func detailUsageLabelNeverShowsNegativeEfficiencyCores() throws {
    let live = try measured(cpu: 100.4, pCore: 100.6)
    #expect(live.detailUsageLabel(cpu: .perCore, cores: 10) == "CPU 100% · P-cores 100% · E-cores 0% · 90 MB")
}

@Test func usageLabelCanLeaveTheCoresOutWhenTheRowIsShortOfRoom() throws {
    let live = try measured(cpu: 250, pCore: 180)
    #expect(live.usageLabel(cpu: .perCore, cores: 10, showingCores: false) == "CPU 250% · 90 MB")
    #expect(live.usageLabel(cpu: .perCore, cores: 10) == "CPU 250% · 2.5 cores · 90 MB")
}

@Test func processGroupsReachTheSession() throws {
    let group = ProcessGroup(name: "node", count: 2, cpuPct: 60, memoryMb: 400)
    let snap = try snapshot([session("claude", source: "cli", state: "busy", pid: 100)])
    let measured = snap.withProcesses(holders: [:])
        .withUsage([100: TreeUsage(cpuPct: 1, memoryMb: 1, processes: [group])])
    #expect(measured.sessions[0].processes == [group])
}
