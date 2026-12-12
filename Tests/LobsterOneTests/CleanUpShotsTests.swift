import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders Clean up's overview and the "Keep this Mac fast" pages from this Mac's real data, to PNG
/// files. Reads only: automatic clearing and skipping are off in the defaults it uses. Runs only
/// when CLEANUP_SHOTS names a folder; the look can take a minute on a Mac with big repositories.
@MainActor
final class CleanUpShotsTests: XCTestCase {
    func testShots() async throws {
        guard let folder = ProcessInfo.processInfo.environment["CLEANUP_SHOTS"] else { throw XCTSkip("CLEANUP_SHOTS not set") }
        _ = BrandFonts.registered
        let defaults = UserDefaults(suiteName: "cleanup-shots-\(UUID().uuidString)")!
        defaults.set(true, forKey: DiskAccess.allowedKey)
        let disk = DiskMonitor(worktrees: WorktreeMonitor(defaults: defaults))
        await disk.refresh()
        // Spotlight's counts and the folder sizes come in one at a time after the look.
        for _ in 0..<120 where disk.speed.indexedTotal == nil || disk.speed.backupBytes == nil {
            try await Task.sleep(for: .seconds(1))
        }
        let pages: [(String, DiskView.Page)] = [("01-overview", .overview), ("02-spotlight", .spotlight), ("03-backups", .backups),
                                                ("04-icloud", .icloud), ("05-simulators", .items(.simulator))]
        for (name, page) in pages { shot(name, disk, page, folder, dark: false) }
        shot("06-overview-dark", disk, .overview, folder, dark: true)
        disk.speed.showSynced([ICloudCheck.Repository(path: NSHomeDirectory() + "/Desktop/LobsterOne", place: "Desktop", worktrees: 3)])
        shot("07-icloud-synced", disk, .icloud, folder, dark: false)
        shot("08-overview-synced", disk, .overview, folder, dark: false)
    }

    private func shot(_ name: String, _ disk: DiskMonitor, _ page: DiskView.Page, _ folder: String, dark: Bool) {
        // The overview scrolls; it is drawn tall enough to show all of it.
        let size = CGSize(width: AppWindow.size.width - AppShellView.sidebarWidth - 1, height: page == .overview ? 1320 : AppWindow.size.height)
        let view = DiskView(monitor: disk, page: .constant(page), ask: { _ in })
            .font(DiskFont.sans(14))
            .foregroundStyle(PopoverPalette.text)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(PopoverPalette.background))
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
