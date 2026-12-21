import SwiftUI

/// Crew's pages in the app window. `changes` is what a crew member changed in their charter,
/// opened from the menu bar or from Agents; it has no row of its own in the sidebar. Nor has `file`,
/// a member's ledger, charter or notebook, read in place. `assign` is a new job for one member,
/// with the words typed on their row; `run` is one time a job was due. Both open the calendar.
enum CrewPage: Hashable {
    case overview, calendar, digest, hire
    case changes(String)
    case file(String, CrewFileKind)
    case assign(String, String)
    case run(UUID, Date)
    /// The report of a job asked for now, outside the calendar: the member, the run.
    case report(String, UUID)
    /// One of your own agents, to send to the community library; or a hired library member's update.
    case submit(String)
    case update(String)
}

struct CrewSidebarPages: View {
    @Binding var page: CrewPage

    var body: some View {
        ShellPages(pages: Self.pages, page: $page)
    }

    static let pages: [(CrewPage, String)] = [(.overview, "Today"), (.hire, "Hire"), (.calendar, "Calendar"), (.digest, "Digest")]
}

/// Crew's pages: today's jobs as a scene first, then the calendar, the digest and hiring.
struct CrewView: View {
    @ObservedObject var team: TeamMonitor
    @ObservedObject var calendar: CrewCalendarMonitor
    @Binding var page: CrewPage
    let ask: (DiskQuestion) -> Void
    /// How the calendar opens when Today sends the person there: on the job editor, or on one job.
    /// Used once, so the sidebar's Calendar row still opens on the week.
    @State private var opening: (mode: CrewCalendarView.Mode, pick: CrewCalendarView.Pick?)?

    var body: some View {
        switch page {
        case .overview:
            ScrollView { overview }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .lanternActionBar(isReading ? nil : members.isEmpty
                                  ? "A crew member takes jobs you give them, on a schedule."
                                  : "Give the crew a job: once, or on a schedule.") {
                    // Nothing to offer until it is known whether there is a crew to give a job to.
                    if !isReading { actions(nobody: members.isEmpty) }
                }
                .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
        case .calendar:
            CrewCalendarView(calendar: calendar, team: team, mode: opening?.mode ?? .week, pick: opening?.pick,
                             close: { page = .overview })
                .onAppear { opening = nil }
                // New jobs need the crew; read it here too, in case Calendar is the first Crew page opened.
                .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
        case .assign(let agent, let task):
            CrewCalendarView(calendar: calendar, team: team, mode: .editor(editing: nil), preset: (agent, task),
                             close: { page = .overview })
                .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
        case .run(let job, let due):
            CrewCalendarView(calendar: calendar, team: team, mode: .week, pick: .init(job: job, due: due),
                             close: { page = .overview })
        case .report(let agent, let id):
            let run = calendar.direct.first { $0.id == id }
            let who = team.snapshot?.members.first { $0.name == agent }?.displayName ?? TeamScanner.title(agent)
            CrewReportSheet(report: .init(
                id: id.uuidString, title: "\(who)\u{2019}s report",
                subtitle: [run.map { TeamFormat.short($0.task, 80) }, run.map { URL(fileURLWithPath: $0.folder).lastPathComponent },
                           run.flatMap { $0.finished }.map { TeamFormat.when($0, now: Date()) }].compactMap { $0 }.joined(separator: " \u{00B7} "),
                text: calendar.report(direct: id) ?? run?.note ?? "There is no report for this run."),
                close: { page = .overview })
        case .digest:
            CrewDigestView(monitor: team, close: { page = .overview })
                // Whom the digest covers is read against the crew, so read it here too.
                .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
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
        case .submit(let name):
            let url = team.snapshot?.members.first { $0.name == name }?.charterURL
                ?? CrewInstaller().agentsDirectory.appendingPathComponent("\(name).md")
            CommunitySubmitView(agent: name, charterURL: url, close: { page = .overview })
                .id(name)
        case .update(let name):
            if let member = team.snapshot?.members.first(where: { $0.name == name }) {
                CommunityUpdateView(member: member, onChange: { Task { await team.refresh() } }, close: { page = .overview })
                    .id(name)
            } else {
                LanternLoader(label: "Reading the crew", style: .page)
                    .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
            }
        case .file(let name, let kind):
            let member = team.snapshot?.members.first { $0.name == name }
            CrewFileView(team: team, member: member, name: member?.displayName ?? TeamScanner.title(name),
                         face: member?.persona?.face, kind: kind, folders: calendar.file.jobs.flatMap(\.folders),
                         open: { page = .file(name, $0) }, close: { page = .overview },
                         recheck: { folder in
                             let project = URL(fileURLWithPath: folder).lastPathComponent
                             calendar.runNow(agent: name, task: "Look again at what you raised in \(project) that I marked [kept], and mark what is fixed.",
                                             folder: folder)
                         })
                .task { await team.refresh(ifOlderThan: TeamMonitor.minimumInterval) }
        }
    }

