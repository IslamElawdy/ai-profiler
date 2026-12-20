import Foundation
import Testing
@testable import ProfilerBarCore

private let mb: UInt64 = 1_048_576
private let second: UInt64 = 1_000_000_000

/// A process table and its counters at one moment, standing in for the system.
private struct Machine {
    var table: [ProcessEntry]
    var counters: [Int32: ProcessCounters]

    func sample(_ sampler: inout ProcessUsageSampler, roots: [Int32], at seconds: TimeInterval) -> [Int32: TreeUsage] {
        sampler.sample(roots: roots, table: table, at: Date(timeIntervalSince1970: seconds)) { counters[$0] }
    }
}

/// Session 100 with a child 101 and a grandchild 102; session 200 alone; 300 belongs to nobody.
private func twoSessions() -> Machine {
    Machine(
        table: [
            ProcessEntry(pid: 100, ppid: 1, startedAt: 10),
            ProcessEntry(pid: 101, ppid: 100, startedAt: 11),
            ProcessEntry(pid: 102, ppid: 101, startedAt: 12),
            ProcessEntry(pid: 200, ppid: 1, startedAt: 20),
            ProcessEntry(pid: 300, ppid: 1, startedAt: 30),
        ],
        counters: [
            100: ProcessCounters(cpuNs: 5 * second, footprintBytes: 150 * mb),
            101: ProcessCounters(cpuNs: 1 * second, footprintBytes: 40 * mb),
            102: ProcessCounters(cpuNs: 0, footprintBytes: 10 * mb),
            200: ProcessCounters(cpuNs: 2 * second, footprintBytes: 300 * mb),
            300: ProcessCounters(cpuNs: 9 * second, footprintBytes: 999 * mb),
        ]
    )
}

@Test func memoryIsTheFootprintOfTheWholeTreeAndNothingElse() {
    var sampler = ProcessUsageSampler()
    let usage = twoSessions().sample(&sampler, roots: [100, 200], at: 1_000)
    #expect(usage[100]?.memoryMb == 200)
    #expect(usage[200]?.memoryMb == 300)
}

@Test func cpuIsUnknownUntilThereIsAnInterval() {
    var sampler = ProcessUsageSampler()
    let usage = twoSessions().sample(&sampler, roots: [100], at: 1_000)
    #expect(usage[100]?.cpuPct == nil)
}

@Test func cpuIsTheCpuTimeUsedBetweenTwoSamples() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100, 200], at: 1_000)

    // Over two seconds the tree of 100 used 3 s of CPU: 150% on average.
    machine.counters[100]?.cpuNs += 2 * second
    machine.counters[102]?.cpuNs += 1 * second
    // 300 is busy, but it is not part of any session.
    machine.counters[300]?.cpuNs += 2 * second
    let usage = machine.sample(&sampler, roots: [100, 200], at: 1_002)

    #expect(usage[100]?.cpuPct == 150)
    #expect(usage[200]?.cpuPct == 0)
}

@Test func aChildStartedBetweenSamplesCountsAllItsCpu() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    machine.table.append(ProcessEntry(pid: 103, ppid: 100, startedAt: 1_001))
    machine.counters[103] = ProcessCounters(cpuNs: second, footprintBytes: 5 * mb)
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    #expect(usage[100]?.cpuPct == 50)
    #expect(usage[100]?.memoryMb == 205)
}

@Test func aReusedPidDoesNotInheritTheOldProcessesCpu() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    // 101 exited and a new process got its pid, with less CPU than the old one had.
    machine.table[1] = ProcessEntry(pid: 101, ppid: 100, startedAt: 1_001)
    machine.counters[101] = ProcessCounters(cpuNs: second / 2, footprintBytes: 40 * mb)
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    #expect(usage[100]?.cpuPct == 25)
}

@Test func aLongRunningProcessNewToTheTreeIsNotASpike() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    // 300 has run since t=30 with 9 s of CPU and now hangs under the session.
    machine.table[4] = ProcessEntry(pid: 300, ppid: 100, startedAt: 30)
    let first = machine.sample(&sampler, roots: [100], at: 1_002)
    #expect(first[100]?.cpuPct == 0)

    machine.counters[300]?.cpuNs += second
    let next = machine.sample(&sampler, roots: [100], at: 1_004)
    #expect(next[100]?.cpuPct == 50)
}

@Test func aSessionWhoseProcessIsGoneHasNoUsage() {
    var sampler = ProcessUsageSampler()
    let usage = twoSessions().sample(&sampler, roots: [400], at: 1_000)
    #expect(usage[400] == nil)
}

@Test func aProcessThatCouldNotBeReadAddsNothing() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    machine.counters[101] = nil
    let usage = machine.sample(&sampler, roots: [100], at: 1_000)
    #expect(usage[100]?.memoryMb == 160)
}

