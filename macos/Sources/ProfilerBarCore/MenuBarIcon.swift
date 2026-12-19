/// What the menu bar shows beside the numbers. The app's own flame graph mark
/// stands for the profiler; while a session works it gets a second spark, the
/// way the system's "sparkles" used to follow "sparkle". A session waiting for
/// you and a collector that failed keep their system symbols, since those say
/// at a glance that something needs you.
public enum MenuBarIcon: Equatable, Sendable {
    case logo, logoBusy, waiting, failed

    public static func current(snapshot: LiveSnapshot?, failed: Bool) -> MenuBarIcon {
        if failed { return .failed }
        guard let snapshot else { return .logo }
        if snapshot.waitingCount > 0 { return .waiting }
        return snapshot.busyCount > 0 ? .logoBusy : .logo
    }
}
