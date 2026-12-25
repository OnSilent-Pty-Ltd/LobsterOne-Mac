import AppKit
import SwiftUI

/// SwiftUI goes on running a view for as long as a window holds it: closed, minimised or covered,
/// its animations are still worked out frame by frame and its tasks still run. Two things here stop
/// that. `RestingWindow` lets go of its content while it is closed, and `isOnScreen` tells the
/// content when its window is open but cannot be seen.
///
/// A window that takes its content out once it has closed and puts it back when it comes forward
/// again. Out of the window, the content's animations stop and its tasks are cancelled, as when a
/// page goes away; what the person typed and where they had scrolled to stay. Back in, its tasks
/// start afresh, so its figures are read again.
final class RestingWindow: NSWindow {
    /// Open, even while it is minimised, hidden or covered.
    private(set) var isOpen = false
    private(set) var closedAt: Date?
    /// Whether the content is worth keeping while the window is closed. Asked as it closes; content
    /// that is not kept is gone for good.
    var keepsContent: @MainActor () -> Bool = { true }
    /// The content while it is out.
    private var resting: (controller: NSViewController?, view: NSView?)?

    /// Every caller brings the window forward with this.
    override func makeKeyAndOrderFront(_ sender: Any?) {
        isOpen = true
        if let resting {
            self.resting = nil
            if let controller = resting.controller { contentViewController = controller } else { contentView = resting.view }
        }
        if NSApp.isHidden { NSApp.unhide(sender) }
        if isMiniaturized { deminiaturize(sender) }
        super.makeKeyAndOrderFront(sender)
    }

    override func close() {
        super.close()
        guard isOpen else { return }
        isOpen = false
        closedAt = Date()
        let keeping = keepsContent()
        // Once the window has faded: sooner, and it would go blank on its way out.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            rest(keeping: keeping)
        }
    }

    private func rest(keeping: Bool) {
        guard !isOpen, resting == nil else { return }
        if keeping { resting = (contentViewController, contentView) }
        contentViewController = nil
        contentView = nil
    }
}

// MARK: - On screen

private struct OnScreenKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False while the window holding the view is closed, minimised, hidden or fully covered. What
    /// moves by itself holds still meanwhile, and what asks for something again and again waits.
    var isOnScreen: Bool {
        get { self[OnScreenKey.self] }
        set { self[OnScreenKey.self] = newValue }
    }
}

extension View {
    /// Keeps `isOnScreen` true to the window for everything inside. Goes once around all that a
    /// window or a popover shows.
    func restsOffScreen() -> some View { modifier(RestsOffScreen()) }
}

private struct RestsOffScreen: ViewModifier {
    @State private var onScreen = true

    func body(content: Content) -> some View {
        content
            .environment(\.isOnScreen, onScreen)
            .background(WindowSight { onScreen = $0 }.frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct WindowSight: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> WindowSightView { WindowSightView(changed: changed) }
    func updateNSView(_ view: WindowSightView, context: Context) {}
}

/// Says when its window comes into view and when it goes out of it. Draws nothing.
final class WindowSightView: NSView {
    /// Whether any part of a window can be seen. Tests answer for themselves: a window placed off
    /// screen never counts.
    static var canBeSeen: @MainActor (NSWindow) -> Bool = { $0.isVisible && $0.occlusionState.contains(.visible) }

    private let changed: (Bool) -> Void
    private var seen = true
    private var visibility: NSKeyValueObservation?

    init(changed: @escaping (Bool) -> Void) {
        self.changed = changed
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        // Closed, minimised or hidden with the app.
        visibility = window?.observe(\.isVisible) { [weak self] _, _ in
            guard let self else { return }
            DispatchQueue.main.async { self.look() }
        }
        if let window {
            // Covered, on another Space, or behind the lock screen.
            NotificationCenter.default.addObserver(self, selector: #selector(look),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        // Not at once: this can come in the middle of a SwiftUI update, and a new window is
        // brought forward only after it has been given its content.
        DispatchQueue.main.async { [weak self] in self?.look() }
    }

    @objc private func look() {
        let now = window.map(Self.canBeSeen) ?? false
        guard now != seen else { return }
        seen = now
        changed(now)
    }
}
