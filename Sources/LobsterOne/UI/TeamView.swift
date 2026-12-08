import AppKit
import SwiftUI

/// The popover's Team page: the crew, one row each, with whatever needs attention marked on the
/// person it concerns. Reads only what `TeamMonitor` has; nothing on this page is uploaded.
struct TeamView: View {
    @ObservedObject var monitor: TeamMonitor
    /// The crew's calendar, for the short list of what is coming up. Nil where there is none to show.
    let calendar: CrewCalendarMonitor?
    /// The week's tokens across everything, for the crew's share. Nil when unknown.
    let weekTokens: Int?
    let now: Date
    let perform: (StatusBarController.PopoverAction) -> Void
    @State private var expandedID: String?
    /// The × on the Claude Code nudge hides it for good; Settings, Tools still offers the band.
    @AppStorage("claudeCodeBandNudgeDismissed") private var bandNudgeDismissed = false
    /// The verified community catalog and your own submissions, for what each row says about the library.
    @ObservedObject private var library = CommunityCatalog.shared
    @ObservedObject private var submissions = CommunitySubmissions.shared

    private let hPad: CGFloat = 14
    private static let aureliaID = CrewDigestWriter.agentName

    init(monitor: TeamMonitor, calendar: CrewCalendarMonitor? = nil, weekTokens: Int?, now: Date,
         perform: @escaping (StatusBarController.PopoverAction) -> Void, expandedID: String? = nil) {
        self.monitor = monitor
        self.calendar = calendar
        self.weekTokens = weekTokens
        self.now = now
        self.perform = perform
        self._expandedID = State(initialValue: expandedID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot = monitor.snapshot {
                if snapshot.members.isEmpty {
                    emptyCard
                } else {
                    header(snapshot)
                    crewCard(snapshot)
                    if let calendar {
                        ComingUpCard(calendar: calendar, members: snapshot.members) { perform(.crewCalendar) }
                            .padding(.horizontal, hPad)
                    }
                    if offersBand(snapshot) {
                        bandNudge.padding(.horizontal, hPad)
                    }
                }
            } else {
                TeamLoadingCard(fraction: monitor.progress ?? 0)
                    .padding(.horizontal, hPad)
            }
        }
        // A newer catalog at most hourly; statuses only once something was submitted from this Mac.
        .task {
            await library.refresh()
            await submissions.refresh()
        }
    }

    // MARK: - Claude Code nudge

    /// Someone the app hired, a band this build carries, and none added yet. Whether it was
    /// added is read from its folder, so opening the popover runs nothing.
    private func offersBand(_ snapshot: TeamSnapshot) -> Bool {
        !bandNudgeDismissed
            && snapshot.members.contains { $0.persona != nil }
            && ClaudeCodeMod.bundledURL != nil
            && !FileManager.default.fileExists(atPath: ClaudeCodeMod.installedURL.path)
    }