    // MARK: Today

    private var cal: Calendar { calendar.calendar }
    private var members: [TeamMember] { team.snapshot?.members ?? [] }
    private var today: [CrewCalendar.Entry] {
        calendar.week(containing: calendar.today).first { cal.isDate($0.date, inSameDayAs: calendar.today) }?.entries ?? []
    }

    /// Today's jobs, said once, with the crew who have them standing on the horizon; then the
    /// jobs themselves as cards.
    private var overview: some View {
        let today = today
        let words = headline(today)
        let nobody = members.isEmpty
        let reading = isReading
        return VStack(alignment: .leading, spacing: 0) {
            LanternScene(top: words.top, accent: words.accent) {
                if !reading { portraits(today) }
            } actions: {
                EmptyView()
            } extra: {
                if let problem = team.digestProblem {
                    Text(problem)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.criticalText)
                        .lineLimit(2)
                        .frame(maxWidth: 250, alignment: .leading)
                }
            }

            VStack(alignment: .leading, spacing: 16) {
                LanternSectionHeader(title: "Today", link: "Whole week") { page = .calendar }
                HStack(alignment: .top, spacing: 12) {
                    let shown = Self.shown(today)
                    if reading {
                        readingCard
                    } else if shown.isEmpty {
                        emptyCard(nobody: nobody)
                    } else {
                        ForEach(shown) { card($0, next: shown.first { $0.status == .upcoming }?.id) }
                        // Keep the cards one width when fewer than three jobs are due today.
                        ForEach(shown.count..<3, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
    }

    /// The crew has not been read yet: the page opens a read of it, and until that lands "no crew"
    /// would be a guess.
    private var isReading: Bool { team.snapshot == nil }

    /// The bar's actions: hire the first crew member, then give them jobs.
    @ViewBuilder
    private func actions(nobody: Bool) -> some View {
        if nobody {
            LanternButton(title: "Hire someone", cta: true) { page = .hire }
        } else {
            if team.keeper != nil {
                LanternButton(title: team.isPreparingDigest ? "Writing digest" : "Ask for a digest",
                              busy: team.isPreparingDigest) { askForDigest() }
                    .disabled(team.isPreparingDigest)
            }
            LanternButton(title: "New job", cta: true) { openCalendar(.editor(editing: nil)) }
        }
    }

    /// The scene's two lines: how many jobs today, then what is happening with them now.
    private func headline(_ today: [CrewCalendar.Entry]) -> (top: String, accent: String) {
        if isReading { return ("Checking on the crew.", "One moment.") }
        if today.isEmpty {
            if members.isEmpty, calendar.file.jobs.isEmpty { return ("No crew yet.", "Hire your first.") }
            guard let next = calendar.comingUp.first(where: { $0.status == .upcoming }) else { return ("No jobs yet.", "Plan the first one.") }
            let tomorrow = cal.date(byAdding: .day, value: 1, to: calendar.today).map { cal.isDate(next.due, inSameDayAs: $0) } ?? false
            return ("Nothing today.", tomorrow ? "Next one tomorrow." : "Next on \(CrewJob.format(next.due, "EEEE", cal)).")
        }
        let top = today.count == 1 ? "1 job today." : "\(today.count) jobs today."
        let running = today.filter { $0.status == .running }
        if running.count == 1 { return (top, "\(person(running[0].job.agent).name) is at work.") }
        if running.count > 1 { return (top, "\(running.count) are at work.") }
        let waiting = today.filter { $0.status == .due && !$0.job.startsItself }.count
        if waiting > 0 { return (top, waiting == 1 ? "1 waits for you." : "\(waiting) wait for you.") }
        if today.contains(where: { $0.status == .due }) { return (top, "Starting now.") }
        if let next = today.first(where: { $0.status == .upcoming }) {
            return (top, "Next at \(CrewJob.clock(next.due, calendar: cal)).")
        }
        let failed = today.filter { if case .failed = $0.status { true } else { false } }.count
        return (top, failed == 0 ? "All done." : failed == 1 ? "1 did not finish." : "\(failed) did not finish.")
    }

    /// Three at most: what is still to happen first, then what has finished, back in time order.
    private static func shown(_ today: [CrewCalendar.Entry]) -> [CrewCalendar.Entry] {
        let open = today.filter { [.upcoming, .due, .running].contains($0.status) }
        let finished = today.filter { ![.upcoming, .due, .running].contains($0.status) }.reversed()
        return (open + finished).prefix(3).sorted { $0.due < $1.due }
    }

    private func person(_ agent: String) -> (name: String, face: String?) {
        CrewCalendar.person(agent, members: members)
    }

    /// Who stands on the horizon: those with a job today, else the crew; a newcomer before anyone is hired.
    private func portraits(_ today: [CrewCalendar.Entry]) -> some View {
        var agents: [String] = []
        for entry in today where !agents.contains(entry.job.agent) { agents.append(entry.job.agent) }
        var people = agents.map(person)
        if people.isEmpty {
            // Members the app hired have a portrait; those come first.
            people = members.sorted { ($0.persona?.face != nil ? 0 : 1) < ($1.persona?.face != nil ? 0 : 1) }
                .map { ($0.displayName, $0.persona?.face) }
        }
        if people.isEmpty { people = [("Someone new", "newcomer")] }
        let shown = Array(people.prefix(3))
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, who in
                // The middle one stands taller; with two, the second.
                let tall = shown.count == 1 || index == 1
                CrewArch(face: who.face, name: who.name, height: tall ? 140 : 120)
            }
        }
    }

    private func card(_ entry: CrewCalendar.Entry, next: String?) -> some View {
        let who = person(entry.job.agent)
        let tag = Self.tag(entry.status, next: entry.id == next)
        return LanternCard(title: CrewCalendarView.oneLine(entry.job.task),
                           caption: "\(CrewJob.clock(entry.due, calendar: cal)) \u{00B7} \(who.name)",
                           quiet: tag.text == "DONE",
                           open: { openCalendar(.week, pick: CrewCalendarView.Pick(job: entry.job.id, due: entry.due)) }) {
            CrewFace(face: who.face, name: who.name, size: 44)
        } accessory: {
            LanternTag(text: tag.text, good: tag.good)
        }
    }

    /// The card's corner tag, from the run's real state.
    private static func tag(_ status: CrewCalendar.Status, next: Bool) -> (text: String, good: Bool) {
        switch status {
        case .upcoming: (next ? "NEXT" : "LATER", false)
        case .due: ("DUE", false)
        case .running: ("RUNNING", false)
        case .done: ("DONE", true)
        case .failed: ("DID NOT FINISH", false)
        case .missed: ("NOT RUN", false)
        }
    }

    /// Where today's cards will be, while the crew is read: a card's height, so they drop in
    /// without moving the page.
    private var readingCard: some View {
        LanternLoader(label: "Reading this week\u{2019}s runs")
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
            .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LanternPalette.cardLine))
    }

