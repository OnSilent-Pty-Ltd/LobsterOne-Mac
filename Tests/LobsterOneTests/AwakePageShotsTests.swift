import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders Awake's overview to PNG files: let sleep, and held while agents work. Sample state only;
/// nothing is held for real. Runs only when AWAKE_SHOTS names a folder.
@MainActor
final class AwakePageShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["AWAKE_SHOTS"] else { throw XCTSkip("AWAKE_SHOTS not set") }
        _ = BrandFonts.registered
        for (name, hold, dark) in [("awake-sleeps", AwakeHold.none, false), ("awake-agents", AwakeHold.agents, false),
                                   ("awake-agents-dark", AwakeHold.agents, true)] {
            let model = AwakeModel(hold: hold)
            let view = AwakeView(model: model, page: .constant(.overview), ask: { _ in })
            let size = CGSize(width: AppWindow.size.width - AppShellView.sidebarWidth - 1, height: AppWindow.size.height)
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(LanternPalette.canvas))
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            window.orderFront(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            window.orderOut(nil)
        }
    }
}
