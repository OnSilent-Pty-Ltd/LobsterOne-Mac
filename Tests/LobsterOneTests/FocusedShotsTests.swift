import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders the screensaver edition's popover and window to PNG files.
/// Runs only when FOCUSED_SHOTS names a folder. Reads this Mac's screensaver choice; changes nothing.
@MainActor
final class FocusedShotsTests: XCTestCase {
    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["FOCUSED_SHOTS"] else { throw XCTSkip("FOCUSED_SHOTS not set") }
        #if DEBUG
        _ = BrandFonts.registered
        Toolbox.shared.hold(to: [.screensaver])
        defer {
            Toolbox.shared.hold(to: [])
            SettingsView.screensaverStateOverride = nil
        }
        let controller = StatusBarController()
        let states: [(String, Bool, ScreensaverSystemState)] = [
            ("not-installed", false, .init(choice: .other("Ventura"), idleSeconds: 300)),
            ("not-chosen", true, .init(choice: .other("Ventura"), idleSeconds: 300)),
            ("in-use", true, .init(choice: .lobsterOne, idleSeconds: 300)),
        ]
        for (name, installed, system) in states {
            SettingsView.screensaverStateOverride = (installed, "2026.12.23", system)
            shot("popover-\(name)", PopoverRoot(controller: controller).fixedSize(), folder)
        }
        shot("popover-in-use-dark", PopoverRoot(controller: controller).fixedSize(), folder, dark: true)

        for (name, tab) in [("window-screensaver", SettingsTab.screensaver), ("window-settings", .preferences), ("window-account", .account)] {
            let settings = SettingsRouter()
            settings.tab = tab
            let router = ShellRouter()
            router.attach(settings)
            router.place = .settings(tab)
            var view = SettingsView(router: settings, sourceStatuses: [], onDisconnect: { _ in }, onAddTool: { _ in }, onRefreshSources: { [] })
            view.embedded = true
            view.onRunSetupGuide = {}
            view.onSignIn = {}
            let parts = ShellParts(dashboard: controller.dashboard, awake: nil, disk: controller.diskMonitor, team: controller.teamMonitor,
                                   calendar: controller.calendarMonitor, crewEnabled: true, settingsRouter: settings,
                                   makeSettings: { view }, signIn: {})
            shot(name, AppShellView(router: router, parts: parts, settings: view), folder)
        }
        #endif
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool = false) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
