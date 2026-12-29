import AppKit
import SwiftUI

/// The Dashboard in the app window: your own day. The week's tokens stand on the scene's horizon,
/// then today's figures, your streak, and today against your best day. Each tile opens its fuller
/// page on the web; where you stand against others is on the Leaderboard.
struct DashboardView: View {
    @ObservedObject var service: DashboardService
    /// Opens the sign-in window.
    var signIn: () -> Void = {}
    /// Moves the window to another page: the scene's second button goes to the Leaderboard.
    var go: (ShellPlace) -> Void = { _ in }

    var body: some View {
        if service.signedIn { page } else { invite }
    }

    private var invite: some View {
        DashboardSignIn(overline: "DASHBOARD", top: "Your day, in numbers.", accent: "Sign in to see it.",
                        points: [
                            .init(symbol: "chart.bar", title: "Today and this week",
                                  detail: "Tokens, cost, lines and merged PRs, next to your usual day."),
                            .init(symbol: "gauge.with.needle", title: "Your limits",
                                  detail: "How much of your session and week is left, and when it resets."),
                            .init(symbol: "flame", title: "Streaks and records",
                                  detail: "Days in a row, and how today compares with your best."),
                        ], signIn: signIn)
    }

    private var page: some View {
        let session = DashboardSession.from(service.quota)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(session)

                VStack(alignment: .leading, spacing: 10) {
                    CommitFoldersStrip(service: service) {
                        // Lines is the board the question is about, whichever one the page last showed.
                        Task { await service.showRace("lines_net") }
                        go(.leaderboard)
                    }
                    LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                    todayPanel
                    if let days = service.burn?.days, !days.isEmpty {
                        weekHeader(days).padding(.top, 14)
                        DashboardWeekBars(days: days)
                            .padding(.horizontal, 18)
                            .padding(.top, 16)
                            .padding(.bottom, 12)
                            .lanternGroup()
                    }
                    LanternSectionHeader(title: "Records").padding(.top, 14)
                    if service.state == .signedOut { recordsSignIn } else { recordsCard }
                }
                .padding(.horizontal, 32)
                .padding(.top, 18)
                .padding(.bottom, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .lanternActionBar(DashboardWords.history(service.historyProgress),
                          leading: service.historyProgress.map { _ in AnyView(LanternDots(size: 5)) }) {
            LanternButton(title: "Leaderboard") { go(.leaderboard) }
            LanternButton(title: "Open the web dashboard", cta: true) { Self.open("/dashboard") }
        }
        // In a task of its own: closing the window or leaving the page must not cut the read short.
        .task { await Task { await service.refresh() }.value }
    }

    // MARK: The head

    /// The live session leads: its pace and reset in the headline, the ring beside it. Without
    /// one, today's lines and streak take the headline, as the scene used to.
    private func header(_ session: DashboardSession?) -> some View {
        let streak = boards?.personal?.currentStreak ?? 0
        if let session {
            let words = session.headline()
            return DashboardHeader(session: session,
                                   overline: (["SESSION", session.plan.isEmpty ? nil : session.plan.uppercased()].compactMap { $0 }).joined(separator: " \u{00B7} "),
                                   top: words.top, accent: words.accent, detail: session.rateText,
                                   streak: streak, weekPercent: session.weekPercent)
        }
        // Offline, the headline already names the streak; the line under it gives the week.
        let words = DashboardWords.day(service.today, personal: boards?.personal, state: service.state)
        return DashboardHeader(overline: "TODAY", top: words.top, accent: words.accent,
                               detail: service.burn.flatMap { $0.days.isEmpty ? nil : "\($0.formattedTotalTokens) tokens this week" })
    }

    // MARK: Today against the week

    /// Tokens and cost say how today compares with the days before it; lines and PRs, the best day.
    private var todayPanel: some View {
        let today = service.today
        let days = service.burn?.days ?? []
        let personal = boards?.personal
        let waiting = today == nil && service.awaitingFirstPoll
        func value(_ make: (DashboardToday) -> String) -> String? { today.map(make) ?? (waiting ? nil : "\u{2013}") }
        return DashboardTodayPanel(
            columns: [
                .init(label: "Tokens", value: value { DashboardWords.tokens($0.tokens) },
                      change: DashboardCompare.change(days.map { Double($0.tokens) })),
                .init(label: "Cost", value: value { DashboardWords.cost($0.costUsd) },
                      change: DashboardCompare.change(days.map(\.costUsd))),
                .init(label: "Lines", value: value { DashboardWords.count(Double($0.linesNet)) },
                      note: personal.map { "best \(DashboardWords.count($0.bestLines))" }),
                .init(label: today?.prs == 1 ? "PR merged" : "PRs merged", value: value { DashboardWords.count(Double($0.prs)) },
                      note: personal.map { "best \(DashboardWords.count($0.bestPRs))" }),
            ],
            tallies: today.map { [(DashboardWords.shortDuration($0.activeSeconds), "active"),
                                  ("\($0.sessions)", $0.sessions == 1 ? "session" : "sessions"),
                                  ("\($0.commits)", $0.commits == 1 ? "commit" : "commits")] } ?? [],
            rate: today.flatMap { DashboardWords.costPerThousand($0) })
    }

    private func weekHeader(_ days: [SevenDayBurn.Day]) -> some View {
        let total = days.reduce(0) { $0 + $1.tokens }
        return HStack(alignment: .firstTextBaseline) {
            LanternSectionHeader(title: "This week")
            Spacer()
            Text("\(SevenDayBurn.formatTokens(total)) tokens \u{00B7} \(SevenDayBurn.formatTokens(total / max(days.count, 1))) a day")
                .font(BrandFonts.sans(13))
                .foregroundStyle(LanternPalette.secondary)
        }
    }

    // MARK: Records

    /// The account is here but its web session has ended: today's figures still come in, and the
    /// records wait for a new sign-in.
    private var recordsSignIn: some View {
        HStack(spacing: 14) {
            quiet("Sign in again to see your streak and best days.")
                .frame(maxWidth: .infinity, alignment: .leading)
            LanternButton(title: "Sign in", primary: true, action: signIn)
        }
        .padding(18)
        .lanternGroup()
    }

    /// The streak and the best days in one card, side by side.
    private var recordsCard: some View {
        HStack(alignment: .top, spacing: 0) {
            streakColumn
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(LanternPalette.cardLine).frame(width: 1)
            bestColumn
                .padding(.leading, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .fixedSize(horizontal: false, vertical: true)
        .lanternGroup()
    }

    @ViewBuilder
    private var streakColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(boards?.personal.map { $0.longestStreak > 0 ? "Streak \u{00B7} record \($0.longestStreak)" : "Streak" } ?? "Streak")
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
            if case .ready = service.state, let personal = boards?.personal {
                Text("\(Text("\(personal.currentStreak)").font(BrandFonts.sans(30, weight: .heavy)).tracking(-0.6)) \(personal.currentStreak == 1 ? "day" : "days")")
                    .font(BrandFonts.sans(15, weight: .bold))
                    .lineLimit(1)
                DashboardStreakBar(current: personal.currentStreak, longest: personal.longestStreak)
                    .padding(.trailing, 18)
                Text(DashboardWords.streakNote(current: personal.currentStreak, longest: personal.longestStreak))
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                DashboardBoardsQuiet(state: service.state)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var bestColumn: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Against your best day")
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
            switch service.state {
            case .ready:
                if bests.isEmpty {
                    quiet("Your best day shows here once you\u{2019}ve had one.")
                } else {
                    ForEach(bests, id: \.label) { best in
                        DashboardBestRow(label: best.label,
                                         today: DashboardRaceBoard.value(best.metric, best.today),
                                         best: DashboardRaceBoard.value(best.metric, best.best),
                                         share: DashboardWords.shareOfBest(best.today, best: best.best) ?? 0,
                                         beaten: best.today > best.best)
                    }
                }
            default:
                DashboardBoardsQuiet(state: service.state)
            }
        }
    }


    private var boards: DashboardBoards? {
        if case .ready(let boards) = service.state { boards } else { nil }
    }

    static func open(_ path: String) {
        guard let url = URL(string: Constants.appURL + path) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Today's numbers

    private func tally(_ n: Int, _ one: String, _ many: String) -> some View {
        Text("\(Text("\(n)").font(BrandFonts.sans(13, weight: .bold)).foregroundColor(LanternPalette.text)) \(n == 1 ? one : many)")
            .font(BrandFonts.sans(13))
            .foregroundStyle(LanternPalette.secondary)
    }

    // MARK: Against your best day

    private var bests: [(label: String, today: Double, best: Double, metric: String)] {
        guard let personal = boards?.personal else { return [] }
        let today = service.today
        return [("Lines", Double(today?.linesNet ?? 0), personal.bestLines, "lines_net"),
                ("PRs", Double(today?.prs ?? 0), personal.bestPRs, "prs"),
                ("Active time", today?.activeSeconds ?? 0, personal.bestActiveSeconds, "active_seconds")]
            .filter { $0.2 > 0 }
    }

    // MARK: Quiet states

    private func quiet(_ text: String) -> some View {
        DashboardQuiet(text: text)
    }
}

/// The Dashboard or the Leaderboard with no account to fill it: what the page would show, and
/// signing in as its call to action.
struct DashboardSignIn: View {
    struct Point {
        let symbol: String
        let title: String
        let detail: String
    }

    var leading: AnyView?
    let overline: String
    let top: String
    let accent: String
    let points: [Point]
    let signIn: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DashboardHeader(leading: leading, overline: overline, top: top, accent: accent)
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(points, id: \.title) { point in
                        GuidePoint(symbol: point.symbol, title: point.title, detail: point.detail)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lanternGroup()
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(LanternPalette.text)
        .lanternActionBar("An account is free.") {
            LanternButton(title: "Sign in", cta: true, action: signIn)
        }
    }
}

/// A tile's line when there is nothing to show.
struct DashboardQuiet: View {
    let text: String

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(13))
            .foregroundStyle(LanternPalette.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What a board tile says while the boards are not in hand.
struct DashboardBoardsQuiet: View {
    let state: DashboardState

    var body: some View {
        switch state {
        case .loading: LanternLoader(label: "Reading the board")
        // Signed out, the pages offer to sign in instead of showing this.
        default: DashboardQuiet(text: "The board is out of reach just now. Open it on the web.")
        }
    }
}

/// A tile on the Dashboard or the Leaderboard: a white card whose whole face opens its page on
/// the web. `summary`, when given, is what VoiceOver reads for the tile in place of its parts.
/// `accessory` sits in the top corner outside the card's button, so a switch there works on its own.
struct DashboardTile<Content: View>: View {
    let title: String
    var tag: String?
    var note: String?
    var accessory: AnyView?
    let path: String
    var summary: String?
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { DashboardView.open(path) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title)
                            .font(BrandFonts.sans(15, weight: .bold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let tag { LanternTag(text: tag) }
                        if let note {
                            Text(note)
                                .font(BrandFonts.sans(12))
                                .foregroundStyle(LanternPalette.secondary)
                                .lineLimit(1)
                        }
                    }
                    // The switch's height, so the content starts at the same place with or without one.
                    .frame(minHeight: accessory == nil ? nil : 24, alignment: .leading)
                    content
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                // A small ideal width, so no tile's contents can widen the grid past the window.
                .frame(minWidth: 0, idealWidth: 120, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(LanternPalette.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hovering ? LanternPalette.cardLineHover : LanternPalette.cardLine))
                .shadow(color: .black.opacity(hovering ? 0.06 : 0), radius: 9, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(LanternPress(depth: 0.985))
            .onHover { hovering = $0 }
            .help("Open on the web")
            .accessibilityLabel(summary.map { "\(title): \($0)" } ?? title)
            .accessibilityHint("Opens its page on the web")

            if let accessory {
                accessory
                    .padding(.top, 12)
                    .padding(.trailing, 14)
            }
        }
        .foregroundStyle(LanternPalette.text)
    }
}

/// One of today's big figures: the digits large, units such as "$", "K" and "h" drawn smaller so
/// the numbers carry the rhythm, and the label under it.
struct DashboardFigure: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            DashboardWords.figureRuns(value).reduce(Text(verbatim: "")) { line, run in
                let part = Text(verbatim: run.text)
                    .font(run.isNumber ? Self.digits : Self.units)
                    .foregroundColor(run.isNumber ? LanternPalette.text : LanternPalette.secondary)
                return Text("\(line)\(part)")
            }
            .tracking(-0.5)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            Text(label)
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
        }
        // A small ideal width, so a long figure shrinks in its column instead of widening the grid.
        .frame(minWidth: 0, idealWidth: 40, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }

    private static var digits: Font { BrandFonts.sans(26, weight: .heavy) }
    private static var units: Font { BrandFonts.sans(16, weight: .bold) }
}

/// A row in the race: the rank, a bar as long as the day's figure against the leader's with the
/// name on it, and the figure to the right where the bar never runs under it. Your bar is
/// orange; the others a warm grey.
struct DashboardRaceRow: View {
    let row: DashboardRace.Row
    let fraction: Double
    var metric = "lines_net"
    /// Said beside your name when the figure leaves something out. Outlines the row.
    var note: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(row.rank > 0 ? "\(row.rank)" : "\u{2013}")
                .font(BrandFonts.mono(11, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.secondary)
                .frame(width: 16, alignment: .trailing)
            (Text(row.isYou ? "You" : row.name)
                .font(BrandFonts.sans(13, weight: row.isYou ? .bold : .medium))
             + Text(note.map { "  \u{00B7}  " + $0 } ?? "")
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundColor(PopoverPalette.brandText))
                .lineLimit(1)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .background(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(row.isYou ? PopoverPalette.brand.opacity(0.24) : PopoverPalette.track.opacity(0.75))
                            .frame(width: max(6, geo.size.width * fraction))
                    }
                }
                .overlay {
                    if note != nil {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(PopoverPalette.brand, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
            Text(DashboardRaceBoard.value(metric, row.value))
                .font(BrandFonts.mono(11.5, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.text)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 46, alignment: .trailing)
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((row.rank > 0 ? "\(row.rank), " : "")
            + "\(row.isYou ? "you" : row.name), \(DashboardRaceBoard.amount(metric, row.value))" + (note.map { ", " + $0 } ?? ""))
    }
}

/// A board in "Your ranks": its name, the rank and a detail ("of 5", "top 13%"), and a thin
/// meter under them filled as far up the board as you stand. First place is in the brand colour.
struct DashboardRankRow: View {
    let rank: DashboardRank
    let detail: String

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rank.title)
                    .font(BrandFonts.sans(13))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                Text("#\(rank.rank)")
                    .font(BrandFonts.mono(12, weight: .bold))
                    .foregroundStyle(rank.rank == 1 ? PopoverPalette.brandText : LanternPalette.text)
                    .lineLimit(1)
                    .fixedSize()
                Text(detail)
                    .font(BrandFonts.mono(10.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 54, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PopoverPalette.track)
                    Capsule().fill(PopoverPalette.brand).frame(width: max(3, geo.size.width * rank.standing))
                }
            }
            .frame(height: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank.title): number \(rank.rank), \(detail)")
    }
}

/// The streak as a row of ticks counting toward the record: one per day while that fits, today's
/// run in orange, the record's own tick outlined in ink at the end. Past the record, every tick is lit.
struct DashboardStreakBar: View {
    let current: Int
    let longest: Int

