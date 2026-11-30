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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let hPad: CGFloat = 16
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
                }
            } else {
                TeamLoadingCard(fraction: monitor.progress ?? 0)
                    .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Header

    /// One line: what is waiting for the person, or, when nothing is, what the crew cost this week.
    private func header(_ snapshot: TeamSnapshot) -> some View {
        let share = TeamFormat.share(snapshot.crewTokens, of: weekTokens)
        let tokens = "\(SevenDayBurn.formatTokens(snapshot.crewTokens)) tokens this week"
        let findings = snapshot.members.reduce(0) { $0 + (monitor.report.notes[$1.name]?.openFindings.count ?? 0) }
        let waiting = TeamFormat.waiting(findings: findings, decisions: monitor.digest?.openDecisions.count ?? 0)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Your crew")
                .font(BrandFonts.sans(14, weight: .semibold))
            Spacer(minLength: 4)
            if monitor.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: 14, height: 14)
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
    private func crewCard(_ snapshot: TeamSnapshot) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(snapshot.members) { member in
                    TeamMemberRow(member: member, note: monitor.report.notes[member.name],
                                  attention: monitor.report.attention.first { $0.member == member.name },
                                  isWorking: monitor.working.contains(member.name), crewTokens: snapshot.crewTokens, now: now,
                                  idle: idleLine(for: member),
                                  isExpanded: expandedID == member.id,
                                  toggle: { toggle(member.id) },
                                  open: { perform(.openURL($0)) },
                                  locate: { TeamFormat.locate($0, near: projectFolders) },
                                  openSource: { perform(.openSource($0)) },
                                  seeChanges: { perform(.crewChanges(member.name)) },
                                  rule: { id, status in Task { await monitor.mark(status, finding: id, for: member.name) } },
                                  remove: member.persona == nil ? nil : { perform(.removeCrew(member.name)) })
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
        .background(PopoverPalette.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, hPad)
    }

    private var divider: some View { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }

    /// What a member with no runs this week shows instead: its next job, else its last one on the calendar.
    private func idleLine(for member: TeamMember) -> String? {
        guard let calendar else { return nil }
        let jobs = calendar.file.jobs.filter { $0.agent == member.name }
        let next = jobs.filter { !$0.paused }.compactMap { $0.next(after: now, calendar: calendar.calendar) }.min()
        if let next { return "Next \(TeamFormat.next(next, now: now, calendar: calendar.calendar))" }
        let ids = Set(jobs.map(\.id))
        let last = calendar.file.runs.filter { ids.contains($0.job) && $0.state == .done }.map { $0.finished ?? $0.due }.max()
        return last.map { "Last ran \(TeamFormat.when($0, now: now, calendar: calendar.calendar))" }
    }

    /// The folders the crew's jobs run in, where a finding's file is looked for.
    private var projectFolders: [String] {
        calendar?.file.jobs.flatMap(\.folders) ?? []
    }

    private func toggle(_ id: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            expandedID = expandedID == id ? nil : id
        }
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
                            TeamPill(text: "\(decisions)", tone: .brand)
                                .help(meaning)
                                .accessibilityLabel(meaning)
                        }
                        if monitor.isPreparingDigest {
                            ProgressView().controlSize(.small).accessibilityLabel("Preparing the digest")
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
                         : "Once asked, she reads every charter, notebook and ledger and tells you what needs your eye.")
                        .font(BrandFonts.sans(13))
                        .fixedSize(horizontal: false, vertical: true)
                    if !monitor.isPreparingDigest {
                        HStack(spacing: 8) {
                            if monitor.digest != nil {
                                RowAction(title: "Read the digest", glyph: HorizonGlyphs.openExternal) { perform(.crewDigest) }
                            }
                            RowAction(title: monitor.digest == nil ? "Prepare a digest" : "Write a new one", glyph: HorizonGlyphs.refresh) {
                                Task { await monitor.prepareDigest() }
                            }
                        }
                    }
                    Text("Runs Claude Code once, on your plan.")
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(PopoverPalette.tertiary)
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
                .transition(.opacity)
            }
        }
        .background(isExpanded ? PopoverPalette.cardHover : .clear)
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
                Text("Each keeps a charter and a notebook between sessions, so they remember what you decided last week. Start with one.")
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
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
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
            VStack(alignment: .leading, spacing: 8) {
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
                    Text("Nothing planned. Give one of the crew a job for a set day and time.")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(entries) { entry in row(entry) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the crew's calendar")
    }

    private func row(_ entry: CrewCalendar.Entry) -> some View {
        let person = CrewCalendar.person(entry.job.agent, members: members)
        return HStack(spacing: 10) {
            CrewFace(face: person.face, name: person.name, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.job.task)
                    .font(BrandFonts.sans(13, weight: .medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(person.name) \u{00B7} \(Self.when(entry.due, now: calendar.today, calendar: calendar.calendar))")
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            Spacer(minLength: 0)
            if entry.status == .due {
                TeamPill(text: "Due", tone: .brand)
            } else if entry.status == .running {
                ProgressView().controlSize(.small).accessibilityLabel("Running")
            }
        }
        .accessibilityElement(children: .combine)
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
    enum Tone { case brand, warning, critical }
    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(11.5, weight: .semibold))
            .foregroundStyle(tone == .critical ? PopoverPalette.criticalText : tone == .warning ? PopoverPalette.warningText : PopoverPalette.brandText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background(tone == .critical ? PopoverPalette.criticalBackground : tone == .warning ? PopoverPalette.warningBackground : PopoverPalette.blush,
                        in: Capsule())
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
/// seconds, so it says how far it has got; before the first report it shows a spinner.
struct TeamLoadingCard: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Reading this week's runs\u{2026}")
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 4)
                if fraction > 0 {
                    Text(TeamFormat.percent(fraction))
                        .font(BrandFonts.sans(12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PopoverPalette.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                        .frame(width: 16, height: 16)
                }
            }
            ShareBar(fraction: fraction, height: 6)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading this week's runs")
        .accessibilityValue(TeamFormat.percent(fraction))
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

/// One crew member: this week's cost against the rest of the crew, and on click the details.
struct TeamMemberRow: View {
    let member: TeamMember
    /// What the keeper knows: growth, and whether anything changed since the person last looked.
    var note: CrewNote?
    /// The most serious thing about this member that needs the person's eye, if anything does.
    var attention: CrewAttention?
    /// True while one of the member's runs is being written to.
    var isWorking = false
    let crewTokens: Int
    let now: Date
    /// Said in place of "No runs this week" when there is something better: the next job, or the last.
    var idle: String?
    let isExpanded: Bool
    let toggle: () -> Void
    let open: (URL) -> Void
    /// The file a finding is about, when it can be found on disk.
    var locate: (CrewFinding) -> URL? = { _ in nil }
    /// Opens a finding's file in an editor.
    var openSource: (URL) -> Void = { _ in }
    var seeChanges: () -> Void = {}
    /// Keeps or dismisses one of the member's open findings.
    var rule: (String, CrewFinding.Status) -> Void = { _, _ in }
    /// Set for members the app hired; nil for agents the person wrote themselves.
    var remove: (() -> Void)?
    @State private var hovering = false
    @State private var confirmingRemoval = false
    /// Findings ruled on here, hidden at once rather than when the ledger is read again.
    @State private var ruled: Set<String> = []
    /// Findings put off with Skip, oldest skip first; they come round again after the rest.
    @State private var skipped: [String] = []
    /// Open while there are findings: the facts, charter and notebook fold away behind it.
    @State private var showingAbout = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String { member.displayName }
    private var share: Double { crewTokens > 0 ? Double(member.usage.tokens) / Double(crewTokens) : 0 }
    /// Green for a day after a run.
    private var recentlyActive: Bool {
        isWorking || (member.usage.lastRun.map { now.timeIntervalSince($0) < 24 * 3600 } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) { summary }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityHint(isExpanded ? "Hides details" : "Shows details")
            if isExpanded {
                details.transition(.opacity)
            }
        }
        .background(hovering || isExpanded ? PopoverPalette.cardHover : .clear)
        .onHover { hovering = $0 }
    }

    private var activity: String {
        if isWorking { return "Working now" }
        guard member.usage.runs > 0, let last = member.usage.lastRun else { return idle ?? "No runs this week" }
        return "\(TeamFormat.runs(member.usage.runs)) · \(TeamFormat.when(last, now: now))"
    }

    private var accessibilitySummary: String {
        let usage = member.usage.runs > 0
            ? "\(title), \(SevenDayBurn.formatTokens(member.usage.tokens)) tokens, \(activity)"
            : "\(title), no runs this week"
        return pillMeaning.map { "\(usage), \($0)" } ?? usage
    }

    /// The few words that go beside the member's name.
    private var pill: (text: String, tone: TeamPill.Tone)? {
        guard let attention else { return nil }
        switch attention.kind {
        case .guardMissing: return ("Guard gone", .critical)
        case .charterEdited: return ("Charter edited", .brand)
        case .findings: return ("\(attention.count)", .brand)
        case .notebookFull: return ("Notebook full", .warning)
        case .decisions: return nil
        }
    }

    /// The pill in words, where a findings pill shows only the count.
    private var pillMeaning: String? {
        guard let attention, let pill else { return nil }
        guard attention.kind == .findings else { return pill.text }
        return attention.count == 1 ? "1 open finding" : "\(attention.count) open findings"
    }

    // MARK: Summary

    private var summary: some View {
        HStack(alignment: .center, spacing: 11) {
            // A dot only when there is news: a member that ran today. Idle needs no mark.
            CrewFace(face: member.persona?.face, name: title)
                .overlay(alignment: .bottomTrailing) {
                    if recentlyActive {
                        Circle()
                            .fill(PopoverPalette.dotActive)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(hovering || isExpanded ? PopoverPalette.cardHover : PopoverPalette.card, lineWidth: 2))
                            .offset(x: 1, y: 1)
                    }
                }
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
                if let role = member.persona?.title {
                    Text(role)
                        .font(BrandFonts.sans(12))
                        .foregroundStyle(PopoverPalette.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // The pill sits on this side so that it never takes room from the name.
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    if let pill {
                        TeamPill(text: pill.text, tone: pill.tone)
                            .help(pillMeaning ?? pill.text)
                            .accessibilityLabel(pillMeaning ?? pill.text)
                    }
                    if member.usage.runs > 0 {
                        Text(SevenDayBurn.formatTokens(member.usage.tokens))
                            .font(BrandFonts.sans(15, weight: .semibold))
                    }
                }
                Text(activity)
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: Details

    private struct Fact: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private var facts: [Fact] {
        var list: [Fact] = []
        if member.usage.runs > 0 {
            list.append(Fact(label: "Runs this week", value: "\(member.usage.runs)"))
            list.append(Fact(label: "Share of the crew", value: TeamFormat.percent(share)))
        }
        list.append(Fact(label: "Thinks with", value: TeamFormat.model(charter: member.model, lastRun: member.usage.lastModel)))
        if let project = member.usage.lastProject {
            list.append(Fact(label: "Last seen in", value: project))
        }
        if let changed = member.charterModified {
            list.append(Fact(label: "Charter", value: "Changed \(TeamFormat.when(changed, now: now))"))
        }
        list.append(Fact(label: "Notebook", value: notebookText))
        if let decided = note?.decidedFindings, decided.total > 0 {
            list.append(Fact(label: "Findings kept", value: "\(decided.kept) of \(decided.total)"))
        }
        return list
    }

    /// The charter's description; for a hired member, without the name it opens with and the
    /// "Use when asked for…" it closes with, which are there for Claude Code.
    private var summaryLine: String? {
        guard var text = member.description else { return nil }
        if let persona = member.persona {
            if text.hasPrefix("\(persona.name). ") { text = String(text.dropFirst(persona.name.count + 2)) }
            let tail = " Use when asked for \(persona.name)."
            if text.hasSuffix(tail) { text = String(text.dropLast(tail.count)) }
        }
        return text.isEmpty ? nil : text
    }

    private var notebookText: String {
        if let notebook = member.notebook {
            let lines = notebook.lines == 1 ? "1 line" : "\(notebook.lines) lines"
            if let growth = note?.notebookGrowth { return "\(lines) · \(TeamFormat.signed(growth)) this week" }
            return notebook.modified.map { "\(lines) · \(TeamFormat.when($0, now: now))" } ?? lines
        }
        switch member.memoryScope {
        case nil: return "Off"
        case "user": return "Empty"
        default: return "Kept per project"
        }
    }

    private static let columns = [GridItem(.flexible(), spacing: 12, alignment: .leading),
                                  GridItem(.flexible(), spacing: 12, alignment: .leading)]

    /// Open findings not yet ruled on here.
    private var waiting: [CrewFinding] {
        (note?.openFindings ?? []).filter { !ruled.contains($0.id) }
    }

    /// With findings waiting, the row is for ruling on them and the rest folds behind "About".
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let attention, attention.kind != .findings { issue(attention) }
            let pending = waiting
            if pending.isEmpty {
                about
            } else {
                triage(pending)
                if showingAbout { about.transition(.opacity) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let description = summaryLine {
                Text(description)
                    .font(BrandFonts.sans(13))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 10) {
                ForEach(facts) { fact in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(fact.label)
                            .font(BrandFonts.sans(11.5))
                            .foregroundStyle(PopoverPalette.secondary)
                        Text(fact.value)
                            .font(BrandFonts.sans(13.5, weight: .semibold))
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
            Text(TeamFormat.homePath(member.charterURL))
                .font(BrandFonts.mono(11.5))
                .foregroundStyle(PopoverPalette.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                RowAction(title: "Open charter", glyph: HorizonGlyphs.openExternal) { open(member.charterURL) }
                if let notebook = member.notebook {
                    RowAction(title: "Open notebook", glyph: HorizonGlyphs.openExternal) { open(notebook.url) }
                }
            }
            if note?.hasHistory == true {
                RowAction(title: "See what changed", glyph: HorizonGlyphs.refresh, action: seeChanges)
            }
            if let remove { removal(remove) }
        }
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
            if warning, let notebook = member.notebook {
                Button("Open the notebook") { open(notebook.url) }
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
        let decided = (note?.decidedFindings.total ?? 0) + ruled.count
        let finding = current(pending) ?? pending[0]
        let file = locate(finding)
        let ledger = CrewFindings.url(for: member)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(pending.count == 1 ? "1 to rule on" : "\(pending.count) to rule on")
                Spacer(minLength: 8)
                Text(finding.project)
                    .lineLimit(1)
                    .truncationMode(.middle)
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
                        .keyboardShortcut("k", modifiers: [])
                        .help("It was real. \(member.displayName) will say so if it comes back.")
                    TriageButton(title: "Not a problem", key: "D", prominent: false) { decide(finding, .dismissed) }
                        .keyboardShortcut("d", modifiers: [])
                        .help("\(member.displayName) will not raise it again.")
                    Spacer(minLength: 0)
                    if pending.count > 1 {
                        Button("Skip") { skip(finding) }
                            .buttonStyle(.plain)
                            .font(BrandFonts.sans(12.5, weight: .semibold))
                            .foregroundStyle(PopoverPalette.secondary)
                            .keyboardShortcut("s", modifiers: [])
                            .help("Later. It comes round again after the rest. (S)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 12))
            .id(finding.id)
            .transition(.opacity)
            .accessibilityElement(children: .contain)

            HStack {
                if FileManager.default.fileExists(atPath: ledger.path) {
                    Button("Open the ledger") { open(ledger) }
                        .foregroundStyle(PopoverPalette.brandText)
                }
                Spacer(minLength: 8)
                Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { showingAbout.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text("About \(member.displayName)")
                        LineGlyph(data: HorizonGlyphs.chevronDown, size: 11, lineWidth: 2.2)
                            .rotationEffect(.degrees(showingAbout ? 180 : 0))
                    }
                }
                .foregroundStyle(PopoverPalette.secondary)
                .accessibilityHint(showingAbout ? "Hides the charter, notebook and facts" : "Shows the charter, notebook and facts")
            }
            .buttonStyle(.plain)
            .font(BrandFonts.sans(12.5, weight: .semibold))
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

    /// "Let Bram go", then a second press to mean it. The notebook stays on disk either way.
    @ViewBuilder
    fileprivate func removal(_ remove: @escaping () -> Void) -> some View {
        if confirmingRemoval {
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
        } else {
            Button("Let \(member.displayName) go") { confirmingRemoval = true }
                .buttonStyle(.plain)
                .font(BrandFonts.sans(12.5, weight: .semibold))
                .foregroundStyle(PopoverPalette.secondary)
        }
    }
}

// MARK: - Formatting

nonisolated enum TeamFormat {
    static func title(_ name: String) -> String { TeamScanner.title(name) }

    /// "+6" or, with a true minus sign, "−2".
    static func signed(_ value: Int) -> String { value < 0 ? "\u{2212}\(-value)" : "+\(value)" }

    static func runs(_ count: Int) -> String { count == 1 ? "1 run" : "\(count) runs" }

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

    /// The charter's model if it names one, else what the last run used.
    static func model(charter: String?, lastRun: String?) -> String {
        if let charter, charter != "inherit" { return modelName(charter) }
        if let lastRun { return modelName(lastRun) }
        return "The session's model"
    }

    /// "claude-opus-5-5" reads as "Opus 5.5"; an alias such as "opus" as "Opus".
    static func modelName(_ id: String) -> String {
        var parts = id.lowercased().split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }
        guard let family = parts.first else { return id }
        let version = parts.dropFirst().filter { Int($0) != nil }.joined(separator: ".")
        let name = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? name : "\(name) \(version)"
    }

    /// "36 findings · 1 decision"; nil when nothing is waiting.
    static func waiting(findings: Int, decisions: Int) -> String? {
        var parts: [String] = []
        if findings > 0 { parts.append(findings == 1 ? "1 finding" : "\(findings) findings") }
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
    static func locate(_ finding: CrewFinding, near folders: [String], fileManager: FileManager = .default) -> URL? {
        var path = finding.place
        if let colon = path.lastIndex(of: ":"), !path[path.index(after: colon)...].isEmpty,
           path[path.index(after: colon)...].allSatisfy(\.isNumber) {
            path = String(path[..<colon])
        }
        guard !path.isEmpty, path != "-", !path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
              !finding.project.isEmpty, !finding.project.contains("/"), finding.project != ".", finding.project != ".." else { return nil }
        var seen = Set<String>()
        for folder in folders {
            let base = URL(fileURLWithPath: folder)
            let candidate = base.lastPathComponent == finding.project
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
