import Foundation
import Testing
@testable import ProfilerBarCore

private let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/A/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"

@Test func anAppsHelpersGroupUnderTheOutermostApp() {
    let program = ProgramGrouping.program(path: chromeHelper, name: "Google Chrome He")
    #expect(program.name == "Google Chrome")
    #expect(program.bundlePath == "/Applications/Google Chrome.app")
    #expect(program.id == "/Applications/Google Chrome.app")
}

@Test func aToolOutsideAnAppGroupsByName() {
    let program = ProgramGrouping.program(path: "/opt/homebrew/bin/node", name: "node")
    #expect(program.name == "node")
    #expect(program.bundlePath == nil)
    #expect(program.id == "name:node")
}

@Test func noPathGroupsByName() {
    let program = ProgramGrouping.program(path: nil, name: "launchd")
    #expect(program.name == "launchd")
    #expect(program.id == "name:launchd")
}

@Test func aiToolsAreRecognized() {
    #expect(ProgramGrouping.isAITool("Claude"))
    #expect(ProgramGrouping.isAITool("codex"))
    #expect(ProgramGrouping.isAITool("ChatGPT"))
    #expect(!ProgramGrouping.isAITool("Google Chrome"))
}

private let mb: UInt64 = 1_048_576

/// Two Chrome helpers and one node; pid 40 belongs to another user.
private let table = [
    ProcessEntry(pid: 10, ppid: 1, startedAt: 100, name: "Google Chrome He"),
    ProcessEntry(pid: 11, ppid: 10, startedAt: 100, name: "Google Chrome He"),
    ProcessEntry(pid: 20, ppid: 1, startedAt: 100, name: "node"),
    ProcessEntry(pid: 40, ppid: 1, startedAt: 100, name: "WindowServer", uid: 88),
]

private func paths(_ pid: Int32) -> String? {
    pid == 20 ? "/opt/homebrew/bin/node" : pid == 40 ? nil : chromeHelper
}

@Test func theSamplerGroupsAndAddsUp() {
    var sampler = ProgramSampler()
    let counters: (Int32) -> ProcessCounters? = { pid in
        switch pid {
        case 10: ProcessCounters(cpuNs: 0, footprintBytes: 300 * mb)
        case 11: ProcessCounters(cpuNs: 0, footprintBytes: 200 * mb)
        case 20: ProcessCounters(cpuNs: 0, footprintBytes: 100 * mb)
        default: nil
        }
    }
    let list = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_000), counters: counters, path: paths)
    #expect(list.programs.map(\.name) == ["Google Chrome", "node"])
    #expect(list.programs[0].count == 2)
    #expect(list.programs[0].memoryMb == 500)
    #expect(list.programs[0].cpuPct == nil)
    #expect(list.programs[1].memoryMb == 100)
    #expect(list.unreadable == 1)
}

@Test func cpuIsTheDifferenceOverTheInterval() {
    var sampler = ProgramSampler()
    var cpu: UInt64 = 2_000_000_000
    let counters: (Int32) -> ProcessCounters? = { pid in
        pid == 20 ? ProcessCounters(cpuNs: cpu, footprintBytes: mb, gpuNs: cpu / 4) : nil
    }
    _ = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_000), counters: counters, path: paths)
    cpu += 500_000_000
    let list = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_001), counters: counters, path: paths)
    let node = try? #require(list.programs.first { $0.name == "node" })
    #expect(node?.cpuPct == 50.0)
    #expect(node?.gpuPct == 12.5)
}

@Test func aReusedPidStartsFresh() {
    var sampler = ProgramSampler()
    let first = [ProcessEntry(pid: 20, ppid: 1, startedAt: 100, name: "node")]
    _ = sampler.sample(table: first, at: Date(timeIntervalSince1970: 1_000), counters: { _ in
        ProcessCounters(cpuNs: 1_000_000_000, footprintBytes: mb)
    }, path: paths)
    // Another process got pid 20; it started before the window, so its share
    // of the window is unknown and it adds nothing rather than its lifetime.
    let second = [ProcessEntry(pid: 20, ppid: 1, startedAt: 500, name: "node")]
    let list = sampler.sample(table: second, at: Date(timeIntervalSince1970: 1_001), counters: { _ in
        ProcessCounters(cpuNs: 90_000_000_000, footprintBytes: mb)
    }, path: paths)
    #expect(list.programs.first?.cpuPct == 0)
}

