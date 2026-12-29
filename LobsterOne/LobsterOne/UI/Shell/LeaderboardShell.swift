import SwiftUI

/// The Leaderboard in the app window: you against everyone. The best rank today as a podium on the
/// horizon, then today's race on the board of your choice beside your ranks, for today or the week.
struct LeaderboardView: View {
    @ObservedObject var service: DashboardService
    /// Opens the sign-in window.
    var signIn: () -> Void = {}
    /// Moves the window to another page: the scene's second button goes back to the Dashboard.
    var go: (ShellPlace) -> Void = { _ in }
    @State private var period: Period = .today
    @AppStorage(CommitFolders.declinedKey) private var commitsDeclined = false
    /// The quiet line's Review was pressed: the whole question again.
    @State private var reviewingCommits = false

    enum Period: Hashable { case today, week }

    var body: some View {
        if service.boardsNeedSignIn { invite } else { page }
    }

    private var invite: some View {
        let words = DashboardWords.headline(.signedOut)
        return DashboardSignIn(leading: podium(nil), overline: "LEADERBOARD", top: words.top, accent: words.accent,
                               points: [
                                   .init(symbol: "flag.checkered", title: "Today\u{2019}s race",
                                         detail: "Lines, PRs, commits and active time, against everyone building today."),
                                   .init(symbol: "trophy", title: "Your ranks",
                                         detail: "Where you stand on each board, today and over 7 days."),
                               ], signIn: signIn)
            // Coming back to the page tries the session again.
            .task { await Task { await service.refresh() }.value }
    }

    private func podium(_ rank: Int?) -> AnyView {
        AnyView(DashboardPodium(rank: rank).scaleEffect(0.82, anchor: .bottomLeading)
            .frame(height: 118, alignment: .bottom))
    }

    private var page: some View {
        let words = DashboardWords.headline(service.state)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DashboardHeader(leading: podium(boards?.best?.rank),
                                overline: "LEADERBOARD \u{00B7} TODAY", top: words.top, accent: words.accent,
                                detail: raceNote)

                VStack(alignment: .leading, spacing: 10) {
                    commitFolders
                    LanternSectionHeader(title: "Today", link: "Check again") { Task { await service.refresh(force: true) } }
                    raceTile
                    HStack(alignment: .firstTextBaseline) {
                        LanternSectionHeader(title: "Your ranks")
                        Spacer()
                        periodSwitch
                    }
                    .padding(.top, 14)
                    ranksPanel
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
            LanternButton(title: "Open all boards", cta: !asksForCommits) { DashboardView.open("/leaderboard") }
        }
        // In a task of its own: closing the window or leaving the page must not cut the read short.
        .task { await Task { await service.refresh() }.value }
    }

    /// The question is on the page in full, so its button is the call to action.
    private var asksForCommits: Bool {
        !service.commitFolders.waiting.isEmpty && (!commitsDeclined || reviewingCommits)
    }

    /// The question shows on every board, as it is easy to miss; its quiet lines only on Lines.
    @ViewBuilder
    private var commitFolders: some View {
        if asksForCommits {
            CommitFoldersQuestion(service: service) {
                commitsDeclined = true
                reviewingCommits = false
            }
            .padding(.bottom, 8)
        } else if service.raceMetric == "lines_net" {
            CommitFoldersLine(folders: service.commitFolders) { reviewingCommits = true }
                .padding(.bottom, 8)
        }
    }

    /// Why your lines are low, for your row in the Lines race.
    private func uncounted(_ metric: String) -> String? {
        let folders = service.commitFolders.uncounted
        return metric == "lines_net" && !folders.isEmpty ? "\(DiskAccess.list(folders)) not counted" : nil
    }

    /// The race's one line, for under the headline: how far ahead or behind you are.
    private var raceNote: String? {
        guard case .ready(let race) = service.race(service.raceMetric), !race.rows.isEmpty else { return nil }
        return DashboardRaceBoard.note(race, metric: service.raceMetric)
    }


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
                DashboardBoardsQuiet(state: service.state)
            case .loading:
                LanternLoader(label: "Reading the \(DashboardRaceBoard.label(metric).lowercased()) board")
            case .failed:
                DashboardQuiet(text: "This board is out of reach just now. Open it on the web.")
            case .ready(let read):
                let race = uncounted(metric) == nil ? read : read.withYou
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
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(race.rows.enumerated()), id: \.offset) { index, row in
                // A gap before your row when you are further down than the top shown.
                DashboardRaceRow(row: row, fraction: fractions[index], metric: metric,
                                 note: row.isYou ? uncounted(metric) : nil)
                    .padding(.top, index > 0 && row.rank > race.rows[index - 1].rank + 1 ? 8 : 0)
            }
        }
    }

    private func raceSummary(_ metric: String) -> String? {
        guard case .ready(let race) = service.race(metric) else { return nil }
        let missing = uncounted(metric)
        guard !race.rows.isEmpty || missing != nil else { return nil }
        let rows = race.rows.map { "\($0.rank), \($0.isYou ? "you" : $0.name), \(DashboardRaceBoard.amount(metric, $0.value))" }
        return "\(DashboardRaceBoard.label(metric)) board. " + (rows.isEmpty ? "" : rows.joined(separator: "; ") + ". ")
            + DashboardRaceBoard.note(race, metric: metric) + (missing.map { " Your lines in \($0)." } ?? "")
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

    /// Your rank on each board as columns in one card, like the Dashboard's figures.
    @ViewBuilder
    private var ranksPanel: some View {
        switch service.state {
        case .ready:
            if ranks.isEmpty {
                DashboardQuiet(text: period == .today ? "Today\u{2019}s ranks aren\u{2019}t in yet."
                               : "Ranks for the week come in after a day on the boards.")
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lanternGroup()
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(ranks.prefix(4).enumerated()), id: \.element.metric) { index, rank in
                        if index > 0 {
                            Rectangle().fill(LanternPalette.cardLine).frame(width: 1).padding(.vertical, 2)
                        }
                        rankColumn(rank)
                            .padding(.leading, index > 0 ? 16 : 0)
                            .padding(.trailing, 8)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .fixedSize(horizontal: false, vertical: true)
                .lanternGroup()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ranksSummary ?? "Your ranks")
            }
        default:
            DashboardBoardsQuiet(state: service.state)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lanternGroup()
        }
    }

    private func rankColumn(_ rank: DashboardRank) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(rank.title)
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("#\(rank.rank)")
                    .font(BrandFonts.sans(26, weight: .heavy))
                    .tracking(-0.5)
                    .foregroundStyle(rank.rank == 1 ? PopoverPalette.brandText : LanternPalette.text)
                Text(detail(rank))
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PopoverPalette.track)
                    Capsule().fill(PopoverPalette.brand).frame(width: max(3, geo.size.width * rank.standing))
                }
            }
            .frame(height: 4)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
