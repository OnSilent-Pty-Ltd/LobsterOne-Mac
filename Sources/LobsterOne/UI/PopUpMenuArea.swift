import AppKit
import SwiftUI

/// A clear area that pops an AppKit menu below itself on mouse-down. Laid over a SwiftUI label
/// in the menu bar popover, where a menu opened by the click that also activates the app is shut
/// again by that activation. This one waits for the app to be active before it opens.
struct PopUpMenuArea: NSViewRepresentable {
    struct Item {
        let title: String
        let action: (() -> Void)?

        init(_ title: String, action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }

        private init() {
            title = ""
            action = nil
        }

        static let separator = Item()
    }

    let items: [Item]

    func makeNSView(context: Context) -> AreaView {
        let view = AreaView()
        view.items = items
        return view
    }

    func updateNSView(_ view: AreaView, context: Context) {
        view.items = items
    }

    final class AreaView: NSView {
        var items: [Item] = []

        /// The first click into the popover opens the menu instead of only focusing the window.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private var activationObserver: NSObjectProtocol?

        override func mouseDown(with event: NSEvent) {
            // A menu bar app is often still inactive when its popover takes the first click: the
            // popover's own activate() is only a request on macOS 14. The click then activates the
            // app, and AppKit ends any menu tracking that is under way when that happens, so the
            // menu flashed and shut. Finish the activation first, then pop the menu.
            guard !NSApp.isActive else { return popUpMenu() }
            activationObserver.map(NotificationCenter.default.removeObserver)
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.popUpAfterActivation() }
            }
            NSApp.activate(ignoringOtherApps: true)
            // If the activation never reports back, open the menu anyway.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.popUpAfterActivation()
            }
        }

        private func popUpAfterActivation() {
            guard let observer = activationObserver else { return }
            NotificationCenter.default.removeObserver(observer)
            activationObserver = nil
            // One more turn of the run loop lets the activation's own window shuffling settle.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                self.popUpMenu()
            }
        }

        private func popUpMenu() {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for item in items {
                guard let action = item.action else {
                    menu.addItem(.separator())
                    continue
                }
                let menuItem = ClosureMenuItem(title: item.title, run: action)
                menu.addItem(menuItem)
            }
            // Top-left of the menu just under the area, like a pull-down button.
            let origin = NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : bounds.minY - 4)
            menu.popUp(positioning: nil, at: origin, in: self)
        }
    }

    /// Runs the closure after the menu has closed, so an action that closes the popover
    /// doesn't pull the view out from under the menu.
    private final class ClosureMenuItem: NSMenuItem {
        private let run: () -> Void

        init(title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func fire() {
            DispatchQueue.main.async(execute: run)
        }
    }
}
