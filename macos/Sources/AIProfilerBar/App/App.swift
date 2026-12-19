import AppKit
import ProfilerBarCore
import SwiftUI

/// The app is a menu bar item, but macOS hides menu bar items when the bar
/// is full and gives no sign that it did. This delegate keeps a way in: the
/// session window opens on first launch, and again whenever the app is
/// "opened" while already running (`open -a "AI Profiler"`, Spotlight).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let firstRunKey = "didShowSessionsWindowOnFirstRun"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.firstRunKey) else { return }
        defaults.set(true, forKey: Self.firstRunKey)
        // The scene tree has to exist before a window can open into it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            LiveStore.shared.openSessionsWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        LiveStore.shared.openSessionsWindow()
        return true
    }
}

@main
struct AIProfilerBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var store: LiveStore { .shared }

    init() {
        AppSettings.registerDefaults()
        if PreviewRenderer.runIfRequested() { exit(0) }
        // A menu bar app: no Dock icon, no app menu. The bundled app gets this
        // from LSUIElement; `swift run` needs it set by hand.
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(store)
        } label: {
            MenuBarLabel(snapshot: store.snapshot, failed: store.status.isFailed)
                .task { store.start() }
        }
        .menuBarExtraStyle(.window)

        Window("Usage by Tool", id: "usage") {
            UsageView()
        }
        .windowResizability(.contentSize)

        Window("AI Sessions", id: "sessions") {
            PopoverView(chrome: .window)
                .environment(store)
        }
        .defaultSize(width: 440, height: 600)

        WindowGroup("Session", id: "session", for: String.self) { $sessionId in
            if let sessionId {
                SessionDetailView(sessionId: sessionId)
                    .environment(store)
            }
        }
        .defaultSize(width: 1180, height: 760)

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

private extension LiveStore.Status {
    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

struct MenuBarLabel: View {
    let snapshot: LiveSnapshot?
    let failed: Bool
    @AppStorage("menuBarStyle") private var style = MenuBarStyle.tokensAndCount
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarItem(
            icon: MenuBarIcon.current(snapshot: snapshot, failed: failed),
            text: MenuBarItem.text(for: snapshot, style: style)
        )
            // The label is the one view that is always rendered, so this is where
            // the store picks up SwiftUI's window opener for the AppKit delegate.
            .onAppear {
                LiveStore.shared.bindWindowOpener { id, value in
                    if let value {
                        openWindow(id: id, value: value)
                    } else {
                        openWindow(id: id)
                    }
                }
            }
    }
}

/// What the menu bar shows: the icon and, by the chosen style, the numbers.
/// Its own view so the README screenshots can draw the very same item.
struct MenuBarItem: View {
    let icon: MenuBarIcon
    let text: String?

    var body: some View {
        HStack(spacing: 4) {
            image
            if let text { Text(text).monospacedDigit() }
        }
    }

    private var image: Image {
        switch icon {
        case .logo: Image(nsImage: MenuBarGlyph.logo).renderingMode(.template)
        case .logoBusy: Image(nsImage: MenuBarGlyph.busy).renderingMode(.template)
        case .waiting: Image(systemName: "hand.raised.fill")
        case .failed: Image(systemName: "exclamationmark.triangle")
        }
    }

    static func text(for snapshot: LiveSnapshot?, style: MenuBarStyle) -> String? {
        guard let snapshot else { return nil }
        let working = snapshot.busyCount + snapshot.waitingCount
        let tokens = snapshot.today.tokenLabel
        switch style {
        case .tokensAndCount: return working > 0 ? "\(working) · \(tokens)" : tokens
        case .tokens: return tokens
        case .count: return working > 0 ? "\(working)" : nil
        case .iconOnly: return nil
        }
    }
}