@Test func zombiesAreSkipped() {
    var sampler = ProgramSampler()
    let zombie = [ProcessEntry(pid: 20, ppid: 1, startedAt: 100, name: "node", isZombie: true)]
    let list = sampler.sample(table: zombie, at: Date(timeIntervalSince1970: 1_000), counters: { _ in
        ProcessCounters(cpuNs: 0, footprintBytes: 0)
    }, path: paths)
    #expect(list.programs.isEmpty)
    #expect(list.unreadable == 0)
}

@Test func filterMatchesNameIgnoringCase() {
    let list = ProgramList(programs: [
        ProgramUsage(id: "a", name: "Google Chrome", bundlePath: nil, count: 1, cpuPct: nil, memoryMb: 1, gpuPct: nil, isAITool: false),
        ProgramUsage(id: "b", name: "node", bundlePath: nil, count: 1, cpuPct: nil, memoryMb: 1, gpuPct: nil, isAITool: false),
    ], unreadable: 0)
    #expect(list.filtered("CHROME").map(\.id) == ["a"])
    #expect(list.filtered("  ").map(\.id) == ["a", "b"])
}

@Test func thisMacsProgramsIncludeThisTestRunner() {
    var sampler = ProgramSampler()
    let list = sampler.sample(
        table: SystemProcesses.table(),
        at: Date(),
        counters: { SystemProcesses.counters(pid: $0) },
        path: SystemProcesses.path(pid:)
    )
    #expect(list.programs.count > 5)
    #expect(list.programs.contains { $0.memoryMb > 0 })
}

private let webContent = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"

@Test func aServiceCountsForTheAppThatStartedIt() {
    var sampler = ProgramSampler()
    let table = [
        ProcessEntry(pid: 30, ppid: 1, startedAt: 100, name: "Safari"),
        ProcessEntry(pid: 31, ppid: 1, startedAt: 100, name: "com.apple.WebKit.WebContent"),
        ProcessEntry(pid: 32, ppid: 1, startedAt: 100, name: "com.apple.WebKit.WebContent"),
    ]
    let paths: [Int32: String] = [30: "/Applications/Safari.app/Contents/MacOS/Safari", 31: webContent, 32: webContent]
    let list = sampler.sample(
        table: table,
        at: Date(timeIntervalSince1970: 1_000),
        counters: { _ in ProcessCounters(cpuNs: 0, footprintBytes: mb) },
        path: { paths[$0] },
        responsible: { $0 == 31 ? 30 : $0 }
    )
    // 32's responsible process is itself: it stays a service of its own.
    #expect(Set(list.programs.map(\.name)) == ["Safari", "com.apple.WebKit.WebContent"])
    #expect(list.programs.first { $0.name == "Safari" }?.count == 2)
}

@Test func anAppsOwnHelperIsNotMovedToItsResponsibleApp() {
    var sampler = ProgramSampler()
    let table = [ProcessEntry(pid: 11, ppid: 1, startedAt: 100, name: "Google Chrome He")]
    let list = sampler.sample(
        table: table,
        at: Date(timeIntervalSince1970: 1_000),
        counters: { _ in ProcessCounters(cpuNs: 0, footprintBytes: mb) },
        path: { $0 == 11 ? chromeHelper : "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal" },
        responsible: { _ in 99 }
    )
    #expect(list.programs.map(\.name) == ["Google Chrome"])
}

private func usage(_ name: String, cpu: Double?, memory: Int, gpu: Double? = nil) -> ProgramUsage {
    ProgramUsage(id: name, name: name, bundlePath: nil, count: 1, cpuPct: cpu, memoryMb: memory, gpuPct: gpu, isAITool: false)
}

