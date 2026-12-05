import AppKit
import SwiftUI

/// The Dashboard in the app window: the best rank today as a scene, then five tiles, each opening
/// its fuller page on the web.
struct DashboardView: View {
    @ObservedObject var service: DashboardService

    var body: some View {
        let words = DashboardWords.headline(service.state)
        VStack(alignment: .leading, spacing: 0) {
            LanternScene(top: words.top, accent: words.accent) {
                DashboardPodium(rank: rank)
            } actions: {
                LanternActions {
                    LanternButton(title: "Open the web dashboard", primary: true) { Self.open("/dashboard") }
                    LanternButton(title: "All boards") { Self.open("/leaderboard") }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                // Three columns; today's numbers span two, so the tiles line up in both rows
                // whether the sidebar is open or folded.
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    // Each row keeps at least the height its tiles have with figures in them, so the page
                    // doesn't jump when the numbers and boards arrive after the loaders.
                    GridRow {
                        numbersTile.gridCellColumns(2)
                        tokensTile
                    }
                    .frame(minHeight: Self.topRowHeight)
                    GridRow {
                        raceTile
                        ranksTile
                        streakTile
                    }
                    .frame(minHeight: Self.bottomRowHeight)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await service.refresh() }
    }

    static let topRowHeight: CGFloat = 162
    static let bottomRowHeight: CGFloat = 196

    private var boards: DashboardBoards? {
        if case .ready(let boards) = service.state { boards } else { nil }
    }

    /// What VoiceOver hears for a board tile while the boards are being read.
    private var boardsLoading: String? {
        if case .loading = service.state { "loading" } else { nil }
    }

    /// The person's place on the podium: their best rank today, if they have one.
    private var rank: Int? { boards?.best?.rank }

    static func open(_ path: String) {
        guard let url = URL(string: Constants.appURL + path) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Today's numbers

    private var numbersTile: some View {
        let today = service.today
        return DashboardTile(title: "Today\u{2019}s numbers", path: "/dashboard", summary: today.map { Self.numbersSummary($0) } ?? (service.awaitingFirstPoll ? "loading" : nil)) {
            if let today {
                VStack(alignment: .leading, spacing: 12) {
                    // Four equal columns with hairlines between; a figure too wide for its column
                    // shrinks rather than running into the next.
                    HStack(alignment: .top, spacing: 0) {
                        DashboardFigure(value: DashboardWords.tokens(today.tokens), label: "tokens")
                        divider
                        DashboardFigure(value: DashboardWords.cost(today.costUsd), label: "cost")
                        divider
                        DashboardFigure(value: DashboardWords.shortDuration(today.activeSeconds), label: "active")
                        divider
                        DashboardFigure(value: DashboardWords.count(Double(today.linesNet)), label: "lines")
                    }
                    Rectangle().fill(LanternPalette.cardLine).frame(height: 1)
                    HStack(spacing: 14) {
                        tally(today.sessions, "session", "sessions")
                        tally(today.commits, "commit", "commits")
                        tally(today.prs, "PR", "PRs")
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                }
            } else if service.awaitingFirstPoll {
                numbersWaiting
            } else {
                quiet("Your figures show after the next check-in with LobsterOne.")
            }
        }
    }

    /// Today's numbers in outline while the first check-in is on its way: the same columns and
    /// labels, a soft bar where each figure will stand, so the tile does not change shape.
    private var numbersWaiting: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(["tokens", "cost", "active", "lines"].enumerated()), id: \.offset) { index, label in
                    if index > 0 { divider }
                    VStack(alignment: .leading, spacing: 3) {
                        LanternSkeleton(width: 58, height: 22)
                            .padding(.vertical, 4)
                        Text(label)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 0, idealWidth: 40, maxWidth: .infinity, alignment: .leading)
                }
            }
            Rectangle().fill(LanternPalette.cardLine).frame(height: 1)
            LanternLoader(label: "Waiting for today\u{2019}s check-in")
                .frame(height: 17, alignment: .leading)
        }
    }

    private var divider: some View {
        Rectangle().fill(LanternPalette.cardLine).frame(width: 1, height: 44).padding(.trailing, 14)
    }

    private func tally(_ n: Int, _ one: String, _ many: String) -> some View {
        Text("\(Text("\(n)").font(BrandFonts.sans(13, weight: .bold)).foregroundColor(LanternPalette.text)) \(n == 1 ? one : many)")
            .font(BrandFonts.sans(13))
            .foregroundStyle(LanternPalette.secondary)
    }