@Test func replacesTheCollectorsFiguresInASnapshot() throws {
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":{"tokens":0,"sessions":2},"sessions":[{"id":"a","title":null,"cwd":null,"source":"cli","state":"idle","pid":100,"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":280,"rssMb":4340,"activity":null,"burn":[],"transcriptPath":null},{"id":"b","title":null,"cwd":null,"source":"cli","state":"ended","pid":null,"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":null,"rssMb":null,"activity":null,"burn":[],"transcriptPath":null}]}"#
    guard case .snapshot(let snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        Issue.record("expected a snapshot")
        return
    }

    let measured = snapshot.withProcesses(holders: [:]).withUsage([100: TreeUsage(cpuPct: 12.5, memoryMb: 3162)])

    #expect(measured.sessions[0].cpuPct == 12.5)
    #expect(measured.sessions[0].rssMb == 3162)
    #expect(measured.sessions[1].cpuPct == nil)
    #expect(measured.sessions[1].rssMb == nil)
}

@Test func aLiveSessionWithoutAMeasurementShowsNoFigures() throws {
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":{"tokens":0,"sessions":1},"sessions":[{"id":"a","title":null,"cwd":null,"source":"cli","state":"idle","pid":100,"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":280,"rssMb":4340,"activity":null,"burn":[],"transcriptPath":null}]}"#
    guard case .snapshot(let snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        Issue.record("expected a snapshot")
        return
    }
    // ps's figures are the ones this replaces: they never leak through.
    let measured = snapshot.withUsage([:])
    #expect(measured.sessions[0].cpuPct == nil)
    #expect(measured.sessions[0].rssMb == nil)
}

@Test func gpuIsTheGpuTimeUsedBetweenTwoSamples() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    for pid in machine.counters.keys { machine.counters[pid]?.gpuNs = 0 }
    machine.counters[101]?.gpuNs = 3 * second
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    // A browser the session started (101) rendered for half a second of the two.
    machine.counters[101]?.gpuNs! += second / 2
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    #expect(usage[100]?.gpuPct == 25.0)
}

@Test func gpuIsUnknownWhenItWasNotRead() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)
    machine.counters[100]?.cpuNs += second
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    #expect(usage[100]?.cpuPct == 50.0)
    #expect(usage[100]?.gpuPct == nil)
}

@Test func gpuStartsCountingWhenItIsFirstRead() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessions()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    // The GPU box was just checked: hours of GPU time must not land in one interval.
    for pid in machine.counters.keys { machine.counters[pid]?.gpuNs = 3_600 * second }
    let first = machine.sample(&sampler, roots: [100], at: 1_002)
    #expect(first[100]?.gpuPct == nil)

    machine.counters[100]?.gpuNs! += second
    let next = machine.sample(&sampler, roots: [100], at: 1_004)
    #expect(next[100]?.gpuPct == 50.0)
}

@Test func carriesTheGpuIntoTheSnapshot() throws {
    let line = #"{"v":1,"type":"snapshot","at":1,"hooksInstalled":true,"today":{"tokens":0,"sessions":1},"sessions":[{"id":"a","title":null,"cwd":null,"source":"cli","state":"idle","pid":100,"startedAt":null,"lastActivityAt":null,"model":null,"tokens":{"input":0,"output":0,"cacheRead":0,"cacheCreate":0},"tokensToday":0,"contextTokens":null,"costUsd":null,"subagents":0,"cpuPct":null,"rssMb":null,"activity":null,"burn":[],"transcriptPath":null}]}"#
    guard case .snapshot(let snapshot) = try #require(LiveMessage.decode(Data(line.utf8))) else {
        Issue.record("expected a snapshot")
        return
    }
    #expect(snapshot.sessions[0].gpuPct == nil)
    let measured = snapshot.withProcesses(holders: [:]).withUsage([100: TreeUsage(cpuPct: 1, memoryMb: 2, gpuPct: 7.5)])
    #expect(measured.sessions[0].gpuPct == 7.5)
}

@Test func marksASessionThatRunsInsideAnother() {
    var sampler = ProcessUsageSampler()
    // 101 is a session of its own, started from a tool command of session 100.
    let usage = twoSessions().sample(&sampler, roots: [101, 100, 200], at: 1_000)
    #expect(usage[101]?.insideAnotherSession == true)
    #expect(usage[100]?.insideAnotherSession == false)
    #expect(usage[200]?.insideAnotherSession == false)
}

/// `twoSessions()` with every process's time on performance cores known.
private func twoSessionsWithPCores() -> Machine {
    var machine = twoSessions()
    machine.counters[100]?.pCoreNs = 4 * second
    machine.counters[101]?.pCoreNs = 1 * second
    machine.counters[102]?.pCoreNs = 0
    machine.counters[200]?.pCoreNs = 1 * second
    return machine
}

