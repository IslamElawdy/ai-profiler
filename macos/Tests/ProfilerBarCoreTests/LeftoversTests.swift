import Foundation
import Testing
@testable import ProfilerBarCore

private let session = LeftoverTracker.Session(id: "s1", title: "Build the app", root: 100)

/// launchd, the session's process 100 and its child 101 "yes".
private func table(child ppid: Int32 = 100, childUid: uid_t = getuid(), withRoot: Bool = true) -> [ProcessEntry] {
    var table = [ProcessEntry(pid: 1, ppid: 0, startedAt: 1, name: "launchd", uid: 0)]
    if withRoot { table.append(ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "claude")) }
    table.append(ProcessEntry(pid: 101, ppid: ppid, startedAt: 11, name: "yes", uid: childUid))
    return table
}

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000 + seconds) }

@Test func aProcessHandedToLaunchdIsALeftoverAfterAMinute() {
    var tracker = LeftoverTracker()
    #expect(tracker.update(table: table(), sessions: [session], at: at(0)).isEmpty)
    #expect(tracker.update(table: table(child: 1), sessions: [session], at: at(1)).isEmpty)
    #expect(tracker.update(table: table(child: 1), sessions: [session], at: at(30)).isEmpty)

    let leftovers = tracker.update(table: table(child: 1), sessions: [session], at: at(62))
    #expect(leftovers.map(\.pid) == [101])
    #expect(leftovers.first?.name == "yes")
    #expect(leftovers.first?.sessionId == "s1")
    #expect(leftovers.first?.sessionTitle == "Build the app")
}

@Test func aChildStillBelowItsSessionProcessIsNotALeftover() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    // The chat closed, but its process (a Codex service) still runs the child.
    for second in [1.0, 61, 200] {
        #expect(tracker.update(table: table(), sessions: [], at: at(second)).isEmpty)
    }
}

@Test func childrenOfAnExitedSessionProcessBecomeLeftovers() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    #expect(tracker.update(table: table(child: 1, withRoot: false), sessions: [], at: at(1)).isEmpty)
    #expect(tracker.update(table: table(child: 1, withRoot: false), sessions: [], at: at(62)).map(\.pid) == [101])
}

@Test func aLeftoverWithChildrenIsOneEntry() {
    var before = table()
    before.append(ProcessEntry(pid: 102, ppid: 101, startedAt: 12, name: "Chrome Helper"))
    var after = table(child: 1)
    after.append(ProcessEntry(pid: 102, ppid: 101, startedAt: 12, name: "Chrome Helper"))

    var tracker = LeftoverTracker()
    _ = tracker.update(table: before, sessions: [session], at: at(0))
    _ = tracker.update(table: after, sessions: [session], at: at(1))
    #expect(tracker.update(table: after, sessions: [session], at: at(62)).map(\.pid) == [101])
}

@Test func aReusedPidIsNotALeftover() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    // 101 exited; a new process got the number, under launchd.
    var reused = table()
    reused.removeLast()
    reused.append(ProcessEntry(pid: 101, ppid: 1, startedAt: 500, name: "yes"))
    for second in [1.0, 62, 200] {
        #expect(tracker.update(table: reused, sessions: [session], at: at(second)).isEmpty)
    }
}

@Test func anotherUsersProcessIsNeverALeftover() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(childUid: 0), sessions: [session], at: at(0))
    _ = tracker.update(table: table(child: 1, childUid: 0), sessions: [session], at: at(1))
    #expect(tracker.update(table: table(child: 1, childUid: 0), sessions: [session], at: at(62)).isEmpty)
}

@Test func aLeftoverBackInsideALiveSessionIsNoLongerListed() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    _ = tracker.update(table: table(child: 1), sessions: [session], at: at(1))
    #expect(tracker.update(table: table(child: 1), sessions: [session], at: at(62)).count == 1)

    // Another live session's shell adopted it.
    let other = LeftoverTracker.Session(id: "s2", title: "Other", root: 200)
    var adopted = table(child: 200)
    adopted.append(ProcessEntry(pid: 200, ppid: 1, startedAt: 20, name: "claude"))
    #expect(tracker.update(table: adopted, sessions: [session, other], at: at(70)).isEmpty)
}