    static func numbersSummary(_ today: DashboardToday) -> String {
        [DashboardWords.tokens(today.tokens) + " tokens", DashboardWords.cost(today.costUsd) + " cost",
         DashboardWords.duration(today.activeSeconds) + " active", DashboardWords.count(Double(today.linesNet)) + " lines",
         DashboardWords.plural(today.sessions, "session", "sessions"), DashboardWords.plural(today.commits, "commit", "commits"),
         DashboardWords.plural(today.prs, "PR", "PRs")].joined(separator: ", ")
    }

    // MARK: Tokens this week

    private var tokensTile: some View {
        let burn = service.burn.flatMap { $0.days.isEmpty ? nil : $0 }
        return DashboardTile(title: "Tokens this week", path: "/tokens",
                             summary: burn.map { "\($0.formattedTotalTokens) tokens in seven days" } ?? (service.awaitingFirstPoll ? "loading" : nil)) {
            if let burn {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(burn.formattedTotalTokens) in seven days")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .padding(.top, -6)
                    DashboardWeekChart(burn: burn)
                }
            } else if service.awaitingFirstPoll {
                LanternLoader(label: "Reading your week")
            } else {
                quiet("The week fills in as you work.")
            }
        }
    }

    // MARK: The race

    private var raceTile: some View {
        DashboardTile(title: "The race", tag: "LINES", path: "/leaderboard/geographic", summary: raceSummary ?? boardsLoading) {
            switch service.state {
            case .ready(let boards):
                if let race = boards.race, !race.rows.isEmpty {
                    let fractions = race.fractions
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(race.rows.enumerated()), id: \.offset) { index, row in
                            // A gap before your row when you are further down than the top shown.
                            DashboardRaceRow(row: row, fraction: fractions[index])
                                .padding(.top, index > 0 && row.rank > race.rows[index - 1].rank + 1 ? 8 : 0)
                        }
                        if race.justYou {
                            Text("Just you on today\u{2019}s board so far.")
                                .font(BrandFonts.sans(12.5))
                                .foregroundStyle(LanternPalette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 8)
                        }
                    }
                } else {
                    quiet("Nobody has shipped yet today.")
                }
            default:
                boardsQuiet("See today\u{2019}s race on the web.")
            }
        }
    }

    private var raceSummary: String? {
        guard let race = boards?.race, !race.rows.isEmpty else { return nil }
        return race.rows.map { "\($0.rank), \($0.isYou ? "you" : $0.name), \(DashboardWords.count($0.value)) lines" }.joined(separator: "; ")
    }

    // MARK: Your ranks

    private var ranksTile: some View {
        DashboardTile(title: "Your ranks", tag: "7 DAYS", path: "/leaderboard", summary: ranksSummary ?? boardsLoading) {
            switch service.state {
            case .ready(let boards):
                if boards.weekRanks.isEmpty {
                    quiet("Ranks for the week come in after a day on the boards.")
                } else {
                    VStack(spacing: 4) {
                        ForEach(boards.weekRanks.prefix(6), id: \.metric) { DashboardRankRow(rank: $0) }
                    }
                }
            default:
                boardsQuiet("Your ranks are on the web.")
            }
        }
    }

    private var ranksSummary: String? {
        guard let ranks = boards?.weekRanks, !ranks.isEmpty else { return nil }
        return ranks.prefix(6).map { "\($0.title) number \($0.rank), top \($0.topPercent) percent" }.joined(separator: "; ")
    }

    // MARK: Streak and bests

    private var streakTile: some View {
        DashboardTile(title: "Streak & bests", path: "/achievements", summary: streakSummary ?? boardsLoading) {
            switch service.state {
            case .ready(let boards):
                if let personal = boards.personal, personal.longestStreak > 0 || personal.bestLines > 0 {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(Text("\(personal.currentStreak)").font(BrandFonts.sans(28, weight: .heavy)).tracking(-0.6)) \(personal.currentStreak == 1 ? "day" : "days")")
                                .font(BrandFonts.sans(15, weight: .bold))
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                DashboardWeekDots(burn: service.burn)
                                Spacer(minLength: 2)
                                Text("longest \(personal.longestStreak)")
                                    .font(BrandFonts.sans(12))
                                    .foregroundStyle(LanternPalette.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        VStack(spacing: 5) {
                            best("lines", DashboardWords.count(personal.bestLines))
                            best("PRs", DashboardWords.count(personal.bestPRs))
                            best("active time", DashboardWords.duration(personal.bestActiveSeconds))
                        }
                        .padding(.top, 9)
                        .overlay(alignment: .top) { Rectangle().fill(LanternPalette.cardLine).frame(height: 1) }
                    }
                } else if boards.personal == nil {
                    quiet("Your streak could not be read just now.")
                } else {
                    quiet("A day on the board starts your streak.")
                }
            default:
                boardsQuiet("Your streak and bests are on the web.")
            }
        }
    }

    private var streakSummary: String? {
        guard let personal = boards?.personal, personal.longestStreak > 0 || personal.bestLines > 0 else { return nil }
        let active = DashboardWeek.activeDays(service.burn)
        return ["\(DashboardWords.plural(personal.currentStreak, "day", "days")) streak, longest \(personal.longestStreak)",
                active.isEmpty ? nil : "active on \(active.filter { $0 }.count) of the last \(active.count) days",
                "best lines \(DashboardWords.count(personal.bestLines))", "best PRs \(DashboardWords.count(personal.bestPRs))",
                "best active time \(DashboardWords.duration(personal.bestActiveSeconds))"].compactMap { $0 }.joined(separator: ", ")
    }

    private func best(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Best \(label)").font(BrandFonts.sans(12.5)).foregroundStyle(LanternPalette.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(BrandFonts.mono(12, weight: .semibold)).lineLimit(1).fixedSize()
        }
    }

    // MARK: Quiet states

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(BrandFonts.sans(13))
            .foregroundStyle(LanternPalette.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What a board tile says while the boards are not in hand.
    @ViewBuilder
    private func boardsQuiet(_ signedOut: String) -> some View {
        switch service.state {
        case .loading: LanternLoader(label: "Reading the board")
        case .unavailable: quiet("The board is out of reach just now. Open it on the web.")
        default: quiet(signedOut)
        }
    }
}

