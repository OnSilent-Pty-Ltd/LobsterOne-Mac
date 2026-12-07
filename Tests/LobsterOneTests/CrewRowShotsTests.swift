import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders crew rows to PNG files from sample data, at the popover's width. Runs only when
/// CREW_SHOTS names a folder.
@MainActor
final class CrewRowShotsTests: XCTestCase {
    static let now = Date()

    static func member(_ name: String, face: String, title: String?, ranAgo: TimeInterval?) -> TeamMember {
        var member = TeamMember(name: name.lowercased(), description: nil, model: nil, memoryScope: "user",
                                charterURL: URL(fileURLWithPath: "/tmp/agents/\(name.lowercased()).md"),
                                charterModified: nil, notebook: nil)
        if let title { member.persona = .init(name: name, face: face, title: title) }
        member.usage.runs = 2
        member.usage.tokens = 123_000
        member.usage.lastRun = ranAgo.map { now.addingTimeInterval(-$0) }
        return member
    }

    static func note(_ count: Int) -> CrewNote {
        var note = CrewNote()
        note.findings = (0..<count).map {
            CrewFinding(status: .open, date: "2026-12-06", project: "LobsterOne-Mac", place: "Sources/App.swift:\(40 + $0)",
                        summary: "The session token is written to the debug log when sign-in fails.")
        }
        note.scheduled = Set(note.findings.map(\.id))
        note.hasHistory = true
        return note
    }

    static let folders = ["/Users/me/LobsterOne-Mac", "/Users/me/Backend"]

    static func desk(next: TimeInterval?, task: String = "Upkeep pass") -> CrewDesk {
        var desk = CrewDesk()
        desk.folders = folders
        if let next {
            let job = CrewJob(agent: "x", task: task, folder: folders[0], repeats: .weekly, first: now.addingTimeInterval(next))
            desk.plate = [(job, now.addingTimeInterval(next))]
        }
        return desk
    }

    private func row(_ member: TeamMember, _ note: CrewNote, attention: CrewAttention? = nil, working: Bool = false,
                     desk: CrewDesk? = nil, expanded: Bool = false) -> some View {
        TeamMemberRow(member: member, note: note, attention: attention, isWorking: working, desk: desk ?? Self.desk(next: nil), now: Self.now,
                      isExpanded: expanded, toggle: {}, open: { _ in }, read: { _ in }, give: { _ in }, remove: {})
    }

    func testShots() async throws {
        guard let folder = ProcessInfo.processInfo.environment["CREW_SHOTS"] else { throw XCTSkip("CREW_SHOTS not set") }
        _ = BrandFonts.registered
        let wren = Self.member("Wren", face: "wren", title: "Security reviewer", ranAgo: 20 * 3600)
        let ivy = Self.member("Ivy", face: "ivy", title: "Upkeep reviewer", ranAgo: nil)
        let finn = Self.member("Finn", face: "finn", title: "Copy editor", ranAgo: 60)
        let mine = Self.member("release-notes", face: "", title: nil, ranAgo: nil)
        let edited = CrewAttention(kind: .charterEdited, member: "ivy", displayName: "Ivy", face: nil, id: "x")
        let list = VStack(spacing: 0) {
            row(wren, Self.note(3))
            Divider()
            row(Self.member("Bram", face: "bram", title: "Release reviewer", ranAgo: nil), Self.note(0), desk: Self.desk(next: 26 * 3600))
            Divider()
            row(finn, Self.note(0), working: true)
            Divider()
            row(ivy, Self.note(0))
            Divider()
            row(ivy, Self.note(0), attention: edited)
            Divider()
            row(mine, Self.note(1))
        }
        for dark in [false, true] {
            shot("01-rows" + (dark ? "-dark" : ""), list, folder, dark: dark, height: 380)
        }
        shot("02-review", row(wren, Self.note(3), desk: Self.desk(next: 9 * 3600, task: "Security pass on what merged today"), expanded: true),
             folder, dark: false, height: 470)
        shot("03-assign", row(ivy, Self.note(0), desk: Self.desk(next: 3 * 86_400), expanded: true), folder, dark: false, height: 300)
        let composer = VStack(alignment: .leading, spacing: 14) {
            CrewAssignBox(name: "Ivy", agent: "ivy", folders: Self.folders, calendar: .current, give: { _ in }, more: { _ in },
                          typing: .constant(false), composing: true, task: "Check the Mac app for dependencies we no longer use")
            CrewAssignBox(name: "Ivy", agent: "ivy", folders: Self.folders, calendar: .current, give: { _ in }, more: { _ in },
                          typing: .constant(false), composing: true)
        }
        .padding(14)
        .background(PopoverPalette.cardHover)
        shot("04-composer", composer, folder, dark: false, height: 200)
        shot("04-composer-dark", composer, folder, dark: true, height: 200)
        let crew = [wren, Self.member("Finn", face: "finn", title: "Copy editor", ranAgo: nil),
                    Self.member("Cora", face: "cora", title: "SEO specialist", ranAgo: nil), ivy]
        let team = TeamMonitor(scan: { TeamSnapshot(scannedAt: $0, members: crew) }, crew: { crew })
        await team.refresh()
        for (name, open) in [("06-page-top", wren.id), ("07-page-middle", "cora"), ("08-page-closed", "")] {
            shot(name, TeamView(monitor: team, weekTokens: nil, now: Self.now, perform: { _ in }, expandedID: open)
                .padding(.vertical, 12).background(PopoverPalette.background),
                 folder, dark: false, height: 620)
        }
        let wrenFindings = [
            CrewFinding(status: .fixed, date: "2026-12-01", project: "LobsterOne-Mac", place: "Sources/Auth/SignIn.swift:142",
                        summary: "The session token is written to the debug log when sign-in fails."),
            CrewFinding(status: .kept, date: "2026-12-07", project: "LobsterOne-Mac", place: "Sources/LobsterOne/UI/TeamView.swift:834",
                        summary: "The row composer defaults the folder to the first one the crew has used, and Return with Now starts a run at once."),
        ]
        let desk = CrewLedgerDesk(team: TeamMonitor(scan: { TeamSnapshot(scannedAt: $0, members: []) }), member: wren, name: "Wren",
                                  findings: .constant(wrenFindings), locate: { _ in nil },
                                  project: { _ in URL(fileURLWithPath: "/Users/me/LobsterOne-Mac") }, recheck: { _ in }, reload: {})
        shot("05-to-fix", desk, folder, dark: false, height: 520, width: 760)
        shot("03-assign-dark", row(ivy, Self.note(0), desk: Self.desk(next: 3 * 86_400), expanded: true), folder, dark: true, height: 300)
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool, height: CGFloat,
                               width: CGFloat = MenuPopoverView.width) {
        let size = CGSize(width: width, height: height)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top)
            .background(LanternPalette.card))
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
