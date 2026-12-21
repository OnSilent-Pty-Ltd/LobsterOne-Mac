import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders Crew's Today page to PNG files from sample data: three crew members and today's three
/// jobs, one done, one running, one later. The calendar lives in a scratch folder and no job runs.
/// Runs only when CREW_SHOTS names a folder.
@MainActor
final class CrewPageShotsTests: XCTestCase {
    func testShots() async throws {
        guard let folder = ProcessInfo.processInfo.environment["CREW_SHOTS"] else { throw XCTSkip("CREW_SHOTS not set") }
        _ = BrandFonts.registered
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
        func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Date {
            cal.date(byAdding: .day, value: days, to: cal.date(bySettingHour: hour, minute: minute, second: 0, of: now)!)!
        }
        let members = [
            CrewRowShotsTests.member("Wren", face: "wren", title: "Security reviewer", ranAgo: 6 * 3600),
            CrewRowShotsTests.member("Ivy", face: "ivy", title: "Upkeep reviewer", ranAgo: 26 * 3600),
            CrewRowShotsTests.member("Finn", face: "finn", title: "Copy editor", ranAgo: nil),
        ]
        let review = CrewJob(agent: "wren", task: "Security review of yesterday's changes", folder: "/Users/me/LobsterOne-Mac",
                             repeats: .daily, first: at(9, days: -10))
        let upkeep = CrewJob(agent: "ivy", task: "Upkeep pass on the Mac app", folder: "/Users/me/LobsterOne-Mac",
                             repeats: .weekdays, first: at(14, 30, days: -10))
        let copy = CrewJob(agent: "finn", task: "Copy pass on the website's new pages", folder: "/Users/me/Marketing",
                           repeats: .weekly, first: at(17, days: -7))
        var file = CrewCalendarFile()
        file.jobs = [review, upkeep, copy]
        file.runs = [CrewRun(job: review.id, due: at(9), state: .done, started: at(9), finished: at(9, 12)),
                     CrewRun(job: upkeep.id, due: at(14, 30), state: .running, started: at(14, 30))]
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("crew-shots-\(UUID().uuidString)")
        let store = CrewCalendarStore(supportDirectory: scratch)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try store.save(file)
        let calendar = CrewCalendarMonitor(store: store, calendar: cal, now: { now },
                                           run: { _ in .init(state: .done, report: "") })
        calendar.start()
        let snapshot = TeamSnapshot(scannedAt: now, members: members)
        let team = TeamMonitor(scan: { _ in snapshot }, crew: { members }, now: { now })
        await team.refresh()

        for dark in [false, true] {
            let view = CrewView(team: team, calendar: calendar, page: .constant(.overview), ask: { _ in })
            let size = CGSize(width: AppWindow.size.width - AppShellView.sidebarWidth - 1, height: AppWindow.size.height)
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(LanternPalette.canvas))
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
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("crew-today\(dark ? "-dark" : "").png"))
            window.orderOut(nil)
        }
        try? FileManager.default.removeItem(at: scratch)
    }
}