    /// More ticks than this and they blur together; the bar then counts in proportion.
    static let mostTicks = 45

    var body: some View {
        let length = max(current, longest, 1)
        let ticks = min(length, Self.mostTicks)
        let lit = Int((Double(min(current, length)) / Double(length) * Double(ticks)).rounded())
        let record = current < longest ? ticks - 1 : nil
        HStack(spacing: 2) {
            ForEach(0..<ticks, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i == record ? Color.clear : (i < lit ? PopoverPalette.brand : PopoverPalette.track))
                    .overlay {
                        if i == record { RoundedRectangle(cornerRadius: 1.5).strokeBorder(LanternPalette.ink, lineWidth: 1.5) }
                    }
            }
        }
        .frame(height: 15)
        .accessibilityHidden(true)
    }
}

/// One line of "Against your best day": the name, today's figure and the best, and a meter
/// filled as far as today has come, with the record as an ink tick at its end.
struct DashboardBestRow: View {
    let label: String
    let today: String
    let best: String
    let share: Double
    let beaten: Bool

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(today)
                    .font(BrandFonts.mono(12, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                Text(beaten ? "new best" : "of \(best)")
                    .font(BrandFonts.mono(10.5, weight: beaten ? .bold : .regular))
                    .foregroundStyle(beaten ? PopoverPalette.brandText : LanternPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PopoverPalette.track)
                    Capsule().fill(PopoverPalette.brand).frame(width: max(4, geo.size.width * share))
                    Rectangle().fill(LanternPalette.ink).frame(width: 1.5, height: 11)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(beaten ? "\(label): \(today), a new best" : "\(label): \(today) of your best \(best)")
    }
}

/// A small switch of a few words in a capsule, the chosen one on a white knob that slides to it.
struct LanternSwitch<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    let selection: Value
    let choose: (Value) -> Void
    @Namespace private var knob
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let on = option.value == selection
                Button { choose(option.value) } label: {
                    Text(option.label)
                        .font(BrandFonts.sans(11.5, weight: .semibold))
                        .foregroundStyle(on ? LanternPalette.text : LanternPalette.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background {
                            if on {
                                Capsule()
                                    .fill(LanternPalette.card)
                                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "knob", in: knob)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(LanternPalette.ground, in: Capsule())
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.9), value: selection)
    }
}