@Test func sortingPutsUnknownLastAndBreaksTiesByName() {
    let programs = [usage("b", cpu: 5, memory: 10), usage("a", cpu: 5, memory: 30), usage("c", cpu: nil, memory: 20)]
    #expect(ProgramColumn.cpu.sorted(programs, descending: true).map(\.name) == ["a", "b", "c"])
    #expect(ProgramColumn.cpu.sorted(programs, descending: false).map(\.name) == ["a", "b", "c"])
    #expect(ProgramColumn.memory.sorted(programs, descending: true).map(\.name) == ["a", "c", "b"])
    #expect(ProgramColumn.name.sorted(programs, descending: false).map(\.name) == ["a", "b", "c"])
    #expect(ProgramColumn.name.sorted(programs, descending: true).map(\.name) == ["c", "b", "a"])
    #expect(ProgramColumn.gpu.sorted(programs, descending: true).map(\.name) == ["a", "b", "c"])
}

@Test func aNewColumnStartsWithTheLargestFirst() {
    #expect(ProgramColumn.memory.startsDescending)
    #expect(!ProgramColumn.name.startsDescending)
}

@Test func aMissedGPUReadIsNoSpike() {
    var sampler = ProgramSampler()
    let node = [ProcessEntry(pid: 20, ppid: 1, startedAt: 100, name: "node")]
    var gpu: UInt64 = 60_000_000_000
    let counters: (Int32) -> ProcessCounters? = { _ in ProcessCounters(cpuNs: 0, footprintBytes: mb, gpuNs: gpu) }
    _ = sampler.sample(table: node, at: Date(timeIntervalSince1970: 1_000), counters: counters, path: paths)
    gpu = 0 // the GPU read failed: the process is missing from the map
    _ = sampler.sample(table: node, at: Date(timeIntervalSince1970: 1_002), counters: counters, path: paths)
    gpu = 61_000_000_000
    let list = sampler.sample(table: node, at: Date(timeIntervalSince1970: 1_004), counters: counters, path: paths)
    // 1 s of GPU over the 4 s since the last good read, not its 61 s lifetime.
    #expect((list.programs.first?.gpuPct ?? 0) <= 50)
}

@Test func aServiceStillStartingIsNotGroupedForGood() {
    var sampler = ProgramSampler()
    let table = [ProcessEntry(pid: 31, ppid: 1, startedAt: 100, name: "com.apple.WebKit.WebContent")]
    var executable = "/usr/libexec/xpcproxy"
    let read: (Int32) -> String? = { $0 == 30 ? "/Applications/Safari.app/Contents/MacOS/Safari" : executable }
    let counters: (Int32) -> ProcessCounters? = { _ in ProcessCounters(cpuNs: 0, footprintBytes: mb) }
    _ = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_000), counters: counters, path: read, responsible: { _ in 30 })
    executable = webContent
    let list = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_002), counters: counters, path: read, responsible: { _ in 30 })
    #expect(list.programs.map(\.name) == ["Safari"])
}

@Test func onlyOtherUsersProcessesCountAsUnreadable() {
    var sampler = ProgramSampler()
    let table = [
        ProcessEntry(pid: 20, ppid: 1, startedAt: 100, name: "node"),
        ProcessEntry(pid: 40, ppid: 1, startedAt: 100, name: "WindowServer", uid: 88),
    ]
    // Both unreadable: 20 exited between the table and its counters.
    let list = sampler.sample(table: table, at: Date(timeIntervalSince1970: 1_000), counters: { _ in nil }, path: paths)
    #expect(list.unreadable == 1)
}

@Test func theCodexServiceIsAnAITool() {
    // ~/.codex/packages/app-server-daemon/…/CodexCLI.app, and the copy in ChatGPT.app
    #expect(ProgramGrouping.isAITool("CodexCLI"))
}

@Test func aFilterWithoutMatchesSaysSo() {
    let list = ProgramList(programs: [usage("Safari", cpu: 1, memory: 10, gpu: 0)], unreadable: 0)
    #expect(list.noMatchText(for: "zzqx") == "No programs match “zzqx”")
    #expect(list.noMatchText(for: "  saf ") == nil)
    #expect(list.noMatchText(for: "") == nil)
}
