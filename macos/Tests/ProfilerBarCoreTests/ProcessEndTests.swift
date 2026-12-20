import Foundation
import Testing
@testable import ProfilerBarCore

/// A real shell with a `sleep` child: the shape of a leftover dev server.
private struct ShellWithChild {
    let process: Process
    let pid: Int32
    let startedAt: TimeInterval
    let child: Int32

    static func start() throws -> ShellWithChild {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 60 & wait"]
        try process.run()
        let pid = process.processIdentifier
        let startedAt = try #require(SessionRelease.processStart(pid: pid)).timeIntervalSince1970
        // The shell starts its child a moment after it starts itself.
        var child: Int32?
        let deadline = Date().addingTimeInterval(5)
        while child == nil, Date() < deadline {
            child = SystemProcesses.table().first { $0.ppid == pid }?.pid
            if child == nil { usleep(20_000) }
        }
        return ShellWithChild(process: process, pid: pid, startedAt: startedAt, child: try #require(child))
    }

    func childIsRunning() -> Bool {
        SystemProcesses.table().contains { $0.pid == child && $0.name == "sleep" }
    }
}

/// Waits up to `seconds` for `condition`.
private func eventually(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        usleep(50_000)
    }
    return condition()
}

@Test func endTreeEndsTheProcessAndItsChildren() throws {
    let shell = try ShellWithChild.start()
    #expect(ProcessEnd.endTree(pid: shell.pid, startedAt: shell.startedAt))
    #expect(eventually(6) { !shell.process.isRunning && !shell.childIsRunning() })
}

@Test func endTreeSignalsNothingWhenTheStartTimeDiffers() throws {
    let shell = try ShellWithChild.start()
    // The pid now names a process that started at another time.
    #expect(!ProcessEnd.endTree(pid: shell.pid, startedAt: shell.startedAt + 10))
    usleep(300_000)
    #expect(shell.process.isRunning)
    #expect(shell.childIsRunning())

    // Clean up with the right start time.
    _ = ProcessEnd.endTree(pid: shell.pid, startedAt: shell.startedAt, grace: 2)
}

@Test func endTreeSparesTheGivenProcessesAndWhatRunsBelowThem() throws {
    let shell = try ShellWithChild.start()
    // The child stands in for a live session started from the shell.
    #expect(ProcessEnd.endTree(pid: shell.pid, startedAt: shell.startedAt, sparing: [shell.child]))
    #expect(eventually(6) { !shell.process.isRunning })
    #expect(shell.childIsRunning())
    kill(shell.child, SIGTERM)
}
