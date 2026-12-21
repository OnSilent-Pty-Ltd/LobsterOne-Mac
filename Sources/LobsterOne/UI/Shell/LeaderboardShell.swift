import SwiftUI

/// The Leaderboard in the app window: you against everyone. The best rank today as a podium on the
/// horizon, then today's race on the board of your choice beside your ranks, for today or the week.
struct LeaderboardView: View {
    @ObservedObject var service: DashboardService
    /// Moves the window to another page: the scene's second button goes back to the Dashboard.
    var go: (ShellPlace) -> Void = { _ in }
    @State private var period: Period = .today

    enum Period: Hashable { case today, week }

    var body: some View {
        let words = DashboardWords.headline(service.state)
        ScrollView {
        VStack(alignment: .leading, spacing: 0) {
            LanternScene(top: words.top, accent: words.accent) {
                DashboardPodium(rank: boards?.best?.rank)
            } actions: {
                EmptyView()
            }

            VStack(alignment: .leading, spacing: 14) {
                LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                // The race takes what the ranks leave; the row keeps its height while the boards load.
                Grid(horizontalSpacing: 12) {
                    GridRow {
                        raceTile
                        ranksTile.frame(width: Self.ranksWidth)
                    }
                    .frame(minHeight: Self.rowHeight)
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
        .lanternActionBar("Every board and every period, on the web.") {
            LanternButton(title: "Dashboard") { go(.dashboard) }
            LanternButton(title: "Open all boards", cta: true) { DashboardView.open("/leaderboard") }
        }
        .task { await service.refresh() }
    }

    static let ranksWidth: CGFloat = 250
    static let rowHeight: CGFloat = 236

    private var boards: DashboardBoards? {
        if case .ready(let boards) = service.state { boards } else { nil }
    }

    private var boardsLoading: String? {
        if case .loading = service.state { "loading" } else { nil }
    }

    // MARK: The race

    private var raceTile: some View {
        let metric = service.raceMetric
        return DashboardTile(title: "The race", accessory: AnyView(raceSwitch), path: "/leaderboard",
                             summary: raceSummary(metric) ?? boardsLoading) {
            switch service.race(metric) {
            case nil:
                DashboardBoardsQuiet(state: service.state, signedOut: "See today\u{2019}s race on the web.")
            case .loading:
                LanternLoader(label: "Reading the \(DashboardRaceBoard.label(metric).lowercased()) board")
            case .failed:
                DashboardQuiet(text: "This board is out of reach just now. Open it on the web.")
            case .ready(let race):
                if race.rows.isEmpty {
                    DashboardQuiet(text: DashboardRaceBoard.note(race, metric: metric))
                } else {
                    raceRows(race, metric: metric)
                }
            }
        }
    }

    private var raceSwitch: some View {
        LanternSwitch(options: DashboardRaceBoard.metrics.map { ($0, DashboardRaceBoard.label($0)) },
                      selection: service.raceMetric) { metric in
            Task { await service.showRace(metric) }
        }
        .accessibilityLabel("Race board")
    }

    private func raceRows(_ race: DashboardRace, metric: String) -> some View {
        let fractions = race.fractions
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(race.rows.enumerated()), id: \.offset) { index, row in
                // A gap before your row when you are further down than the top shown.
                DashboardRaceRow(row: row, fraction: fractions[index], metric: metric)
                    .padding(.top, index > 0 && row.rank > race.rows[index - 1].rank + 1 ? 8 : 0)
            }
            Text(DashboardRaceBoard.note(race, metric: metric))
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 9)
                .overlay(alignment: .top) { Rectangle().fill(LanternPalette.cardLine).frame(height: 1).padding(.top, 2) }
                .padding(.top, 4)
        }
    }

    private func raceSummary(_ metric: String) -> String? {
        guard case .ready(let race) = service.race(metric), !race.rows.isEmpty else { return nil }
        let rows = race.rows.map { "\($0.rank), \($0.isYou ? "you" : $0.name), \(DashboardRaceBoard.amount(metric, $0.value))" }
        return "\(DashboardRaceBoard.label(metric)) board. " + rows.joined(separator: "; ") + ". " + DashboardRaceBoard.note(race, metric: metric)
    }

    // MARK: Your ranks

    private var ranks: [DashboardRank] {
        guard let boards else { return [] }
        switch period {
        case .today:
            return boards.todayRanks.filter { $0.rank > 0 }
                .sorted { (DashboardRank.order.firstIndex(of: $0.metric) ?? 99) < (DashboardRank.order.firstIndex(of: $1.metric) ?? 99) }
        case .week:
            return boards.weekRanks
        }
    }

    private func detail(_ rank: DashboardRank) -> String {
        period == .today && rank.totalUsers > 0 ? "of \(rank.totalUsers)" : "top \(rank.topPercent)%"
    }

    private var ranksTile: some View {
        DashboardTile(title: "Your ranks", accessory: AnyView(periodSwitch), path: "/leaderboard",
                      summary: ranksSummary ?? boardsLoading) {
            switch service.state {
            case .ready:
                if ranks.isEmpty {
                    DashboardQuiet(text: period == .today ? "Today\u{2019}s ranks aren\u{2019}t in yet."
                                   : "Ranks for the week come in after a day on the boards.")
                } else {
                    VStack(spacing: 9) {
                        ForEach(ranks.prefix(6), id: \.metric) { DashboardRankRow(rank: $0, detail: detail($0)) }
                    }
                }
            default:
                DashboardBoardsQuiet(state: service.state, signedOut: "Your ranks are on the web.")
            }
        }
    }

    private var periodSwitch: some View {
        LanternSwitch(options: [(Period.today, "Today"), (Period.week, "7 days")], selection: period) { period = $0 }
            .accessibilityLabel("Ranks for")
    }

    private var ranksSummary: String? {
        guard !ranks.isEmpty else { return nil }
        return (period == .today ? "Today. " : "Last seven days. ")
            + ranks.prefix(6).map { "\($0.title) number \($0.rank), \(detail($0))" }.joined(separator: "; ")
    }
}
