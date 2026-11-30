import Foundation
import Testing
@testable import LobsterOne

struct TeamTriageTests {
    @Test func waitingNamesWhatIsOpenOrNothing() {
        #expect(TeamFormat.waiting(findings: 36, decisions: 1) == "36 findings \u{00B7} 1 decision")
        #expect(TeamFormat.waiting(findings: 1, decisions: 0) == "1 finding")
        #expect(TeamFormat.waiting(findings: 0, decisions: 2) == "2 decisions")
        #expect(TeamFormat.waiting(findings: 0, decisions: 0) == nil)
    }

    @Test func nextIsShortForARow() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9)))  // a Monday
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
        }
        #expect(TeamFormat.next(try at(30, 17), now: now, calendar: calendar) == "at 17:00")
        #expect(TeamFormat.next(try at(30, 8).addingTimeInterval(86_400), now: now, calendar: calendar) == "tomorrow")
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 18)))
        #expect(TeamFormat.next(sunday, now: now, calendar: calendar) == "Sun 18:00")
        let later = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18)))
        #expect(TeamFormat.next(later, now: now, calendar: calendar) == "14 Dec")
    }

    @Test func locateFindsTheFileInAJobFolderOrItsNeighbour() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = root.appendingPathComponent("Backend")
        let site = root.appendingPathComponent("Site/home")
        try FileManager.default.createDirectory(at: backend, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try "x".write(to: site.appendingPathComponent("content.ts"), atomically: true, encoding: .utf8)
        try "x".write(to: backend.appendingPathComponent("app.py"), atomically: true, encoding: .utf8)
        func finding(_ project: String, _ place: String) -> CrewFinding {
            CrewFinding(status: .open, date: "2026-11-30", project: project, place: place, summary: "s")
        }
        let folders = [backend.path]
        #expect(TeamFormat.locate(finding("Backend", "app.py:12"), near: folders)?.lastPathComponent == "app.py")
        // The site is not a job folder, but sits beside one.
        #expect(TeamFormat.locate(finding("Site", "home/content.ts:49"), near: folders)?.lastPathComponent == "content.ts")
        #expect(TeamFormat.locate(finding("Site", "home/content.ts"), near: folders) != nil)
        #expect(TeamFormat.locate(finding("Site", "home/missing.ts:1"), near: folders) == nil)
        #expect(TeamFormat.locate(finding("Site", "home"), near: folders) == nil)
        #expect(TeamFormat.locate(finding("Site", "-"), near: folders) == nil)
        // Nothing outside the project.
        #expect(TeamFormat.locate(finding("Site", "../Backend/app.py"), near: folders) == nil)
        #expect(TeamFormat.locate(finding("..", "Backend/app.py"), near: folders) == nil)
        #expect(TeamFormat.locate(finding("Site", "/etc/hosts"), near: folders) == nil)
        #expect(TeamFormat.locate(finding("Backend", "app.py"), near: []) == nil)
    }
}
