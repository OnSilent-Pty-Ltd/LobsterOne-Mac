import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders every Settings page as the app window shows it, to PNG files, for design review.
/// Runs only when SETTINGS_SHOTS names a folder. Reads this Mac's settings; changes nothing.
@MainActor
final class SettingsShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["SETTINGS_SHOTS"] else { throw XCTSkip("SETTINGS_SHOTS not set") }
        _ = BrandFonts.registered
        #if DEBUG
        SettingsView.screensaverStateOverride = (true, "2026.12.18", ScreensaverSystemState(choice: .lobsterOne, idleSeconds: 300))
        #endif
        let dark = ProcessInfo.processInfo.environment["SETTINGS_SHOTS_DARK"] != nil
        for tab in SettingsTab.allCases {
            let router = SettingsRouter()
            router.tab = tab
            var view = SettingsView(router: router, sourceStatuses: [], onDisconnect: { _ in }, onAddTool: { _ in }, onRefreshSources: { [] })
            view.embedded = true
            view.account = SettingsAccount(email: "sample@example.com", claudePlan: "Max 5x", keyPrefix: "lo_sample")
            let size = CGSize(width: AppWindow.size.width - AppShellView.sidebarWidth - 1, height: AppWindow.size.height)
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            window.orderFront(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(tab.rawValue)\(dark ? "-dark" : "").png"))
            window.orderOut(nil)
        }
    }
}