    /// Nothing on today: say what is next, and offer the editor; or hiring, before there is a crew.
    @ViewBuilder
    private func emptyCard(nobody: Bool) -> some View {
        if nobody {
            LanternCard(title: "No crew yet", caption: "Hire someone, then give them a job on a set day and time.",
                        open: { page = .hire }) {
                CrewFace(face: "newcomer", name: "Someone new", size: 44)
            } accessory: {
                EmptyView()
            }
        } else {
            let next = calendar.comingUp.first { $0.status == .upcoming }
            let caption = next.map { "Next: \(person($0.job.agent).name), \(CrewJob.format($0.due, "EEEE", cal)) at \(CrewJob.clock($0.due, calendar: cal)). Add one for today?" }
                ?? "Give one of your crew a job: a review each morning, a check every Friday."
            LanternCard(title: "Nothing planned today", caption: caption, open: { openCalendar(.editor(editing: nil)) }) {
                DiskArt(kind: .clock, width: 54)
            } accessory: {
                LanternTag(text: "NEW JOB")
            }
        }
    }

    private func openCalendar(_ mode: CrewCalendarView.Mode, pick: CrewCalendarView.Pick? = nil) {
        opening = (mode, pick)
        page = .calendar
    }

    /// Asks Aurelia for a digest and, if the person is still here when it is written, shows it.
    private func askForDigest() {
        Task {
            await team.prepareDigest()
            if team.digestProblem == nil, page == .overview { page = .digest }
        }
    }
}

/// A crew member's portrait in an arch, standing on the scene's horizon: round at the top,
/// square where it meets the line. An initial on Blush when there is no portrait.
struct CrewArch: View {
    let face: String?
    let name: String
    var height: CGFloat = 120
    @Environment(\.displayScale) private var displayScale

    static let width: CGFloat = 92

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: Self.width / 2, topTrailingRadius: Self.width / 2)
        Group {
            // Resampled to the arch's height once, so the ink lines stay dark (see CrewPortrait).
            if let face, let image = CrewPortrait.image(face, pixels: Int((height * displayScale).rounded())) {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(BrandFonts.sans(40, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PopoverPalette.blush)
            }
        }
        .frame(width: Self.width, height: height)
        .clipShape(shape)
        // No outline: a soft glow behind the arch lifts the cream portrait off the cream scene.
        .background(shape.fill(LanternPalette.card).shadow(color: .black.opacity(0.13), radius: 10))
        .accessibilityHidden(true)
    }
}
