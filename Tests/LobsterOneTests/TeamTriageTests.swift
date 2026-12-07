import Foundation
import Testing
@testable import LobsterOne

struct TeamTriageTests {
    @Test func waitingNamesWhatIsOpenOrNothing() {
        #expect(TeamFormat.waiting(findings: 36, decisions: 1) == "36 to review \u{00B7} 1 decision")
        #expect(TeamFormat.waiting(findings: 1, decisions: 0) == "1 to review")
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

struct TeamFormatWordsTests {
    @Test func shortCutsAtAWord() {
        #expect(TeamFormat.short("Check the Mac app for dependencies we no longer use", 24) == "Check the Mac app for\u{2026}")
        #expect(TeamFormat.short("Short", 24) == "Short")
        #expect(TeamFormat.short("First line\nsecond", 24) == "First line")
    }

    @Test func foundSaysWhenPlainly() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10))!
        #expect(TeamFormat.found("2026-12-07", now: now, calendar: cal) == "Found today")
        #expect(TeamFormat.found("2026-12-06", now: now, calendar: cal) == "Found yesterday")
        #expect(TeamFormat.found("2026-11-30", now: now, calendar: cal) == "Found Mon 30 Nov")
        #expect(TeamFormat.found("soon", now: now, calendar: cal) == "Found soon")
    }
}

struct CrewFixedTests {
    private func finding(_ status: CrewFinding.Status, _ place: String = "A.swift:1") -> CrewFinding {
        CrewFinding(status: status, date: "2026-12-07", project: "LobsterOne-Mac", place: place, summary: "The token is logged.")
    }

    @Test func fixedIsReadAndWrittenLikeTheOthers() {
        let text = "- [fixed] 2026-12-07 | LobsterOne-Mac | A.swift:1 | The token is logged."
        #expect(CrewFindings.parse(text).first?.status == .fixed)
        let kept = "- [kept] 2026-12-07 | LobsterOne-Mac | A.swift:1 | The token is logged."
        #expect(CrewFindings.setting(.fixed, for: finding(.kept).id, in: kept) == text)
    }

    @Test func onlyKeptFindingsCountAsFixed() {
        let before = [finding(.kept), finding(.open, "B.swift:2"), finding(.kept, "C.swift:3")]
        let after = [finding(.fixed), finding(.fixed, "B.swift:2"), finding(.kept, "C.swift:3")]
        // An open finding a reviewer marked fixed on its own was never agreed to; it is not counted.
        #expect(CrewFindings.fixed(before: before, after: after) == [finding(.kept).id])
    }

    @Test func theChartersRuleNamesTheOneChangeAllowed() {
        let rule = CrewFindings.instructions(logPath: "~/ledger.md")
        #expect(rule.contains("change that [kept] to [fixed]"))
        #expect(CrewFindings.recheckRule(project: "App", count: 2).contains("2 findings for App"))
    }

    @Test func aFixIsTheNewsWhenThereIsOne() {
        var run = CrewRun(job: UUID(), due: Date(), state: .done, findings: 0)
        #expect(CrewJobNotifier.outcome(run, name: "Wren").detail == "Nothing found.")
        run.fixed = 1
        #expect(CrewJobNotifier.outcome(run, name: "Wren").detail == "Confirmed 1 fix. Nothing new found.")
        run.findings = 2
        run.fixed = 3
        #expect(CrewJobNotifier.outcome(run, name: "Wren").detail == "Confirmed 3 fixes. 2 findings.")
    }
}

struct CrewHandoffTests {
    @Test func theShellNeverReadsAPathAsCode() {
        #expect(CrewHandoff.quoted("/Users/me/it's here") == "'/Users/me/it'\\''s here'")
        let script = CrewHandoff.script(folder: URL(fileURLWithPath: "/p/My App"), brief: URL(fileURLWithPath: "/s/b.txt"),
                                        claude: "/usr/local/bin/claude")
        #expect(script.contains("cd -- '/p/My App' || exit 1"))
        #expect(script.contains("brief=\"$(cat -- '/s/b.txt')\""))
        #expect(script.hasSuffix("exec '/usr/local/bin/claude' \"$brief\""))
    }

    @Test func theBriefQuotesTheReviewerAndAsksForACheckFirst() {
        let finding = CrewFinding(status: .kept, date: "2026-12-07", project: "LobsterOne-Mac", place: "Sources/A.swift:12",
                                  summary: "(suspected) the token is logged.")
        let brief = CrewHandoff.brief(finding, reviewer: "Wren")
        #expect(brief.contains("\"The token is logged.\""))
        #expect(brief.contains("Where: Sources/A.swift:12"))
        #expect(brief.contains("First check that it is still true"))
    }

    @Test func theProjectIsFoundBesideAJobFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["App", "Site"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let finding = CrewFinding(status: .kept, date: "2026-12-07", project: "Site", place: "-", summary: "Missing.")
        #expect(CrewHandoff.projectFolder(finding, near: [root.appendingPathComponent("App").path])?.lastPathComponent == "Site")
        var elsewhere = finding
        elsewhere = CrewFinding(status: .kept, date: elsewhere.date, project: "../etc", place: "-", summary: "x")
        #expect(CrewHandoff.projectFolder(elsewhere, near: [root.appendingPathComponent("App").path]) == nil)
    }
}

struct CrewProjectPlacesTests {
    @Test func aChosenFolderIsFoundWhateverItIsCalled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let chosen = root.appendingPathComponent("checkout")
        try FileManager.default.createDirectory(at: chosen.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try "x".write(to: chosen.appendingPathComponent("Sources/A.swift"), atomically: true, encoding: .utf8)
        let places = CrewProjectPlaces(supportDirectory: root.appendingPathComponent("support"))
        places.remember("LobsterOne-Mac", at: chosen)
        let finding = CrewFinding(status: .kept, date: "2026-12-07", project: "LobsterOne-Mac", place: "Sources/A.swift:3", summary: "x")
        let elsewhere = [root.appendingPathComponent("Projects").path]
        #expect(CrewHandoff.projectFolder(finding, near: elsewhere) == nil)
        #expect(CrewHandoff.projectFolder(finding, near: elsewhere, remembered: places.load())?.path == chosen.path)
        #expect(TeamFormat.locate(finding, near: elsewhere, remembered: places.load())?.lastPathComponent == "A.swift")
    }
}