/// A tile on the Dashboard: a white card whose whole face opens its page on the web. `summary`,
/// when given, is what VoiceOver reads for the tile in place of its parts.
struct DashboardTile<Content: View>: View {
    let title: String
    var tag: String?
    let path: String
    var summary: String?
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button { DashboardView.open(path) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(BrandFonts.sans(15, weight: .bold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let tag { LanternTag(text: tag) }
                }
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
        .foregroundStyle(LanternPalette.text)
        .onHover { hovering = $0 }
        .help("Open on the web")
        .accessibilityLabel(summary.map { "\(title): \($0)" } ?? title)
        .accessibilityHint("Opens its page on the web")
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

/// Seven days of tokens as a small bar chart: rounded-top bars on a baseline, today's in the
/// brand colour with its figure above it, a dashed line at the daily average. Pointing at a day
/// prints that day's figure instead. The bars grow in when the page opens, unless Reduce Motion
/// is on.
struct DashboardWeekChart: View {
    let burn: SevenDayBurn
    @State private var grown = false
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The tallest bar; the space above it holds the printed figure.
    private static let barHeight: CGFloat = 46
    private static let headroom: CGFloat = 14

    var body: some View {
        let days = burn.days
        let fractions = DashboardWeek.fractions(days.map(\.tokens))
        let todayIndex = days.lastIndex { $0.isToday() }
        let labelled = hovered ?? todayIndex
        VStack(spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                if let average = DashboardWeek.averageFraction(days.map(\.tokens)) {
                    averageLine(average)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(days.indices, id: \.self) { i in
                        bar(fractions[i], today: i == todayIndex, hovered: i == hovered, labelled: i == labelled, tokens: days[i].tokens)
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.barHeight + Self.headroom, alignment: .bottom)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { hovered = i } else if hovered == i { hovered = nil }
                            }
                            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86).delay(Double(i) * 0.035), value: grown)
                    }
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(LanternPalette.cardLineHover).frame(height: 1) }
            HStack(spacing: 6) {
                ForEach(days.indices, id: \.self) { i in
                    Text(days[i].weekdayInitial)
                        .font(BrandFonts.mono(10.5, weight: i == todayIndex || i == hovered ? .bold : .regular))
                        .foregroundStyle(i == todayIndex ? PopoverPalette.brandText : LanternPalette.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { grown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens per day, last seven days")
        .accessibilityValue(days.map { "\($0.longLabel) \(SevenDayBurn.formatTokens($0.tokens))" }.joined(separator: ", "))
    }

    private func bar(_ fraction: Double, today: Bool, hovered: Bool, labelled: Bool, tokens: Int) -> some View {
        let height = grown ? max(fraction > 0 ? 3 : 1.5, Self.barHeight * fraction) : 1.5
        let fill: Color = today ? PopoverPalette.brand : (hovered ? PopoverPalette.brand.opacity(0.55) : PopoverPalette.bar)
        return UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
            .fill(fill)
            .frame(height: height)
            .overlay(alignment: .top) {
                if labelled {
                    Text(SevenDayBurn.formatTokens(tokens))
                        .font(BrandFonts.mono(10, weight: .bold))
                        .foregroundStyle(today ? PopoverPalette.brandText : LanternPalette.text)
                        .fixedSize()
                        .offset(y: -14)
                        .transition(.opacity)
                }
            }
    }

    /// The dashed average, with a small "avg" tag at its left end.
    private func averageLine(_ fraction: Double) -> some View {
        let y = Self.barHeight * fraction
        return ZStack(alignment: .bottomLeading) {
            Line()
                .stroke(LanternPalette.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5]))
                .frame(height: 1)
                .padding(.bottom, y)
            Text("avg")
                .font(BrandFonts.mono(8.5, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
                .padding(.horizontal, 2)
                .background(LanternPalette.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 2))
                .padding(.bottom, y + 2)
                .offset(x: -2)
        }
        .frame(height: Self.barHeight + Self.headroom, alignment: .bottom)
        .opacity(grown ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(0.25), value: grown)
        .zIndex(1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

/// A row in the race: the rank, a bar as long as the day's lines against the leader's with the
/// name on it, and the figure to the right where the bar never runs under it. Your bar is
/// orange; the others a warm grey.
struct DashboardRaceRow: View {
    let row: DashboardRace.Row
    let fraction: Double

    var body: some View {
        HStack(spacing: 6) {
            Text("\(row.rank)")
                .font(BrandFonts.mono(11, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.secondary)
                .frame(width: 14, alignment: .trailing)
            Text(row.isYou ? "You" : row.name)
                .font(BrandFonts.sans(12.5, weight: row.isYou ? .bold : .medium))
                .lineLimit(1)
                .padding(.leading, 7)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .background(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(row.isYou ? PopoverPalette.brand.opacity(0.24) : PopoverPalette.track.opacity(0.75))
                            .frame(width: max(6, geo.size.width * fraction))
                    }
                }
            Text(DashboardWords.count(row.value))
                .font(BrandFonts.mono(11.5, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.text)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 38, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.rank), \(row.isYou ? "you" : row.name), \(DashboardWords.count(row.value)) lines")
    }
}

/// A board in "Your ranks": its name, the rank and top share, and a thin meter under them filled
/// as far up the board as you stand.
struct DashboardRankRow: View {
    let rank: DashboardRank

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(rank.title)
                    .font(BrandFonts.sans(12.5))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                Text("#\(rank.rank)")
                    .font(BrandFonts.mono(11.5, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                Text("top \(rank.topPercent)%")
                    .font(BrandFonts.mono(10))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 46, alignment: .trailing)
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
        .accessibilityLabel("\(rank.title): number \(rank.rank), top \(rank.topPercent) percent")
    }
}

/// The last seven days as dots: filled on days with any tokens, today's ringed.
struct DashboardWeekDots: View {
    let burn: SevenDayBurn?

    var body: some View {
        let days = burn?.days ?? []
        let active = DashboardWeek.activeDays(burn)
        HStack(spacing: 2) {
            ForEach(days.indices, id: \.self) { i in
                Circle()
                    .fill(active[i] ? PopoverPalette.brand : PopoverPalette.track)
                    .frame(width: 7, height: 7)
                    .padding(2)
                    .overlay {
                        if days[i].isToday() { Circle().strokeBorder(PopoverPalette.brand, lineWidth: 1.25) }
                    }
                    .help("\(days[i].longLabel): \(active[i] ? "active" : "no activity")")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Active on \(active.filter { $0 }.count) of the last \(active.count) days")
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
