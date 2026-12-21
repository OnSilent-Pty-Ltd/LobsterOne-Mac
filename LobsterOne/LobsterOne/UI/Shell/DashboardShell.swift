import AppKit
import SwiftUI

/// The Dashboard in the app window: your own day. The week's tokens stand on the scene's horizon,
/// then today's figures, your streak, and today against your best day. Each tile opens its fuller
/// page on the web; where you stand against others is on the Leaderboard.
struct DashboardView: View {
    @ObservedObject var service: DashboardService
    /// Moves the window to another page: the scene's second button goes to the Leaderboard.
    var go: (ShellPlace) -> Void = { _ in }

    var body: some View {
        let session = DashboardSession.from(service.quota)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let session {
                    sessionScene(session)
                } else {
                    let words = DashboardWords.day(service.today, personal: boards?.personal, state: service.state)
                    LanternScene(top: words.top, accent: words.accent) {
                        DashboardWeekArt(burn: service.burn)
                    } actions: {
                        EmptyView()
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                    statsRow
                    tallies
                    // The week moves off the scene when the session takes it.
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            if session != nil { weekTile } else { bestTile }
                            streakTile
                        }
                        .frame(minHeight: Self.bottomRowHeight)
                        if session != nil {
                            GridRow { bestTile.gridCellColumns(2) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 32)
                .padding(.top, 18)
                .padding(.bottom, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .lanternActionBar("Your full history is on the web.") {
            LanternButton(title: "Leaderboard") { go(.leaderboard) }
            LanternButton(title: "Open the web dashboard", cta: true) { Self.open("/dashboard") }
        }
        .task { await service.refresh() }
    }

    // MARK: The session

    /// The live session leads: its pace in the headline, the ring on the horizon, the rate, the
    /// streak and the week's cap under the headline.
    private func sessionScene(_ session: DashboardSession) -> some View {
        let words = session.headline()
        return LanternScene(top: words.top, accent: words.accent) {
            DashboardSessionRing(session: session)
        } actions: {
            EmptyView()
        } extra: {
            VStack(alignment: .leading, spacing: 10) {
                Text(([session.plan.isEmpty ? nil : session.plan, session.rateText].compactMap { $0 }).joined(separator: " \u{00B7} "))
                    .font(BrandFonts.sans(14))
                    .foregroundStyle(LanternPalette.secondary)
                HStack(spacing: 6) {
                    if let streak = boards?.personal?.currentStreak, streak > 0 {
                        DashboardChip(text: "Day \(streak)", flame: true)
                    }
                    if let week = session.weekPercent {
                        DashboardChip(text: "Week \(Int(week.rounded()))% used")
                    }
                }
            }
        }
    }

    // MARK: Today against the week

    /// Tokens and cost say how today compares with the days before it; lines and PRs, the best day.
    private var statsRow: some View {
        let today = service.today
        let days = service.burn?.days ?? []
        let tokens = days.map { Double($0.tokens) }
        let cost = days.map(\.costUsd)
        let personal = boards?.personal
        return HStack(spacing: 10) {
            DashboardStat(label: "Tokens", value: today.map { DashboardWords.tokens($0.tokens) } ?? "\u{2013}",
                          change: DashboardCompare.change(tokens), trend: tokens)
            DashboardStat(label: "Cost", value: today.map { DashboardWords.cost($0.costUsd) } ?? "\u{2013}",
                          change: DashboardCompare.change(cost), trend: cost)
            DashboardStat(label: "Lines", value: today.map { DashboardWords.count(Double($0.linesNet)) } ?? "\u{2013}",
                          note: personal.map { "best \(DashboardWords.count($0.bestLines))" })
            DashboardStat(label: today?.prs == 1 ? "PR merged" : "PRs merged", value: today.map { DashboardWords.count(Double($0.prs)) } ?? "\u{2013}",
                          note: personal.map { "best \(DashboardWords.count($0.bestPRs))" })
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The rest of today in one line.
    @ViewBuilder
    private var tallies: some View {
        if let today = service.today {
            HStack(spacing: 14) {
                Text("\(Text(DashboardWords.shortDuration(today.activeSeconds)).font(BrandFonts.sans(13, weight: .bold)).foregroundColor(LanternPalette.text)) active")
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(LanternPalette.secondary)
                tally(today.sessions, "session", "sessions")
                tally(today.commits, "commit", "commits")
                Spacer(minLength: 0)
                if let rate = DashboardWords.costPerThousand(today) {
                    Text(rate)
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(LanternPalette.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
        } else if service.awaitingFirstPoll {
            LanternLoader(label: "Waiting for today\u{2019}s check-in")
        }
    }

    /// The week's tokens, off the scene and into a tile when the session takes the horizon.
    private var weekTile: some View {
        DashboardTile(title: "This week", note: service.burn.map { "\($0.formattedTotalTokens) tokens" }, path: "/dashboard",
                      summary: service.burn.map { "\($0.formattedTotalTokens) tokens this week" }) {
            if service.burn?.days.isEmpty == false {
                DashboardWeekArt(burn: service.burn, showsTotal: false)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                quiet("Your week shows after the next check-in.")
            }
        }
    }

    static let bottomRowHeight: CGFloat = 132

    private var boards: DashboardBoards? {
        if case .ready(let boards) = service.state { boards } else { nil }
    }

    /// What VoiceOver hears for a board tile while the boards are being read.
    private var boardsLoading: String? {
        if case .loading = service.state { "loading" } else { nil }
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

    // MARK: Streak

    private var streakTile: some View {
        let personal = boards?.personal
        return DashboardTile(title: "Streak", note: personal.flatMap { $0.longestStreak > 0 ? "record \($0.longestStreak)" : nil },
                             path: "/achievements", summary: streakSummary ?? boardsLoading) {
            switch service.state {
            case .ready:
                if let personal {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(Text("\(personal.currentStreak)").font(BrandFonts.sans(30, weight: .heavy)).tracking(-0.6)) \(personal.currentStreak == 1 ? "day" : "days")")
                            .font(BrandFonts.sans(15, weight: .bold))
                            .lineLimit(1)
                        DashboardStreakBar(current: personal.currentStreak, longest: personal.longestStreak)
                        Text(DashboardWords.streakNote(current: personal.currentStreak, longest: personal.longestStreak))
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                } else {
                    quiet("Your streak could not be read just now.")
                }
            default:
                boardsQuiet("Your streak is on the web.")
            }
        }
    }

    private var streakSummary: String? {
        guard let personal = boards?.personal else { return nil }
        return "\(DashboardWords.plural(personal.currentStreak, "day", "days")), record \(personal.longestStreak). "
            + DashboardWords.streakNote(current: personal.currentStreak, longest: personal.longestStreak)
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

    private var bestTile: some View {
        DashboardTile(title: "Against your best day", path: "/achievements", summary: bestSummary ?? boardsLoading) {
            switch service.state {
            case .ready:
                if bests.isEmpty {
                    quiet("Your best day shows here once you\u{2019}ve had one.")
                } else {
                    VStack(spacing: 9) {
                        ForEach(bests, id: \.label) { best in
                            DashboardBestRow(label: best.label,
                                             today: DashboardRaceBoard.value(best.metric, best.today),
                                             best: DashboardRaceBoard.value(best.metric, best.best),
                                             share: DashboardWords.shareOfBest(best.today, best: best.best) ?? 0,
                                             beaten: best.today > best.best)
                        }
                    }
                }
            default:
                boardsQuiet("Your best days are on the web.")
            }
        }
    }

    private var bestSummary: String? {
        guard !bests.isEmpty else { return nil }
        return bests.map { "\($0.label) \(DashboardRaceBoard.value($0.metric, $0.today)) of \(DashboardRaceBoard.value($0.metric, $0.best))" }
            .joined(separator: ", ")
    }

    // MARK: Quiet states

    private func quiet(_ text: String) -> some View {
        DashboardQuiet(text: text)
    }

    /// What a board tile says while the boards are not in hand.
    @ViewBuilder
    private func boardsQuiet(_ signedOut: String) -> some View {
        DashboardBoardsQuiet(state: service.state, signedOut: signedOut)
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
    let signedOut: String

    var body: some View {
        switch state {
        case .loading: LanternLoader(label: "Reading the board")
        case .unavailable: DashboardQuiet(text: "The board is out of reach just now. Open it on the web.")
        default: DashboardQuiet(text: signedOut)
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

/// The week's tokens as the Dashboard scene's drawing: seven blocks in thin ink standing on the
/// horizon, today's the one orange fill, the week's total over them and the daily average dashed
/// across. The day letters sit under the horizon. Pointing at a day prints its figure. The blocks
/// grow in when the page opens, unless Reduce Motion is on.
struct DashboardWeekArt: View {
    let burn: SevenDayBurn?
    /// The "9.4M tokens this week" line over the blocks; a tile that names the total leaves it out.
    var showsTotal = true
    @State private var grown = false
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let barWidth: CGFloat = 28
    static let gap: CGFloat = 8
    /// The tallest block; the space above it holds its printed figure.
    static let tallest: CGFloat = 104
    static var width: CGFloat { 7 * barWidth + 6 * gap }
    private static let headroom: CGFloat = 16

    var body: some View {
        if let burn, !burn.days.isEmpty {
            chart(burn)
        }
    }

    private func chart(_ burn: SevenDayBurn) -> some View {
        let days = burn.days
        let values = days.map(\.tokens)
        let fractions = DashboardWeek.fractions(values)
        let todayIndex = days.lastIndex { $0.isToday() }
        let peakIndex = values.max().flatMap { peak in peak > 0 ? values.lastIndex(of: peak) : nil }
        let labelled = Set([hovered ?? todayIndex, peakIndex].compactMap { $0 })
        return VStack(alignment: .leading, spacing: 6) {
            if showsTotal {
                Text("\(burn.formattedTotalTokens) tokens this week")
                    .font(BrandFonts.mono(10.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: Self.gap) {
                    ForEach(days.indices, id: \.self) { i in
                        block(fractions[i], today: i == todayIndex, labelled: labelled.contains(i), tokens: days[i].tokens)
                            .frame(width: Self.barWidth, height: Self.tallest + Self.headroom, alignment: .bottom)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { hovered = i } else if hovered == i { hovered = nil }
                            }
                            .help("\(days[i].longLabel): \(SevenDayBurn.formatTokens(days[i].tokens)) tokens")
                            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86).delay(Double(i) * 0.035), value: grown)
                    }
                }
                if let average = DashboardWeek.averageFraction(values) {
                    averageLine(average)
                }
            }
            // A path takes all the width it is offered; the week is exactly seven blocks wide.
            .frame(width: Self.width)
        }
        .overlay(alignment: .bottomLeading) {
            // Under the horizon, in the band the scene leaves below it.
            HStack(spacing: Self.gap) {
                ForEach(days.indices, id: \.self) { i in
                    Text(days[i].weekdayInitial)
                        .font(BrandFonts.mono(10.5, weight: i == todayIndex || i == hovered ? .bold : .regular))
                        .foregroundStyle(i == todayIndex ? PopoverPalette.brandText : LanternPalette.secondary)
                        .frame(width: Self.barWidth)
                }
            }
            .offset(y: 20)
        }
        .onAppear { grown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens per day, last seven days, \(burn.formattedTotalTokens) in all")
        .accessibilityValue(days.map { "\($0.longLabel) \(SevenDayBurn.formatTokens($0.tokens))" }.joined(separator: ", "))
    }

    private func block(_ fraction: Double, today: Bool, labelled: Bool, tokens: Int) -> some View {
        let height = grown ? max(fraction > 0 ? 4 : 1.5, Self.tallest * fraction) : 1.5
        return Rectangle()
            .fill(today ? PopoverPalette.brand : LanternPalette.card)
            .overlay(Rectangle().strokeBorder(LanternPalette.ink, lineWidth: 1.5))
            .frame(height: height)
            .overlay(alignment: .top) {
                if labelled && tokens > 0 {
                    Text(SevenDayBurn.formatTokens(tokens))
                        .font(BrandFonts.mono(10, weight: .bold))
                        .foregroundStyle(today ? PopoverPalette.brandText : LanternPalette.secondary)
                        .fixedSize()
                        .offset(y: -15)
                        .transition(.opacity)
                }
            }
    }

    /// The dashed daily average, with a small "avg" over its left end.
    private func averageLine(_ fraction: Double) -> some View {
        let y = Self.tallest * fraction
        return ZStack(alignment: .bottomLeading) {
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: Self.width, y: 0))
            }
            .stroke(LanternPalette.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(height: 1)
            .padding(.bottom, y)
            Text("avg")
                .font(BrandFonts.mono(9, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
                .padding(.bottom, y + 3)
                .offset(x: 1)
        }
        .frame(height: Self.tallest + Self.headroom, alignment: .bottom)
        .opacity(grown ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(0.25), value: grown)
        .allowsHitTesting(false)
    }
}

/// A row in the race: the rank, a bar as long as the day's figure against the leader's with the
/// name on it, and the figure to the right where the bar never runs under it. Your bar is
/// orange; the others a warm grey.
struct DashboardRaceRow: View {
    let row: DashboardRace.Row
    let fraction: Double
    var metric = "lines_net"

    var body: some View {
        HStack(spacing: 6) {
            Text("\(row.rank)")
                .font(BrandFonts.mono(11, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.secondary)
                .frame(width: 16, alignment: .trailing)
            Text(row.isYou ? "You" : row.name)
                .font(BrandFonts.sans(13, weight: row.isYou ? .bold : .medium))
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
            Text(DashboardRaceBoard.value(metric, row.value))
                .font(BrandFonts.mono(11.5, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.text)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 46, alignment: .trailing)
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.rank), \(row.isYou ? "you" : row.name), \(DashboardRaceBoard.amount(metric, row.value))")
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
