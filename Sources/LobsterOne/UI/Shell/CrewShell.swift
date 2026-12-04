import SwiftUI

/// Crew's pages in the app window. `changes` is what a crew member changed in their charter,
/// opened from the menu bar or from Agents; it has no row of its own in the sidebar.
enum CrewPage: Hashable {
    case overview, calendar, digest, hire
    case changes(String)
}

struct CrewSidebarPages: View {
    @Binding var page: CrewPage

    var body: some View {
        ShellPages(pages: [(.overview, "Today"), (.calendar, "Calendar"), (.digest, "Digest"), (.hire, "Hire")], page: $page)
    }
}

/// SCAFFOLD: hosts the existing Crew windows' views as they are, until each is fitted to the
/// app window's page area and the first page gets its scene.
struct CrewView: View {
    @ObservedObject var team: TeamMonitor
    @ObservedObject var calendar: CrewCalendarMonitor
    @Binding var page: CrewPage
    let ask: (DiskQuestion) -> Void

    var body: some View {
        switch page {
        case .overview, .calendar:
            CrewCalendarView(calendar: calendar, team: team, close: { page = .overview })
        case .digest:
            CrewDigestView(monitor: team, close: { page = .overview })
        case .hire:
            HireView(onChange: { Task { await team.refresh() } }, close: { page = .overview })
        case .changes(let member):
            let note = team.report.notes[member]
            CrewChangesView(
                name: note?.displayName ?? TeamScanner.title(member), face: note?.face,
                changes: team.changes(for: member),
                attention: team.report.attention.first { $0.member == member && $0.kind != .notebookFull }?.kind,
                keep: { Task { await team.acceptCharter(member); await team.markSeen(member) }; page = .overview },
                restore: { Task { await team.restoreCharter(member); await team.markSeen(member) }; page = .overview },
                done: { Task { await team.markSeen(member) }; page = .overview })
        }
    }
}
