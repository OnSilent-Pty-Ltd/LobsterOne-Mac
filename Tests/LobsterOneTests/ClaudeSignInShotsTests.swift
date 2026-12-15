import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders the popover's Claude Code sign-in line in each state to PNG files. Runs only when
/// CLAUDE_SIGNIN_SHOTS names a folder.
@MainActor
final class ClaudeSignInShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["CLAUDE_SIGNIN_SHOTS"] else { throw XCTSkip("CLAUDE_SIGNIN_SHOTS not set") }
        let states: [(name: String, state: ClaudeSignInState, waiting: Bool)] = [
            ("ending", .endingSoon(endsAt: Date().addingTimeInterval(5.5 * 3600)), false),
            ("ended", .ended(since: Date()), false),
            ("waiting", .ended(since: Date()), true),
        ]
        for dark in [false, true] {
            for item in states {
                let controller = StatusBarController()
                controller.quotaState.planTier = "max"
                controller.quotaState.isOffline = false
                controller.quotaState.lastUpdated = Date()
                controller.claudeSignIn = item.state
                controller.claudeSigningIn = item.waiting
                shot("claude-signin-\(item.name)\(dark ? "-dark" : "")", MenuPopoverView(controller: controller), folder, dark: dark)
            }
        }
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool) {
        let size = CGSize(width: MenuPopoverView.width, height: 420)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top).background(PopoverPalette.background))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