    private var bandNudge: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("See your crew at work in Claude Code")
                        .font(BrandFonts.sans(13.5, weight: .semibold))
                    Text("Their faces and what they're doing, in a band above Claude Code's prompt.")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { bandNudgeDismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PopoverPalette.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Don't show this again")
            }
            SettingsPill(title: "Add to Claude Code", prominent: true) { perform(.addClaudeCodeBand) }
        }
        .padding(12)
        .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Header

    /// One line: what is waiting for the person, or, when nothing is, what the crew cost this week.
    private func header(_ snapshot: TeamSnapshot) -> some View {
        let share = TeamFormat.share(snapshot.crewTokens, of: weekTokens)
        let tokens = "\(SevenDayBurn.formatTokens(snapshot.crewTokens)) tokens this week"
        let findings = snapshot.members.reduce(0) { $0 + (monitor.report.notes[$1.name]?.waitingFindings.count ?? 0) }
        let waiting = TeamFormat.waiting(findings: findings, decisions: monitor.digest?.openDecisions.count ?? 0)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Your crew")
                .font(BrandFonts.sans(14, weight: .semibold))
            Spacer(minLength: 4)
            if monitor.isRefreshing {
                LanternDots(size: 4.5)
                    .accessibilityElement()
                    .accessibilityLabel("Refreshing")
            }
            Text(waiting ?? share.map { "\(tokens) · \(TeamFormat.percent($0))" } ?? tokens)
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, hPad + 2)
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Crew

    /// Tall enough for a handful of rows and one open, shorter on small displays.
    private var listMaxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return min(520, max(240, screen - 380))
    }

    /// The members, then Aurelia, then a way to add someone. Whatever needs attention shows on the row it concerns.
    @ViewBuilder
    private func crewCard(_ snapshot: TeamSnapshot) -> some View {
        if let calendar {
            CalendarWatch(calendar: calendar) { crewList(snapshot, calendar: $0) }
        } else {
            crewList(snapshot, calendar: nil)
        }
    }

    private func crewList(_ snapshot: TeamSnapshot, calendar: CrewCalendarMonitor?) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(snapshot.members) { member in
                    TeamMemberRow(member: member, note: monitor.report.notes[member.name],
                                  attention: monitor.report.attention.first { $0.member == member.name },
                                  isWorking: monitor.working.contains(member.name),
                                  desk: calendar.map { CrewDesk(agent: member.name, file: $0.file, direct: $0.direct, now: now, calendar: $0.calendar) } ?? CrewDesk(),
                                  calendar: calendar?.calendar ?? .current,
                                  now: now,
                                  isExpanded: expandedID == member.id,
                                  toggle: { toggle(member.id) },
                                  open: { perform(.openURL($0)) },
                                  read: { perform(.open(.crew(.file(member.name, $0)))) },
                                  locate: { TeamFormat.locate($0, near: projectFolders, remembered: CrewProjectPlaces().load()) },
                                  openSource: { perform(.openSource($0)) },
                                  seeChanges: { perform(.crewChanges(member.name)) },
                                  rule: { id, status in Task { await monitor.mark(status, finding: id, for: member.name) } },
                                  give: calendar.map { calendar in { calendar.save($0) } },
                                  startNow: calendar.map { calendar in { calendar.runNow(agent: member.name, task: $0, folder: $1) } },
                                  giveMore: { perform(.open(.crew(.assign(member.name, $0)))) },
                                  openLast: { last in
                                      switch last.source {
                                      case .calendar(let job, let due): perform(.open(.crew(.run(job, due))))
                                      case .direct(let id): perform(.open(.crew(.report(member.name, id))))
                                      }
                                  },
                                  remove: member.persona == nil ? nil : { perform(.removeCrew(member.name)) },
                                  standing: CommunityStanding.of(member, catalog: library.catalog, latest: submissions.latest(for: member.name)),
                                  share: { perform(.open(.crew(.submit(member.name)))) },
                                  seeUpdate: { perform(.open(.crew(.update(member.name)))) })
                    divider
                }
                aureliaRow
                divider
                addRow
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: listMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .lanternGroup()
        .padding(.horizontal, hPad)
    }

    private var divider: some View { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }

    /// Draws the crew again when the calendar changes, so a job given on a row shows on it at once.
    private struct CalendarWatch<Content: View>: View {
        @ObservedObject var calendar: CrewCalendarMonitor
        let content: (CrewCalendarMonitor) -> Content
        var body: some View { content(calendar) }
    }

    /// The folders the crew's jobs run in, where a finding's file is looked for.
    private var projectFolders: [String] {
        calendar?.file.jobs.flatMap(\.folders) ?? []
    }

    /// Opens and closes in one step. The popover takes its size from its content, so a height that
    /// grows over several frames resizes the window on each and the rows jump; the contents fade
    /// in instead (`FadeIn`), which changes no size.
    private func toggle(_ id: String) {
        expandedID = expandedID == id ? nil : id
    }

    // MARK: - Aurelia

    /// The chief of staff, as one more row: her digest, and the decisions waiting in it.
    private var aureliaRow: some View {
        let isExpanded = expandedID == Self.aureliaID
        let decisions = monitor.digest?.openDecisions.count ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            Button { toggle(Self.aureliaID) } label: {
                HStack(alignment: .center, spacing: 11) {
                    CrewFace(face: CrewDigestWriter.face, name: CrewDigestWriter.displayName)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CrewDigestWriter.displayName)
                            .font(BrandFonts.sans(14, weight: .semibold))
                        Text("Chief of staff")
                            .font(BrandFonts.sans(12))
                            .foregroundStyle(PopoverPalette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 2) {
                        if decisions > 0 {
                            let meaning = decisions == 1 ? "1 decision waiting" : "\(decisions) decisions waiting"
                            TeamPill(text: "\(decisions) to decide", tone: .brand)
                                .help(meaning)
                                .accessibilityLabel(meaning)
                        }
                        if monitor.isPreparingDigest {
                            LanternDots(size: 5)
                                .frame(height: 15)
                                .accessibilityElement()
                                .accessibilityLabel("Preparing the digest")
                        } else {
                            Text(monitor.digest.map { "Digest \(TeamFormat.when($0.date, now: now))" } ?? "No digest yet")
                                .font(BrandFonts.sans(12))
                                .foregroundStyle(PopoverPalette.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hides the digest actions" : "Shows the digest actions")
            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    Text(monitor.isPreparingDigest
                         ? "Aurelia is reading the notebooks\u{2026}"
                         : decisions == 1 ? "Her last digest has 1 decision waiting for you."
                         : decisions > 1 ? "Her last digest has \(decisions) decisions waiting for you."
                         : "Once asked, she reads everyone\u{2019}s profile and tasks and tells you what needs your eye.")
                        .font(BrandFonts.sans(13))
                        .fixedSize(horizontal: false, vertical: true)
                    if !monitor.isPreparingDigest {
                        // With decisions waiting there is one question: read them, or let them go.
                        // A new digest is asked for only once nothing is waiting.
                        HStack(spacing: 8) {
                            if decisions > 0 {
                                TriageButton(title: "Read", key: "", prominent: true) { perform(.crewDigest) }
                                    .help("Opens the digest, with its decisions to tick off")
                                TriageButton(title: "Ignore", key: "", prominent: false) { ignoreDecisions() }
                                    .help(decisions == 1 ? "Clears the waiting decision. The digest stays there to read."
                                                         : "Clears the \(decisions) waiting decisions. The digest stays there to read.")
                            } else {
                                if monitor.digest != nil {
                                    RowAction(title: "Read the digest", glyph: HorizonGlyphs.openExternal) { perform(.crewDigest) }
                                }
                                RowAction(title: monitor.digest == nil ? "Prepare a digest" : "Write a new one", glyph: HorizonGlyphs.refresh) {
                                    Task { await monitor.prepareDigest() }
                                }
                                .help("Runs Claude Code once, on your plan.")
                            }
                        }
                    }
                    if let problem = monitor.digestProblem {
                        Text(problem)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(PopoverPalette.criticalText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 14)
                .modifier(FadeIn())
            }
        }
        // A shape, not a plain colour: on the macOS 26 SDK a colour background takes the rounded
        // shape of the card around it, and every open row came out rounded. The card's own clip
        // rounds the first row's top and the last row's bottom.
        .background { Rectangle().fill(isExpanded ? PopoverPalette.cardHover : .clear) }
    }

    /// Ignore on Aurelia's row: every waiting decision is ticked off, so nothing is left to decide.
    private func ignoreDecisions() {
        let ids = monitor.digest?.openDecisions.map(\.id) ?? []
        Task { for id in ids { await monitor.setDecision(id, done: true) } }
    }

    // MARK: - Add

    private var addRow: some View {
        Button { perform(.hireCrew) } label: {
            HStack(spacing: 11) {
                Text("+")
                    .font(BrandFonts.sans(18, weight: .medium))
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(width: 36, height: 36)
                    .background(PopoverPalette.track, in: Circle())
                Text("Add to the crew")
                    .font(BrandFonts.sans(14, weight: .medium))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Empty

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                // A handful of faces is an invitation; all fourteen would not fit the popover.
                ForEach(CrewRole.ready.prefix(5)) { role in
                    VStack(spacing: 4) {
                        CrewFace(face: role.face, name: role.name, size: 46)
                        Text(role.name)
                            .font(BrandFonts.sans(12, weight: .semibold))
                    }
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("The town is looking for work")
                    .font(BrandFonts.sans(14.5, weight: .semibold))
                Text("Each keeps a profile and a memory between sessions, so they remember what you decided last week. Start with one.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { perform(.hireCrew) } label: {
                Text("Meet the crew")
                    .font(BrandFonts.sans(13, weight: .semibold))
                    .foregroundStyle(PopoverPalette.onBrand)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(PopoverPalette.brand, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup(12)
        .padding(.horizontal, hPad)
    }
}

/// What the crew is due to do next, and the way into the calendar.
struct ComingUpCard: View {
    @ObservedObject var calendar: CrewCalendarMonitor
    let members: [TeamMember]
    let open: () -> Void

    var body: some View {
        let entries = calendar.comingUp
        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Coming up")
                        .font(BrandFonts.sans(12, weight: .semibold))
                        .foregroundStyle(PopoverPalette.secondary)
                    Spacer()
                    Text("Calendar")
                        .font(BrandFonts.sans(12.5, weight: .semibold))
                        .foregroundStyle(PopoverPalette.brandText)
                }
                if entries.isEmpty {
                    Text("Nothing planned")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                } else {
                    ForEach(entries) { entry in row(entry) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lanternGroup()
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the crew's calendar")
    }

    /// One line: who (the face), what, and when. The full task and name are the tooltip.
    private func row(_ entry: CrewCalendar.Entry) -> some View {
        let person = CrewCalendar.person(entry.job.agent, members: members)
        let when = Self.when(entry.due, now: calendar.today, calendar: calendar.calendar)
        return HStack(spacing: 8) {
            CrewFace(face: person.face, name: person.name, size: 20)
            Text(entry.job.task)
                .font(BrandFonts.sans(12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            if entry.status == .due {
                TeamPill(text: "Due", tone: .brand)
            } else if entry.status == .running {
                LanternDots(size: 5)
                    .accessibilityElement()
                    .accessibilityLabel("Running")
            } else {
                Text(Self.short(entry.due, now: calendar.today, calendar: calendar.calendar))
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .help("\(person.name): \(entry.job.task), \(when)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(person.name), \(entry.job.task), \(when)")
    }

    /// "17:30", "Tue 09:00", "Mon 01:00" within the week, "14 Dec" further out.
    static func short(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let time = CrewJob.clock(date, calendar: calendar)
        switch days {
        case ...0: return time
        case 1...6: return "\(CrewJob.format(date, "EEE", calendar)) \(time)"
        default: return CrewJob.format(date, "d MMM", calendar)
        }
    }

    /// "today, 17:30", "tomorrow, 09:00", "Mon 23 Nov, 09:00".
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let time = CrewJob.clock(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "today, \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow, \(time)"
        }
        return "\(CrewJob.format(date, "EEE d MMM", calendar)), \(time)"
    }
}

/// A small label on a crew row saying what needs attention there.
struct TeamPill: View {
    enum Tone { case brand, warning, critical, success }
    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(11.5, weight: .semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .brand: PopoverPalette.brandText
        case .warning: PopoverPalette.warningText
        case .critical: PopoverPalette.criticalText
        case .success: PopoverPalette.successText
        }
    }

    private var background: Color {
        switch tone {
        case .brand: PopoverPalette.blush
        case .warning: PopoverPalette.warningBackground
        case .critical: PopoverPalette.criticalBackground
        case .success: PopoverPalette.successBackground
        }
    }
}

/// A ruling on a finding, with the key that gives it.
struct TriageButton: View {
    let title: String
    let key: String
    let prominent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(BrandFonts.sans(12.5, weight: .semibold))
                Text(key).font(BrandFonts.sans(11.5)).opacity(0.7)
            }
            .foregroundStyle(prominent ? PopoverPalette.onBrand : PopoverPalette.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(prominent ? (hovering ? PopoverPalette.primaryHover : PopoverPalette.brand)
                                  : (hovering ? PopoverPalette.cardHover : PopoverPalette.card), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// Shown while the first read is under way. It walks a week of transcripts and can take several
/// seconds, so it says how far it has got; before the first report it shows the loading dots.
struct TeamLoadingCard: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Reading this week\u{2019}s runs")
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 4)
                if fraction > 0 {
                    Text(TeamFormat.percent(fraction))
                        .font(BrandFonts.sans(12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PopoverPalette.secondary)
                } else {
                    LanternDots(size: 5).frame(height: 16)
                }
            }
            ShareBar(fraction: fraction, height: 6)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading this week's runs")
        .accessibilityValue(TeamFormat.percent(fraction))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A plain share-of-a-whole bar; a sliver still shows as a full round end.
struct ShareBar: View {
    let fraction: Double
    var height: CGFloat = 8
    var fill: Color = PopoverPalette.brand

    var body: some View {
        GeometryReader { geo in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(PopoverPalette.track)
                Capsule().fill(fill).frame(width: clamped > 0 ? max(height, geo.size.width * clamped) : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// One crew member, as you would see a colleague at their desk: who they are and whether they have
/// something for you. Opened, the task to rule on next, then a line to give them the next job.
struct TeamMemberRow: View {
    let member: TeamMember
    /// What the keeper knows: growth, and whether anything changed since the person last looked.
    var note: CrewNote?
    /// The most serious thing about this member that needs the person's eye, if anything does.
    var attention: CrewAttention?
    /// True while one of the member's runs is being written to.
    var isWorking = false
    /// Their jobs on the calendar, and the run that last finished.
    var desk = CrewDesk()
    var calendar: Calendar = .current
    let now: Date
    let isExpanded: Bool
    let toggle: () -> Void
    let open: (URL) -> Void
    /// Opens one of the member's files in the app window.
    let read: (CrewFileKind) -> Void
    /// The file a finding is about, when it can be found on disk.
    var locate: (CrewFinding) -> URL? = { _ in nil }
    /// Opens a finding's file in an editor.
    var openSource: (URL) -> Void = { _ in }
    var seeChanges: () -> Void = {}
    /// Keeps or dismisses one of the member's open findings.
    var rule: (String, CrewFinding.Status) -> Void = { _, _ in }
    /// Puts a new job on the calendar. Nil where there is no calendar to put it on.
    var give: ((CrewJob) -> Void)?
    /// Starts a job at once, outside the calendar: the words and the folder.
    var startNow: ((String, String) -> Void)?
    /// Opens the calendar's job editor for this member, with what was typed so far.
    var giveMore: (String) -> Void = { _ in }
    /// Opens one finished run in the calendar, where its report is.
    var openLast: (CrewDesk.Last) -> Void = { _ in }
    /// Set for members the app hired; nil for agents the person wrote themselves.
    var remove: (() -> Void)?
    /// Where the member stands with the community library; nil for the built-in crew.
    var standing: CommunityStanding?
    /// Opens the sheet that sends your own agent to the library.
    var share: () -> Void = {}
    /// Opens a hired library member's update, or says they left the library.
    var seeUpdate: () -> Void = {}
    @State private var hovering = false
    @State private var confirmingRemoval = false
    /// Findings ruled on here, hidden at once rather than when the ledger is read again.
    @State private var ruled: Set<String> = []
    /// Findings put off with Skip, oldest skip first; they come round again after the rest.
    @State private var skipped: [String] = []
    /// True while the person types a job, so the one-key rulings stay out of the way.
    @State private var typing = false
    /// Set by the row's +: the composer opens, with the cursor in it, as soon as it is drawn.
    @State private var composeAsked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String { member.displayName }
    private var working: Bool { isWorking || desk.running }
    /// Green for a day after a run.
    private var recentlyActive: Bool {
        working || (member.usage.lastRun.map { now.timeIntervalSince($0) < 24 * 3600 } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isExpanded {
                details.modifier(FadeIn())
            }
        }
        .background { Rectangle().fill(hovering || isExpanded ? PopoverPalette.cardHover : .clear) }
        .onHover { hovering = $0 }
    }

    /// "Next tomorrow", when nothing is waiting and nothing is running. A free member says nothing.
    private var idle: String? {
        desk.next.map { "Next \(TeamFormat.next($0, now: now, calendar: calendar))" }
    }

    private var accessibilitySummary: String {
        var parts = [title]
        if let role = member.persona?.title { parts.append(role) }
        if !waiting.isEmpty { parts.append(TeamFormat.toReview(waiting.count)) }
        else if working { parts.append("on it") }
        else { parts.append(idle ?? "free") }
        if let pill { parts.append(pill.text) } else if let library = standing?.pill { parts.append(library.text) }
        return parts.joined(separator: ", ")
    }

    /// A word beside the state when something about the member is wrong. Tasks have their own count.
    private var pill: (text: String, tone: TeamPill.Tone)? {
        guard let attention else { return nil }
        switch attention.kind {
        case .guardMissing: return ("Guard gone", .critical)
        case .charterEdited: return ("Profile edited", .brand)
        case .notebookFull: return ("Memory full", .warning)
        case .findings, .decisions: return nil
        }
    }

    // MARK: Summary

    /// The row is the toggle; the + beside the role is its own button, so it is not one big Button.
    private var summary: some View {
        HStack(alignment: .center, spacing: 11) {
            // A dot only when there is news: a member that ran today. Idle needs no mark.
            CrewFace(face: member.persona?.face, name: title)
                .overlay(alignment: .bottomTrailing) {
                    if recentlyActive {
                        Circle()
                            .fill(PopoverPalette.dotActive)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(hovering || isExpanded ? PopoverPalette.cardHover : LanternPalette.card, lineWidth: 2))
                            .offset(x: 1, y: 1)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(BrandFonts.sans(14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if pill == nil, note?.hasUnseenChanges == true {
                        Circle().fill(PopoverPalette.brand).frame(width: 6, height: 6)
                            .help("Changed since you last looked")
                            .accessibilityLabel("Changed since you last looked")
                    }
                }
                // An agent the person wrote has no role; its line just says where the profile is.
                profileLink(member.persona?.title ?? "Profile")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // The pills sit on this side so that they never take room from the name.
            HStack(spacing: 6) {
                if let pill {
                    TeamPill(text: pill.text, tone: pill.tone)
                        .help(attention?.title ?? pill.text)
                } else if let library = standing?.pill {
                    TeamPill(text: library.text, tone: library.tone)
                }
                state
            }
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
            // The rarer ways in, on the row itself once it is open.
            if isExpanded, hasMenu { moreMenu }
            // The one way to add: a job for this member. Opens the row on the composer.
            if give != nil { addButton }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: isExpanded ? "Hide details" : "Show details", toggle)
    }

    /// One word on where they stand: something for you, at work, or when they are next due.
    @ViewBuilder
    private var state: some View {
        let count = waiting.count
        if count > 0 {
            TeamPill(text: TeamFormat.toReview(count), tone: .brand)
                .help(count == 1 ? "1 task waiting for you" : "\(count) tasks waiting for you")
        } else if working {
            TeamPill(text: "On it", tone: .success)
        } else if pill == nil, let idle {
            Text(idle)
                .font(BrandFonts.sans(12))
                .foregroundStyle(PopoverPalette.tertiary)
        }
    }

    private var addButton: some View {
        CrewAddButton {
            composeAsked = true
            if !isExpanded { toggle() }
        }
        .help("Give \(title) a job")
        .accessibilityLabel("Give \(title) a job")
    }

    /// The role, as the link to the profile: underlined under the pointer.
    private func profileLink(_ role: String) -> some View {
        ProfileLink(role: role) { read(.charter) }
            .help("\(title)\u{2019}s profile")
            .accessibilityLabel("\(title)\u{2019}s profile")
    }

    // MARK: Details

    /// Open findings from scheduled runs not yet ruled on here.
    private var waiting: [CrewFinding] {
        (note?.waitingFindings ?? []).filter { !ruled.contains($0.id) }
    }

    private var hasTaskList: Bool {
        FileManager.default.fileExists(atPath: CrewFindings.url(for: member).path)
    }

    private var hasMenu: Bool { desk.last != nil || hasTaskList || note?.hasHistory == true || remove != nil || shareTitle != nil }

    /// The menu's way to send this agent to the library, when it is yours and not waiting on anything.
    private var shareTitle: String? {
        switch standing {
        case .canSubmit, .rejected: "Submit to the library\u{2026}"
        case .listed: "Send an update to the library\u{2026}"
        default: nil
        }
    }

    /// What needs fixing, then what they handed you, then the way to give them more.
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let attention, attention.kind != .findings { issue(attention) }
            let pending = waiting
            if !pending.isEmpty { triage(pending) }
            if let give {
                CrewAssignBox(name: title, agent: member.name, folders: desk.folders, crewFolders: desk.crewFolders, calendar: calendar,
                              give: give, startNow: startNow, more: giveMore, typing: $typing, asked: $composeAsked)
            }
            plate
            if let standing { library(standing) }
            if confirmingRemoval, let remove { removal(remove) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    /// The jobs already given, so a second one is not given by mistake.
    @ViewBuilder
    private var plate: some View {
        if let first = desk.plate.first {
            let more = desk.plate.count - 1
            (Text("Already planned: ")
             + Text(TeamFormat.short(first.job.task, 44)).foregroundColor(PopoverPalette.text)
             + Text(", \(ComingUpCard.when(first.next, now: now, calendar: calendar))")
             + Text(more > 0 ? ", and \(more) more" : ""))
                .font(BrandFonts.sans(12))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
    }

    /// The last report, every task, and the rarer actions. A menu on the open row, so the row
    /// itself stays about what is waiting and what to give them next.
    private var moreMenu: some View {
        let toFix = note?.findings.filter { $0.status == .kept }.count ?? 0
        return Menu {
            if let last = desk.last {
                Button(last.failed ? "Why the last run failed" : "Last report") { openLast(last) }
            }
            if hasTaskList {
                Button(toFix > 0 ? "All tasks (\(toFix) to fix)" : "All tasks") { read(.ledger) }
            }
            if let shareTitle {
                Button(shareTitle, action: share)
            }
            if note?.hasHistory == true || remove != nil {
                Divider()
            }
            if note?.hasHistory == true {
                Button("See what changed", action: seeChanges)
            }
            if remove != nil {
                Button("Let \(member.displayName) go\u{2026}") { confirmingRemoval = true }
            }
        } label: {
            Image(nsImage: Self.moreImage)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Last report, all tasks, and more")
        .accessibilityLabel("More")
    }

    /// The menu button draws its label through AppKit, so the glyph goes in as a template image.
    private static let moreImage = HorizonGlyphs.templateImage(
        HorizonGlyphs.more, viewBox: 24, size: 16, lineWidth: 1.8, description: "More")
}

/// Gives a member a job from their row. Closed, it is one quiet line, so an open row is about what
/// they handed you; clicked, it becomes a small composer: the words, where, when, and send.
/// Anything past these few choices goes to the calendar's editor, with the words kept.
struct CrewAssignBox: View {
    let name: String
    let agent: String
    /// The member's own folders; the first is chosen unless the person picks another.
    let folders: [String]
    /// The rest of the crew's folders: offered, never chosen for them.
    var crewFolders: [String] = []
    let calendar: Calendar
    /// Puts a scheduled job on the calendar.
    let give: (CrewJob) -> Void
    /// Starts a job now, outside the calendar. Nil where nothing can run it.
    var startNow: ((String, String) -> Void)?
    let more: (String) -> Void
    /// True while the composer has the keyboard, so the one-key rulings above stay out of the way.
    @Binding var typing: Bool
    /// The row's + asks for the composer; taken back once it is open.
    @Binding var asked: Bool
    @State private var composing = false
    @State private var task = ""
    @State private var folder: String?
    @State private var when: CrewQuickStart = .now
    /// What the last job given here was, said once it is on the calendar.
    @State private var given: String?
    @State private var hovering = false
    @FocusState private var focused: Bool

    /// `composing` and `task` start it open with words in it; the rows never do, the screenshots do.
    init(name: String, agent: String, folders: [String], crewFolders: [String] = [], calendar: Calendar,
         give: @escaping (CrewJob) -> Void, startNow: ((String, String) -> Void)? = nil,
         more: @escaping (String) -> Void, typing: Binding<Bool>, asked: Binding<Bool> = .constant(false),
         composing: Bool = false, task: String = "") {
        self.name = name
        self.agent = agent
        self.folders = folders
        self.crewFolders = crewFolders
        self.calendar = calendar
        self.give = give
        self.startNow = startNow
        self.more = more
        self._typing = typing
        self._asked = asked
        self._composing = State(initialValue: composing)
        self._task = State(initialValue: task)
    }

    private var trimmed: String { task.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var place: String? { folder ?? folders.first }
    private var canGive: Bool { !trimmed.isEmpty && place != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if composing { composer } else { opener }
            if let given {
                Text("Given to \(name). \(given).")
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.successText)
                    .padding(.horizontal, 2)
                    .transition(.opacity)
            }
        }
        .onChange(of: focused) { _, now in typing = now }
        .onAppear { if asked { asked = false; start() } }
        .onChange(of: asked) { _, now in if now { asked = false; start() } }
    }

    private var opener: some View {
        Button(action: start) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PopoverPalette.brandText)
                Text("Give \(name) a job")
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(hovering ? PopoverPalette.text : PopoverPalette.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(LanternPalette.card.opacity(hovering ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Task", text: $task, prompt: Text("What should \(name) do?"), axis: .vertical)
                .textFieldStyle(.plain)
                .font(BrandFonts.sans(13))
                .lineLimit(1...5)
                .focused($focused)
                .onExitCommand(perform: cancel)
                .onChange(of: task) { _, _ in given = nil }
                .accessibilityLabel("What should \(name) do?")
            HStack(spacing: 12) {
                folderMenu
                whenMenu
                Spacer(minLength: 0)
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(canGive ? PopoverPalette.onBrand : PopoverPalette.tertiary)
                        .frame(width: 24, height: 24)
                        .background(canGive ? PopoverPalette.brand : PopoverPalette.track, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canGive)
                // Return stays in the text; sending is a decision, so it takes the arrow or ⌘Return.
                .keyboardShortcut(.return, modifiers: .command)
                .help(when == .weekdays ? "Give it to \(name) (\u{2318}Return). Runs Claude Code each weekday, on your plan."
                                        : "Give it to \(name) (\u{2318}Return). Runs Claude Code once, on your plan.")
                .accessibilityLabel("Give to \(name)")
            }
        }
        .padding(.horizontal, 11)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(LanternPalette.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(focused ? PopoverPalette.brand : PopoverPalette.track, lineWidth: focused ? 1.5 : 1))
    }

    /// "Projects ▾": the member's own folders, then the crew's, then any other in the calendar.
    /// A member with no folder of their own starts on none, so a job never lands in someone else's project unasked.
    private var folderMenu: some View {
        let label = place.map { URL(fileURLWithPath: $0).lastPathComponent }
        return Menu {
            if !folders.isEmpty {
                Section("\(name)\u{2019}s") {
                    ForEach(folders, id: \.self) { path in
                        Button(URL(fileURLWithPath: path).lastPathComponent) { folder = path }
                    }
                }
            }
            if !crewFolders.isEmpty {
                Section("The crew\u{2019}s") {
                    ForEach(crewFolders, id: \.self) { path in
                        Button(URL(fileURLWithPath: path).lastPathComponent) { folder = path }
                    }
                }
            }
            Divider()
            Button("Another folder\u{2026}") { more(trimmed) }
        } label: {
            menuLabel(label ?? "Choose a folder", glyph: "folder", wanted: label == nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(place.map { TeamFormat.homePath(URL(fileURLWithPath: $0)) } ?? "Where \(name) should work")
        .accessibilityLabel("Folder: \(label ?? "none chosen")")
    }

    /// "Now ▾", "Tonight ▾", "Every weekday ▾"; another day or time is set in the calendar.
    private var whenMenu: some View {
        Menu {
            ForEach(CrewQuickStart.allCases.filter { $0.isOffered(now: Date(), calendar: calendar) }, id: \.self) { option in
                Button(option.label) { when = option }
            }
            Divider()
            Button("Another time\u{2026}") { more(trimmed) }
        } label: {
            menuLabel(when.label, glyph: "clock")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("When: \(when.label)")
    }

    private func menuLabel(_ text: String, glyph: String, wanted: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: glyph)
                .font(.system(size: 10.5, weight: .medium))
            Text(text)
                .font(BrandFonts.sans(12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(PopoverPalette.tertiary)
        }
        .foregroundStyle(wanted ? PopoverPalette.brandText : PopoverPalette.secondary)
        .contentShape(Rectangle())
    }

    private func start() {
        given = nil
        composing = true
        // The field exists only from this moment, so it is given the keyboard once it is drawn.
        DispatchQueue.main.async { focused = true }
    }

    private func cancel() {
        task = ""
        focused = false
        composing = false
    }

    private func submit() {
        guard canGive, let place else { return }
        // Now is not scheduled, so it never goes on the calendar.
        if when == .now, let startNow {
            startNow(trimmed, place)
        } else {
            give(when.job(agent: agent, task: trimmed, folder: place, now: Date(), calendar: calendar))
        }
        given = when.confirmation
        task = ""
        when = .now
        focused = false
        composing = false
    }
}

/// The small + beside a member's role that opens their profile.
private struct ProfileLink: View {
    /// "Security reviewer", or "Profile" for an agent with no role.
    let role: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(role)
                .font(BrandFonts.sans(12))
                .foregroundStyle(hovering ? PopoverPalette.text : PopoverPalette.secondary)
                .underline(hovering)
                .lineLimit(1)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -2)
        .onHover { hovering = $0 }
    }
}

/// The + on a crew row: give this member a job. Only ever that, so it reads as one thing.
private struct CrewAddButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? PopoverPalette.onBrand : PopoverPalette.secondary)
                .frame(width: 26, height: 26)
                .background(hovering ? PopoverPalette.brand : PopoverPalette.track, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Fades a view in once it is on screen. Only the opacity moves, so nothing around it changes
/// size while it does.
private struct FadeIn: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: 0.16)) { shown = true } }
    }
}

extension TeamMemberRow {
    /// What is wrong, in a sentence, with the one thing to do about it.
    fileprivate func issue(_ item: CrewAttention) -> some View {
        let critical = item.kind == .guardMissing
        let warning = item.kind == .notebookFull
        let tint = critical ? PopoverPalette.criticalText : warning ? PopoverPalette.warningText : PopoverPalette.brandText
        return VStack(alignment: .leading, spacing: 6) {
            Text(item.body)
                .font(BrandFonts.sans(12.5))
                .fixedSize(horizontal: false, vertical: true)
            if warning, member.notebook != nil {
                Button("Open the memory") { read(.notebook) }
                    .buttonStyle(.plain).font(BrandFonts.sans(12.5, weight: .semibold)).underline()
            } else if !warning {
                Button("See what changed") { seeChanges() }
                    .buttonStyle(.plain).font(BrandFonts.sans(12.5, weight: .semibold)).underline()
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(critical ? PopoverPalette.criticalBackground : warning ? PopoverPalette.warningBackground : PopoverPalette.blush,
                    in: RoundedRectangle(cornerRadius: 12))
    }

    /// The finding to rule on next: the oldest not put off, else the one put off longest ago.
    fileprivate func current(_ pending: [CrewFinding]) -> CrewFinding? {
        if let fresh = pending.first(where: { !skipped.contains($0.id) }) { return fresh }
        return skipped.lazy.compactMap { id in pending.first { $0.id == id } }.first ?? pending.first
    }

    /// One open finding at a time, with the ruling one key away. The ruling goes into the member's
    /// own ledger, so a dismissed finding is not raised again.
    fileprivate func triage(_ pending: [CrewFinding]) -> some View {
        let decided = (note?.ruledScheduled ?? 0) + ruled.count
        let finding = current(pending) ?? pending[0]
        let file = locate(finding)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(TeamFormat.found(finding.date, now: now, calendar: calendar)) \u{00B7} \(finding.project)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(decided + 1) of \(decided + pending.count)")
                    .monospacedDigit()
            }
            .font(BrandFonts.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            ShareBar(fraction: Double(decided) / Double(decided + pending.count), height: 3)

            VStack(alignment: .leading, spacing: 8) {
                Text(finding.summary)
                    .font(BrandFonts.sans(13))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                placeLine(finding, file: file)
                HStack(spacing: 8) {
                    TriageButton(title: "It\u{2019}s real", key: "K", prominent: true) { decide(finding, .kept) }
                        .keyboardShortcut(typing ? nil : KeyboardShortcut("k", modifiers: []))
                        .help("It was real. \(member.displayName) will say so if it comes back.")
                    TriageButton(title: "Not a problem", key: "D", prominent: false) { decide(finding, .dismissed) }
                        .keyboardShortcut(typing ? nil : KeyboardShortcut("d", modifiers: []))
                        .help("\(member.displayName) will not raise it again.")
                    Spacer(minLength: 0)
                    if pending.count > 1 {
                        Button("Skip") { skip(finding) }
                            .buttonStyle(.plain)
                            .font(BrandFonts.sans(12.5, weight: .semibold))
                            .foregroundStyle(PopoverPalette.secondary)
                            .keyboardShortcut(typing ? nil : KeyboardShortcut("s", modifiers: []))
                            .help("Later. It comes round again after the rest. (S)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 12))
            .id(finding.id)
            .transition(.opacity)
            .accessibilityElement(children: .contain)
        }
    }

    /// `file:line`, as a link to the file when it is on this Mac.
    @ViewBuilder
    fileprivate func placeLine(_ finding: CrewFinding, file: URL?) -> some View {
        let label = Text(finding.place).font(BrandFonts.mono(11)).lineLimit(1).truncationMode(.middle)
        if let file {
            Button { openSource(file) } label: {
                HStack(spacing: 4) {
                    label
                    LineGlyph(data: HorizonGlyphs.openExternal, size: 11, lineWidth: 2)
                }
                .foregroundStyle(PopoverPalette.brandText)
            }
            .buttonStyle(.plain)
            .help("Open \(file.lastPathComponent)")
        } else {
            label.foregroundStyle(PopoverPalette.secondary).textSelection(.enabled)
        }
    }

    fileprivate func decide(_ finding: CrewFinding, _ status: CrewFinding.Status) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            ruled.insert(finding.id)
            skipped.removeAll { $0 == finding.id }
        }
        rule(finding.id, status)
    }

    fileprivate func skip(_ finding: CrewFinding) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            skipped.removeAll { $0 == finding.id }
            skipped.append(finding.id)
        }
    }

    /// Where the member stands with the library, in a line, with the one thing to do about it.
    @ViewBuilder
    fileprivate func library(_ standing: CommunityStanding) -> some View {
        switch standing {
        case .canSubmit, .current:
            EmptyView()
        case .inReview:
            libraryLine("Waiting for review in the library.")
        case .listed:
            libraryLine("In the library. Others can hire \(member.displayName) now.", tint: PopoverPalette.successText)
        case .rejected(let note):
            libraryLine("Not taken for the library." + (note.map { " \($0)" } ?? ""))
        case .changesRequested(let note):
            libraryBox(note.map { "Changes asked: \($0)" } ?? "The library asked for changes.", action: "Edit and resubmit", perform: share)
        case .updateAvailable(let version):
            libraryBox("Update available: version \(version) is in the library.", action: "See the update", perform: seeUpdate)
        case .gone:
            libraryLine("No longer in the library. Your copy stays as it is.")
        }
    }

    private func libraryLine(_ text: String, tint: Color = PopoverPalette.secondary) -> some View {
        Text(text)
            .font(BrandFonts.sans(12))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func libraryBox(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(BrandFonts.sans(12.5))
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .buttonStyle(.plain).font(BrandFonts.sans(12.5, weight: .semibold)).underline()
        }
        .foregroundStyle(PopoverPalette.brandText)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
    }

    /// The second step of "Let Bram go…" from the menu. The notebook stays on disk either way.
    fileprivate func removal(_ remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text("Let \(member.displayName) go? The notebook is kept.")
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Keep") { confirmingRemoval = false }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
            Button("Let go") { remove() }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(PopoverPalette.criticalText)
        }
        .font(BrandFonts.sans(12.5))
    }
}

// MARK: - Formatting

nonisolated enum TeamFormat {
    static func title(_ name: String) -> String { TeamScanner.title(name) }

    static func runs(_ count: Int) -> String { count == 1 ? "1 run" : "\(count) runs" }

    /// Open findings, as the person thinks of them: things to do.
    static func tasks(_ count: Int) -> String { count == 1 ? "1 task" : "\(count) tasks" }

    static func toReview(_ count: Int) -> String { "\(count) to review" }

    /// A line cut to a length, at a word where it can be: "Check the Mac app for…".
    static func short(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        guard line.count > limit else { return line }
        let cut = line.prefix(limit)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    /// When a finding was raised, from its `yyyy-MM-dd`: "Found today", "Found yesterday", "Found Mon 30 Nov".
    static func found(_ date: String, now: Date, calendar: Calendar = .current) -> String {
        let parser = DateFormatter()
        parser.calendar = calendar
        parser.timeZone = calendar.timeZone
        parser.locale = Locale(identifier: "en_GB")
        parser.dateFormat = "yyyy-MM-dd"
        guard let day = parser.date(from: date) else { return "Found \(date)" }
        if calendar.isDate(day, inSameDayAs: now) { return "Found today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Found yesterday"
        }
        parser.dateFormat = "EEE d MMM"
        return "Found \(parser.string(from: day))"
    }

    /// Whole percent; a share too small to round up still reads as "<1%".
    static func percent(_ fraction: Double) -> String {
        let value = fraction * 100
        if value > 0, value < 1 { return "<1%" }
        return "\(Int(value.rounded()))%"
    }

    /// The crew's share of the week, when the week's total is known and no smaller than the crew's.
    static func share(_ crew: Int, of week: Int?) -> Double? {
        guard let week, week > 0, crew <= week else { return nil }
        return Double(crew) / Double(week)
    }

    /// "just now", "12m ago", "3h ago", "yesterday", "Monday", then "12 Nov".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if calendar.isDate(date, inSameDayAs: now) || seconds < 6 * 3600 { return "\(Int(seconds / 3600))h ago" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 1 { return "yesterday" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = days < 7 ? "EEEE" : "d MMM"
        return formatter.string(from: date)
    }

    /// "36 to review · 1 decision"; nil when nothing is waiting.
    static func waiting(findings: Int, decisions: Int) -> String? {
        var parts: [String] = []
        if findings > 0 { parts.append(toReview(findings)) }
        if decisions > 0 { parts.append(decisions == 1 ? "1 decision" : "\(decisions) decisions") }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// When a job is next, short enough for a row: "at 17:30", "tomorrow", "Sun 18:00", then "6 Dec".
    static func next(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: formatter.dateFormat = "'at' HH:mm"
        case 1: return "tomorrow"
        case 2..<7: formatter.dateFormat = "EEE HH:mm"
        default: formatter.dateFormat = "d MMM"
        }
        return formatter.string(from: date)
    }

    /// The file a finding names, looked for in the folders the crew works in and, since a
    /// reviewer names the project by its folder, in their neighbours. Nil when it is not on disk.
    static func locate(_ finding: CrewFinding, near folders: [String], remembered: [String: String] = [:],
                       fileManager: FileManager = .default) -> URL? {
        var path = finding.place
        if let colon = path.lastIndex(of: ":"), !path[path.index(after: colon)...].isEmpty,
           path[path.index(after: colon)...].allSatisfy(\.isNumber) {
            path = String(path[..<colon])
        }
        guard !path.isEmpty, path != "-", !path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
              !finding.project.isEmpty, !finding.project.contains("/"), finding.project != ".", finding.project != ".." else { return nil }
        var seen = Set<String>()
        // A folder the person pointed at for this project comes first, whatever it is called.
        let places = remembered[finding.project].map { [$0] } ?? []
        for folder in places + folders {
            let base = URL(fileURLWithPath: folder)
            let candidate = places.contains(folder) || base.lastPathComponent == finding.project
                ? base : base.deletingLastPathComponent().appendingPathComponent(finding.project)
            guard seen.insert(candidate.path).inserted else { continue }
            let file = candidate.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue { return file }
        }
        return nil
    }

    static func homePath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