private func leftover(_ name: String, from title: String = "Build the app") -> Leftover {
    Leftover(pid: 101, startedAt: 11, name: name, sessionId: "s1", sessionTitle: title)
}

@Test func leftoverPromptNamesOneProcessAndItsSession() {
    let one = [leftover("node")]
    #expect(LeftoverPrompt.title(one) == "End node?")
    #expect(LeftoverPrompt.message(one, memoryMb: 340) == "“Build the app” started it. It and the processes it started are asked to quit, and forced to after 5 seconds. Frees about 340 MB; anything they had not saved is lost.")
}

@Test func leftoverPromptCountsSeveral() {
    let several = [leftover("node"), leftover("Chrome", from: "Other")]
    #expect(LeftoverPrompt.title(several) == "End 2 leftover processes?")
    #expect(LeftoverPrompt.message(several, memoryMb: 2_150) == "They and the processes they started are asked to quit, and forced to after 5 seconds. Frees about 2.1 GB; anything they had not saved is lost.")
}

/// Session A (100) ran `bash` (101), which started session B (102).
private func nested(bashParent: Int32, withA: Bool = true) -> [ProcessEntry] {
    var table = [ProcessEntry(pid: 1, ppid: 0, startedAt: 1, name: "launchd", uid: 0)]
    if withA { table.append(ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "claude")) }
    table.append(ProcessEntry(pid: 101, ppid: bashParent, startedAt: 11, name: "bash"))
    table.append(ProcessEntry(pid: 102, ppid: 101, startedAt: 12, name: "claude"))
    return table
}

@Test func aProcessThatHostsALiveSessionIsNotALeftover() {
    let a = LeftoverTracker.Session(id: "a", title: "A", root: 100)
    let b = LeftoverTracker.Session(id: "b", title: "B", root: 102)
    var tracker = LeftoverTracker()
    _ = tracker.update(table: nested(bashParent: 100), sessions: [a, b], at: at(0))
    // A ended; its bash went to launchd with session B still running below it.
    _ = tracker.update(table: nested(bashParent: 1, withA: false), sessions: [b], at: at(1))
    #expect(tracker.update(table: nested(bashParent: 1, withA: false), sessions: [b], at: at(62)).isEmpty)
}

@Test func aSessionProcessIsNeverALeftoverEvenAfterItLeavesTheList() {
    let a = LeftoverTracker.Session(id: "a", title: "A", root: 100)
    let b = LeftoverTracker.Session(id: "b", title: "B", root: 102)
    let launchd = ProcessEntry(pid: 1, ppid: 0, startedAt: 1, name: "launchd", uid: 0)
    let before = [
        launchd,
        ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "claude"),
        ProcessEntry(pid: 102, ppid: 100, startedAt: 12, name: "claude"),
    ]
    let after = [launchd, ProcessEntry(pid: 102, ppid: 1, startedAt: 12, name: "claude")]
    var tracker = LeftoverTracker()
    // B's process shows up inside A before the collector reports B.
    _ = tracker.update(table: before, sessions: [a], at: at(0))
    _ = tracker.update(table: before, sessions: [a, b], at: at(1))
    // A ends, and the collector loses track of B; B's process still runs.
    _ = tracker.update(table: after, sessions: [], at: at(2))
    #expect(tracker.update(table: after, sessions: [], at: at(63)).isEmpty)
}

@Test func aLeftoverIsNamedAsItIsNow() {
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    // `sh -c` replaced itself with the server it started.
    var after = table(child: 1)
    after.removeLast()
    after.append(ProcessEntry(pid: 101, ppid: 1, startedAt: 11, name: "postgres"))
    _ = tracker.update(table: after, sessions: [session], at: at(1))
    #expect(tracker.update(table: after, sessions: [session], at: at(62)).first?.name == "postgres")
}

