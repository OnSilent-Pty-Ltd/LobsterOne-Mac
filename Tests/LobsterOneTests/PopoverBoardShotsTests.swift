import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders the popover's leaderboard with reactions, and the emoji strip, to PNG files from
/// sample data. Runs only when POPOVER_SHOTS names a folder.
@MainActor
final class PopoverBoardShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["POPOVER_SHOTS"] else { throw XCTSkip("POPOVER_SHOTS not set") }
        let race = DashboardRace(yourRank: 2, rows: [
            .init(rank: 1, name: "Tina", value: 517, isYou: false, userId: "u-tina"),
            .init(rank: 2, name: "Pierre", value: 122, isYou: true, userId: "u-me"),
            .init(rank: 3, name: "David", value: 15, isYou: false, userId: "u-david"),
        ])
        let reactions = BoardReactions(counts: ["u-tina": ["🔥": 2, "👏": 1], "u-me": ["🚀": 1]], mine: ["u-tina": "🔥"])
        let service = DashboardService(today: nil, burn: nil, state: .loading, nearYou: ["lines_net": race],
                                       boardReactions: ["lines_net": reactions])
        for dark in [false, true] {
            let view = VStack(alignment: .leading, spacing: 0) {
                LauncherLeaderboardRow(service: service, isOpen: false, open: {})
                ReactionStrip(name: "David", mine: nil, pick: { _ in }, close: {})
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
            shot(dark ? "popover-board-dark" : "popover-board", view, folder, dark: dark)
            let asking = DashboardService(today: nil, burn: nil, state: .loading, nearYou: ["lines_net": race],
                                          commitFolders: CommitFolders(waiting: ["Desktop", "Documents"]))
            shot(dark ? "popover-commits-dark" : "popover-commits", LauncherLeaderboardRow(service: asking, isOpen: false, open: {}), folder, dark: dark)
        }
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool) {
        let size = CGSize(width: 330, height: 250)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top).background(PopoverPalette.background))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