@Test func performanceCoreTimeIsMeasuredLikeCpuTime() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessionsWithPCores()
    _ = machine.sample(&sampler, roots: [100, 200], at: 1_000)

    // Over two seconds the tree of 100 used 3 s of CPU, 2 s of it on P-cores.
    machine.counters[100]?.cpuNs += 2 * second
    machine.counters[100]?.pCoreNs! += 3 * second / 2
    machine.counters[102]?.cpuNs += 1 * second
    machine.counters[102]?.pCoreNs! += second / 2
    let usage = machine.sample(&sampler, roots: [100, 200], at: 1_002)

    #expect(usage[100]?.cpuPct == 150)
    #expect(usage[100]?.pCorePct == 100)
    #expect(usage[200]?.pCorePct == 0)
}

@Test func performanceCoreTimeIsUnknownWhenAnyProcessLacksIt() {
    var sampler = ProcessUsageSampler()
    var machine = twoSessionsWithPCores()
    machine.counters[101]?.pCoreNs = nil
    _ = machine.sample(&sampler, roots: [100], at: 1_000)

    machine.counters[100]?.cpuNs += 2 * second
    machine.counters[100]?.pCoreNs! += 3 * second / 2
    machine.counters[102]?.cpuNs += 1 * second
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    #expect(usage[100]?.cpuPct == 150)
    #expect(usage[100]?.pCorePct == nil)
}

@Test func performanceCoreTimeIsOnlyReportedOnMacsWithTwoKindsOfCore() {
    // Apple silicon: performance and efficiency cores, so the split means something.
    #expect(SystemProcesses.performanceCoreNs(ticks: 3, coreKinds: 2) != nil)
    // Intel: one kind of core; the kernel's figure would make up a split.
    #expect(SystemProcesses.performanceCoreNs(ticks: 3, coreKinds: 1) == nil)
    #expect(SystemProcesses.performanceCoreNs(ticks: 3, coreKinds: 0) == nil)
}

/// Session 100 "claude" with two "node" children.
private func namedSession() -> Machine {
    Machine(
        table: [
            ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "claude"),
            ProcessEntry(pid: 101, ppid: 100, startedAt: 11, name: "node"),
            ProcessEntry(pid: 102, ppid: 100, startedAt: 12, name: "node"),
        ],
        counters: [
            100: ProcessCounters(cpuNs: 5 * second, footprintBytes: 150 * mb),
            101: ProcessCounters(cpuNs: 1 * second, footprintBytes: 40 * mb),
            102: ProcessCounters(cpuNs: 0, footprintBytes: 10 * mb),
        ]
    )
}

@Test func processesAreGroupedByNameWithTheirCpuAndMemory() {
    var sampler = ProcessUsageSampler()
    var machine = namedSession()
    _ = machine.sample(&sampler, roots: [100], at: 1_000)
    machine.counters[100]?.cpuNs += 2 * second
    machine.counters[101]?.cpuNs += 1 * second
    machine.counters[102]?.cpuNs += 1 * second
    let usage = machine.sample(&sampler, roots: [100], at: 1_002)

    // Equal CPU: the larger memory comes first.
    #expect(usage[100]?.processes == [
        ProcessGroup(name: "claude", count: 1, cpuPct: 100, memoryMb: 150),
        ProcessGroup(name: "node", count: 2, cpuPct: 100, memoryMb: 50),
    ])
}

@Test func processesHaveNoCpuOnTheFirstSample() {
    var sampler = ProcessUsageSampler()
    let usage = namedSession().sample(&sampler, roots: [100], at: 1_000)
    #expect(usage[100]?.processes == [
        ProcessGroup(name: "claude", count: 1, cpuPct: nil, memoryMb: 150),
        ProcessGroup(name: "node", count: 2, cpuPct: nil, memoryMb: 50),
    ])
}

/// The kernel's short name stops at 16 characters ("Google Chrome He");
/// the table reads the whole name of the program the process runs.
@Test func theTableNamesALongProgramInFull() throws {
    let name = "profiler-test-long-name-sleeper"
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    // A copy of a system program is killed on start (its signature); one
    // built here is signed by the linker and runs.
    let source = directory.appendingPathComponent("wait.c")
    try "#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
    let program = directory.appendingPathComponent(name)
    let compiler = Process()
    compiler.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
    compiler.arguments = [source.path, "-o", program.path]
    try compiler.run()
    compiler.waitUntilExit()
    try #require(compiler.terminationStatus == 0)

    let process = Process()
    process.executableURL = program
    try process.run()
    defer { process.terminate(); process.waitUntilExit() }
    usleep(200_000)

    let entry = SystemProcesses.table().first { $0.pid == process.processIdentifier }
    #expect(entry?.name == name)
}
