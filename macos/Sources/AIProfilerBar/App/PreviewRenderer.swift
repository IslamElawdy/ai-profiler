import AppKit
import ProfilerBarCore
import SwiftUI

/// `AIProfilerBar --render-png <path> [--detail] [--tab <name>] [--turn <n>] [--sheet] [--menu-bar] [--menu-bar-states] [--programs] [--dark] [--fixture <dir>]`:
/// renders the popover, or a session's detail tab, from real collector data
/// to a PNG and exits — for checking a UI change and for README screenshots
/// without clicking through the menu bar. With `--fixture`, the data comes
/// from `<dir>/snapshot.json` and `<dir>/<session id>.profile.json` instead,
/// so a screenshot shows nobody's real sessions. With `--menu-bar`, the popover
/// hangs below a strip of menu bar holding the app's own menu bar item;
/// `--menu-bar-states` draws that item alone, once for each state it can show.
@MainActor
enum PreviewRenderer {
    static func runIfRequested(arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--render-png"), flag + 1 < arguments.count else { return false }
        let path = arguments[flag + 1]
        let dark = arguments.contains("--dark")

        if let source = value(after: "--usage-preview", in: arguments) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: source)),
                  let report = try? JSONDecoder().decode(UsageReport.self, from: data) else { exit(1) }
            return render(AnyView(UsageView(report: report, preview: true)), to: path, dark: dark)
        }
        let fixture = value(after: "--fixture", in: arguments).map { URL(fileURLWithPath: $0) }
        let message = fixture.map { try? Data(contentsOf: $0.appendingPathComponent("snapshot.json")) }
            .map { $0.flatMap(LiveMessage.decode) }
            ?? (try? CollectorProcess.collectOnce(command: CollectorCommand.resolve()))
        guard case .snapshot(let snapshot) = message else {
            FileHandle.standardError.write(Data("render: the collector produced no snapshot\n".utf8))
            exit(1)
        }
        let wantsDetail = arguments.contains("--detail") || arguments.contains("--tab")
        let session = snapshot.sessions.first { $0.state.isLive } ?? snapshot.sessions.first

        let view: AnyView
        if wantsDetail, let session {
            let profile = fixture.map { loadProfile(from: $0.appendingPathComponent("\(session.id).profile.json")) }
                ?? (try? CollectorProcess.collectProfileOnce(command: CollectorCommand.resolve(), id: session.id))
            if profile == nil {
                FileHandle.standardError.write(Data("render: no profile came back for \(session.id)\n".utf8))
                exit(1)
            }
            let store = LiveStore(preview: snapshot, profile: profile.map { (session.id, $0) })
            var detail = SessionDetailView(sessionId: session.id)
            if let flag = arguments.firstIndex(of: "--tab"), flag + 1 < arguments.count,
               let tab = SessionDetailView.Tab(rawValue: arguments[flag + 1])
            {
                detail.initialTab = tab
                if tab == .processes { store.measureForPreview() }
            }
            if let flag = arguments.firstIndex(of: "--turn"), flag + 1 < arguments.count,
               let turn = Int(arguments[flag + 1])
            {
                detail.initialTurn = turn
                // A sheet is its own window, so the offscreen host below would
                // capture the tab underneath it and not the sheet. Draw the
                // sheet's own view instead, which is what a screenshot of it
                // is meant to show anyway.
                if arguments.contains("--sheet"), let profile,
                   let row = TimelineTurn.rows(from: profile).first(where: { $0.index == turn })
                {
                    return render(AnyView(TurnPromptSheet(turn: row) {}), to: path, dark: dark)
                }
            }
            return render(AnyView(detail.frame(width: 1180, height: 760).environment(store)), to: path, dark: dark)
        }

        if arguments.contains("--menu-bar-states") {
            return render(AnyView(menuBarStates(tokens: snapshot.today.tokenLabel, dark: dark)), to: path, dark: dark)
        }
        let store = LiveStore(preview: snapshot)
        SystemMonitor.shared.sampleForPreview()
        if arguments.contains("--programs") {
            return render(AnyView(ProgramsView().frame(width: 640, height: 560)), to: path, dark: dark)
        }
        if arguments.contains("--menu-bar") {
            view = AnyView(VStack(spacing: 6) {
                menuBarStrip(snapshot: snapshot, dark: dark)
                PopoverView()
            })
        } else {
            view = AnyView(PopoverView())
        }

        return render(AnyView(view.environment(store)), to: path, dark: dark)
    }

    /// A plain stretch of menu bar with the item at its right end, highlighted
    /// the way macOS marks the item whose menu is open. Not a copy of the whole
    /// bar: no clock, no other apps.
    private static func menuBarStrip(snapshot: LiveSnapshot, dark: Bool) -> some View {
        HStack {
            Spacer()
            MenuBarItem(
                icon: MenuBarIcon.current(snapshot: snapshot, failed: false),
                text: MenuBarText.make(snapshot: snapshot, metrics: MenuBarSelection.default)
            )
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.12)))
            .padding(.trailing, 10)
        }
        .frame(height: 26)
        .background(menuBarColor(dark: dark))
    }

    /// The three faces of the menu bar item side by side, each on its own bit
    /// of bar with a caption: nothing running, a session working, a session
    /// waiting for you. The counts are made up; the tokens are the fixture's.
    private static func menuBarStates(tokens: String, dark: Bool) -> some View {
        let states: [(MenuBarIcon, String?, String)] = [
            (.logo, tokens, "Idle"),
            (.logoBusy, "1 · \(tokens)", "Working"),
            (.waiting, "1 · \(tokens)", "Needs you"),
        ]
        return HStack(spacing: 28) {
            ForEach(states.indices, id: \.self) { i in
                VStack(spacing: 8) {
                    MenuBarItem(icon: states[i].0, text: states[i].1)
                        .font(.system(size: 13))
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(menuBarColor(dark: dark)))
                    Text(states[i].2).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
    }

    private static func menuBarColor(dark: Bool) -> Color {
        dark ? Color(white: 0.1) : Color(white: 0.9)
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// A fixture profile is the artifact `ai-profiler --json` writes, the
    /// same object the collector wraps in a `profile` message.
    private static func loadProfile(from url: URL) -> Profile? {
        guard let data = try? Data(contentsOf: url),
              let artifact = try? JSONSerialization.jsonObject(with: data),
              let line = try? JSONSerialization.data(withJSONObject: [
                  "v": supportedProtocolVersion, "type": "profile", "at": 0, "id": "fixture", "profile": artifact,
              ]),
              case .profile(_, let profile) = LiveMessage.decode(line)
        else { return nil }
        return profile
    }

    private static func render(_ view: AnyView, to path: String, dark: Bool) -> Bool {
        let content = view
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(dark ? Color(white: 0.16) : Color(white: 0.97))

        // ImageRenderer draws ScrollView and AppKit-backed controls as
        // placeholders, so the view goes into a real, off-screen window instead.
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()

        // Always 2×, whatever screen the window would sit on: a 1× monitor
        // would otherwise give README images that look blurry on Retina.
        let scale: CGFloat = 2
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((host.bounds.width * scale).rounded()),
            pixelsHigh: Int((host.bounds.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            FileHandle.standardError.write(Data("render: could not rasterize the view\n".utf8))
            exit(1)
        }
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("render: could not encode the PNG\n".utf8))
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            FileHandle.standardError.write(Data("render: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        return true
    }
}
