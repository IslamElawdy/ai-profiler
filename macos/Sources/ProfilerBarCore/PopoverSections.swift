extension LiveSnapshot {
    /// The popover's two live sections: sessions waiting on the person
    /// ("Needs you") above the ones that are working or idle ("Running").
    /// Both keep the snapshot's own order; ended sessions are in neither.
    public var liveSections: (needsYou: [LiveSession], running: [LiveSession]) {
        (
            needsYou: sessions.filter { $0.state == .waiting },
            running: sessions.filter { $0.state == .busy || $0.state == .idle }
        )
    }
}