/// A podium in thin ink, standing on the scene's horizon. The person's step, when they hold one,
/// is the one orange fill; further down the board, a small block of their own stands beside it.
struct DashboardPodium: View {
    let rank: Int?

    private static let step: CGFloat = 46
    private static let heights: [Int: CGFloat] = [1: 96, 2: 68, 3: 48]

    var body: some View {
        HStack(alignment: .bottom, spacing: -1.5) {
            block(2)
            block(1)
            block(3)
            if let rank, rank > 3 {
                VStack(spacing: 4) {
                    Text("#\(rank)")
                        .font(BrandFonts.mono(11, weight: .bold))
                        .foregroundStyle(PopoverPalette.brandText)
                        .lineLimit(1)
                        .fixedSize()
                    Rectangle()
                        .fill(PopoverPalette.brand)
                        .overlay(Rectangle().strokeBorder(LanternPalette.ink, lineWidth: 1.5))
                        .frame(width: 22, height: 20)
                }
                .padding(.leading, 10)
            }
        }
        .accessibilityHidden(true)
    }

    private func block(_ place: Int) -> some View {
        let mine = rank == place
        return VStack(spacing: 6) {
            if place == 1 { DashboardStar(lit: mine).frame(width: 18, height: 18) }
            Text("\(place)")
                .font(BrandFonts.mono(13, weight: .bold))
                .foregroundStyle(mine ? LanternPalette.onInk : LanternPalette.ink)
                .padding(.top, 9)
                .frame(width: Self.step, height: Self.heights[place] ?? 40, alignment: .top)
                .background {
                    Rectangle().fill(mine ? PopoverPalette.brand : .clear)
                    Rectangle().strokeBorder(LanternPalette.ink, lineWidth: 1.5)
                }
        }
    }
}

/// A small five-point star in ink over the top step: filled orange when the top is yours.
struct DashboardStar: View {
    let lit: Bool

    var body: some View {
        StarShape()
            .fill(lit ? PopoverPalette.brand : .clear)
            .overlay(StarShape().stroke(LanternPalette.ink, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)))
    }

    private struct StarShape: Shape {
        func path(in rect: CGRect) -> Path {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let outer = min(rect.width, rect.height) / 2
            let inner = outer * 0.45
            var path = Path()
            for i in 0..<10 {
                let radius = i.isMultiple(of: 2) ? outer : inner
                let angle = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            return path
        }
    }
}
