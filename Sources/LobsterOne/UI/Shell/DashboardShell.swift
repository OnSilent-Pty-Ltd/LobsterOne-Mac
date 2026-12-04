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

            VStack(alignment: .leading, spacing: 16) {
                LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                // Three columns; today's numbers span two, so the tiles line up in both rows
                // whether the sidebar is open or folded.
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        numbersTile.gridCellColumns(2)
                        tokensTile
                    }
                    GridRow {
                        raceTile
                        ranksTile
                        streakTile
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)
            .padding(.top, 20)
            .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await service.refresh() }
    }

    private var boards: DashboardBoards? {
        if case .ready(let boards) = service.state { boards } else { nil }
    }

    /// The person's place on the podium: their best rank today, if they have one.
    private var rank: Int? { boards?.best?.rank }

    static func open(_ path: String) {
        guard let url = URL(string: Constants.appURL + path) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Today's numbers

    private var numbersTile: some View {
        DashboardTile(title: "Today\u{2019}s numbers", path: "/dashboard") {
            if let today = service.today {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 0) {
                        figure(DashboardWords.tokens(today.tokens), "tokens")
                        figure(DashboardWords.cost(today.costUsd), "cost")
                        figure(DashboardWords.duration(today.activeSeconds), "active")
                        figure(DashboardWords.count(Double(today.linesNet)), "lines")
                    }
                    Text([DashboardWords.plural(today.sessions, "session", "sessions"),
                          DashboardWords.plural(today.commits, "commit", "commits"),
                          DashboardWords.plural(today.prs, "PR", "PRs")].joined(separator: " \u{00B7} "))
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(LanternPalette.secondary)
                }
            } else {
                quiet("Your figures show after the next check-in with LobsterOne.")
            }
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(BrandFonts.sans(24, weight: .heavy))
                .tracking(-0.02 * 24)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Tokens this week

    private var tokensTile: some View {
        DashboardTile(title: "Tokens this week", path: "/tokens") {
            if let burn = service.burn, !burn.days.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(burn.formattedTotalTokens) in seven days")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .padding(.top, -6)
                    DashboardWeekBars(burn: burn)
                }
            } else {
                quiet("The week fills in as you work.")
            }
        }
    }

    // MARK: The race

    private var raceTile: some View {
        DashboardTile(title: "The race", tag: "LINES", path: "/leaderboard/geographic") {
            switch service.state {
            case .ready(let boards):
                if let race = boards.race, !race.rows.isEmpty {
                    VStack(spacing: 3) {
                        ForEach(Array(race.rows.enumerated()), id: \.offset) { index, row in
                            // A gap before your row when you are further down than the top shown.
                            raceRow(row).padding(.top, index > 0 && row.rank > race.rows[index - 1].rank + 1 ? 7 : 0)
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

    private func raceRow(_ row: DashboardRace.Row) -> some View {
        HStack(spacing: 8) {
            Text("\(row.rank)")
                .font(BrandFonts.mono(12, weight: row.isYou ? .bold : .regular))
                .foregroundStyle(row.isYou ? PopoverPalette.brandText : LanternPalette.secondary)
                .frame(width: 22, alignment: .trailing)
            Text(row.isYou ? "You" : row.name)
                .font(BrandFonts.sans(13, weight: row.isYou ? .bold : .regular))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(DashboardWords.count(row.value))
                .font(BrandFonts.mono(12, weight: row.isYou ? .bold : .regular))
                .lineLimit(1)
        }
    }

    // MARK: Your ranks

    private var ranksTile: some View {
        DashboardTile(title: "Your ranks", tag: "7 DAYS", path: "/leaderboard") {
            switch service.state {
            case .ready(let boards):
                if boards.weekRanks.isEmpty {
                    quiet("Ranks for the week come in after a day on the boards.")
                } else {
                    VStack(spacing: 3) {
                        ForEach(boards.weekRanks.prefix(6), id: \.metric) { rank in
                            HStack(spacing: 5) {
                                Text(rank.title)
                                    .font(BrandFonts.sans(12.5))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer(minLength: 2)
                                Text("#\(rank.rank)")
                                    .font(BrandFonts.mono(12, weight: .bold))
                                    .lineLimit(1)
                                    .fixedSize()
                                Text("top \(rank.topPercent)%")
                                    .font(BrandFonts.mono(10))
                                    .foregroundStyle(LanternPalette.secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .frame(width: 44, alignment: .trailing)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(rank.title): number \(rank.rank), top \(rank.topPercent) percent")
                        }
                    }
                }
            default:
                boardsQuiet("Your ranks are on the web.")
            }
        }
    }

    // MARK: Streak and bests

    private var streakTile: some View {
        DashboardTile(title: "Streak & bests", path: "/achievements") {
            switch service.state {
            case .ready(let boards):
                if let personal = boards.personal, personal.longestStreak > 0 || personal.bestLines > 0 {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(personal.currentStreak == 1 ? "1 day" : "\(personal.currentStreak) days")
                                .font(BrandFonts.sans(24, weight: .heavy))
                                .tracking(-0.02 * 24)
                            Text("streak \u{00B7} longest \(personal.longestStreak)")
                                .font(BrandFonts.sans(12.5))
                                .foregroundStyle(LanternPalette.secondary)
                        }
                        VStack(spacing: 4) {
                            best("lines", DashboardWords.count(personal.bestLines))
                            best("PRs", DashboardWords.count(personal.bestPRs))
                            best("active time", DashboardWords.duration(personal.bestActiveSeconds))
                        }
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

    private func best(_ label: String, _ value: String) -> some View {
        HStack {
            Text("Best \(label)").font(BrandFonts.sans(13)).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(BrandFonts.mono(12, weight: .medium)).lineLimit(1)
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
        case .loading: quiet("Reading the board\u{2026}")
        case .unavailable: quiet("The board is out of reach just now. Open it on the web.")
        default: quiet(signedOut)
        }
    }
}

/// A tile on the Dashboard: a white card whose whole face opens its page on the web.
struct DashboardTile<Content: View>: View {
    let title: String
    var tag: String?
    let path: String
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
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LanternPalette.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hovering ? LanternPalette.cardLineHover : LanternPalette.cardLine))
            .shadow(color: .black.opacity(hovering ? 0.06 : 0), radius: 9, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(LanternPress(depth: 0.985))
        .foregroundStyle(LanternPalette.text)
        .onHover { hovering = $0 }
        .help("Open on the web")
        .accessibilityHint("Opens its page on the web")
    }
}

/// Seven days of tokens as bars, today's in the brand colour.
struct DashboardWeekBars: View {
    let burn: SevenDayBurn

    var body: some View {
        let peak = max(1, burn.days.map(\.tokens).max() ?? 1)
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(Array(burn.days.enumerated()), id: \.offset) { _, day in
                let today = day.isToday()
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(today ? PopoverPalette.brand : LanternPalette.groundLine)
                        .overlay(RoundedRectangle(cornerRadius: 2.5).strokeBorder(today ? .clear : LanternPalette.cardLineHover, lineWidth: 1))
                        .frame(height: max(3, 50 * CGFloat(day.tokens) / CGFloat(peak)))
                        .frame(height: 50, alignment: .bottom)
                    Text(day.weekdayInitial)
                        .font(BrandFonts.mono(10.5, weight: today ? .bold : .regular))
                        .foregroundStyle(today ? PopoverPalette.brandText : LanternPalette.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.longLabel): \(SevenDayBurn.formatTokens(day.tokens)) tokens")
            }
        }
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
