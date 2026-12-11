import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders the popover with the "What's new" card, full and with one row, light and dark, to PNG
/// files from sample data. Runs only when INBOX_SHOTS names a folder.
@MainActor
final class InboxCardShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["INBOX_SHOTS"] else { throw XCTSkip("INBOX_SHOTS not set") }
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let full: [InboxItem] = [
            InboxItem(id: "dm-1", kind: .message(threadId: "1"), person: "Maya Okafor", avatarURL: nil,
                      action: "sent you a message", detail: "\u{201C}How do you keep cost that low on Opus?\u{201D}",
                      emoji: "💬", at: ago(2)),
            InboxItem(id: "n1", kind: .reaction, person: "Dev Patel", avatarURL: nil, action: "gave you 🔥",
                      detail: "On the Everyone today leaderboard", emoji: "🔥", at: ago(14)),
            InboxItem(id: "f1", kind: .follower, person: "Lena Brooks", avatarURL: nil, action: "started following you",
                      detail: "Follow back to race them on your Following board.", emoji: "👋", at: ago(9)),
            InboxItem(id: "r1", kind: .rank, person: nil, avatarURL: nil, action: "You're #7 on the weekly Lines board",
                      detail: "Up 5 places since yesterday. Top 10 now.", emoji: "📈", at: ago(30)),
            InboxItem(id: "n2", kind: .achievement, person: nil, avatarURL: nil, action: "Achievement unlocked: Night Owl",
                      detail: "Shipped code after midnight five nights running", emoji: "🏆", at: ago(65)),
            InboxItem(id: "n3", kind: .reaction, person: "Aiko", avatarURL: nil, action: "gave kudos on your post",
                      detail: "Refactored the billing worker in one session", emoji: "👏", at: ago(190)),
        ]
        let social = [full[0], full[2], full[3], full[1]]
        for (name, items, notifications, messages) in [("inbox-full", social, 7, 1), ("inbox-one", [full[3]], 1, 0)] {
            for dark in [false, true] {
                let controller = StatusBarController(dashboard: DashboardService(today: nil, burn: nil, state: .loading),
                                                     inbox: InboxService(items: items))
                // Messages first: a bell count with no messages yet would prune the message row.
                controller.messagesUnreadChanged(messages)
                controller.notificationsUnreadChanged(notifications)
                shot(dark ? "\(name)-dark" : name, MenuPopoverView(controller: controller), folder, dark: dark)
            }
        }
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool) {
        let host = NSHostingView(rootView: view)
        let size = CGSize(width: MenuPopoverView.width, height: max(200, host.fittingSize.height))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
