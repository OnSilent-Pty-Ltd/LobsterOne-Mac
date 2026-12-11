import AppKit
import SwiftUI

/// A clear area that pops an AppKit menu below itself on mouse-down. Laid over a SwiftUI label
/// in the menu bar popover, where a SwiftUI `Menu` closes again on the click that activates the
/// app: `popUp` runs its own tracking loop, so the activation that lands meanwhile can't end it.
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

        override func mouseDown(with event: NSEvent) {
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