@Test func endButtonsSayWhatTheyEndForVoiceOver() {
    #expect(LeftoverPrompt.endLabel(leftover("sleep")) == "End sleep, started by Build the app")
    #expect(LeftoverPrompt.endAllLabel(count: 2) == "End all 2 leftover processes")
}

@Test func aProcessWithoutANameIsCalledByItsNumber() {
    let unnamed = leftover("")
    #expect(unnamed.displayName == "Process 101")
    #expect(LeftoverPrompt.title([unnamed]) == "End Process 101?")
    #expect(LeftoverPrompt.endLabel(unnamed) == "End Process 101, started by Build the app")
}

/// A leftover tree with another user's process in the middle (sudo, run as
/// root): the tracker never remembers 102, so the folding has to look past it.
@Test func aLeftoverBelowAnotherUsersProcessFoldsIntoItsTree() {
    func entries(top ppid: Int32) -> [ProcessEntry] {
        [
            ProcessEntry(pid: 1, ppid: 0, startedAt: 1, name: "launchd", uid: 0),
            ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "claude"),
            ProcessEntry(pid: 101, ppid: ppid, startedAt: 11, name: "bash"),
            ProcessEntry(pid: 102, ppid: 101, startedAt: 12, name: "sudo", uid: 0),
            ProcessEntry(pid: 103, ppid: 102, startedAt: 13, name: "node"),
        ]
    }
    var tracker = LeftoverTracker()
    _ = tracker.update(table: entries(top: 100), sessions: [session], at: at(0))
    _ = tracker.update(table: entries(top: 1), sessions: [session], at: at(1))
    #expect(tracker.update(table: entries(top: 1), sessions: [session], at: at(62)).map(\.pid) == [101])
}

/// A process that exited but was never reaped has nothing left to end or
/// free: it is not listed, and would otherwise stay at 0 MB for good.
@Test func aZombieIsNotALeftover() {
    var zombie = table(child: 1)
    zombie[zombie.count - 1] = ProcessEntry(pid: 101, ppid: 1, startedAt: 11, name: "yes", isZombie: true)
    var tracker = LeftoverTracker()
    _ = tracker.update(table: table(), sessions: [session], at: at(0))
    _ = tracker.update(table: zombie, sessions: [session], at: at(1))
    #expect(tracker.update(table: zombie, sessions: [session], at: at(62)).isEmpty)
}

/// A session started inside another one (claude run from a Codex chat's
/// shell): what the inner session starts belongs to it, in either order.
@Test func aNestedSessionsChildBelongsToTheInnerSession() {
    let outer = LeftoverTracker.Session(id: "outer", title: "Outer", root: 100)
    let inner = LeftoverTracker.Session(id: "inner", title: "Inner", root: 200)
    func entries(child ppid: Int32) -> [ProcessEntry] {
        [
            ProcessEntry(pid: 1, ppid: 0, startedAt: 1, name: "launchd", uid: 0),
            ProcessEntry(pid: 100, ppid: 1, startedAt: 10, name: "codex"),
            ProcessEntry(pid: 200, ppid: 100, startedAt: 20, name: "claude"),
            ProcessEntry(pid: 201, ppid: ppid, startedAt: 21, name: "vite"),
        ]
    }
    for order in [[outer, inner], [inner, outer]] {
        var tracker = LeftoverTracker()
        _ = tracker.update(table: entries(child: 200), sessions: order, at: at(0))
        _ = tracker.update(table: entries(child: 1), sessions: order, at: at(1))
        let found = tracker.update(table: entries(child: 1), sessions: order, at: at(62))
        #expect(found.map(\.sessionId) == ["inner"], "order \(order.map(\.id))")
    }
}

@Test func aRowBeingEndedSaysSoForVoiceOver() {
    let leftover = Leftover(pid: 101, startedAt: 11, name: "vite", sessionId: "s1", sessionTitle: "Build the app")
    #expect(LeftoverPrompt.endingLabel(leftover) == "Ending vite, started by Build the app")
}
