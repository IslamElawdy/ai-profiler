import AppKit
import SwiftUI

extension View {
    /// Runs `start` once the view is on screen and `stop` once it is not:
    /// closed, minimized, on another Space or covered entirely by other
    /// windows. A window left open behind others all day then costs nothing,
    /// where `onAppear`/`onDisappear` alone kept it measuring every 2 seconds.
    func whileOnScreen(start: @escaping () -> Void, stop: @escaping () -> Void) -> some View {
        modifier(OnScreen(start: start, stop: stop))
    }
}

private struct OnScreen: ViewModifier {
    let start: () -> Void
    let stop: () -> Void

    @State private var appeared = false
    @State private var windowVisible = true
    @State private var running = false

    func body(content: Content) -> some View {
        content
            .background(WindowVisibility { windowVisible = $0 })
            .onAppear {
                appeared = true
                update()
            }
            .onDisappear {
                appeared = false
                update()
            }
            .onChange(of: windowVisible) { update() }
    }

    /// Starts and stops in pairs, whichever order the signals arrive in.
    private func update() {
        let shouldRun = appeared && windowVisible
        guard shouldRun != running else { return }
        running = shouldRun
        if shouldRun { start() } else { stop() }
    }
}

/// Reports whether the window around it can be seen at all, as macOS
/// tracks it for exactly this purpose (`NSWindow.occlusionState`).
private struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher(onChange: onChange) }

    func updateNSView(_ view: Watcher, context: Context) {
        view.onChange = onChange
    }

    final class Watcher: NSView {
        var onChange: (Bool) -> Void
        private var observers: [NSObjectProtocol] = []

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            // A minimized window stays "visible" to macOS while the Dock
            // shows it as a live thumbnail, so minimizing is watched too.
            let changes: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
            ]
            observers = changes.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                    [weak self, weak window] _ in
                    MainActor.assumeIsolated {
                        guard let self, let window else { return }
                        self.report(window)
                    }
                }
            }
            // Not during the view update that attached this view: SwiftUI
            // ignores state changed while it is updating.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.report(window)
            }
        }

        private func report(_ window: NSWindow) {
            onChange(window.occlusionState.contains(.visible) && !window.isMiniaturized)
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

