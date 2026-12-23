import Testing
import Foundation
@testable import LobsterOne

private func json(_ text: String) -> Data { Data(text.utf8) }

private func rank(_ metric: String, _ rank: Int, of total: Int, percentile: Double) -> DashboardRank {
    DashboardRank(metric: metric, value: 10, rank: rank, totalUsers: total, percentile: percentile)
}

// MARK: Decoding

@Test func todayRanksBringPercentileToOneScale() throws {
    let ranks = try DashboardDecode.todayRanks(json(#"""
    {"period":"today","metrics":[
      {"metric":"lines_net","value":1204,"rank":3,"total_users":75,"percentile":96},
      {"metric":"prs","value":"2","rank":"9","total_users":"40","percentile":"77.5"}
    ]}
    """#))
    #expect(ranks.count == 2)
    #expect(ranks[0].percentile == 0.96)
    #expect(ranks[0].topPercent == 4)
    #expect(ranks[1].rank == 9)
    #expect(ranks[1].totalUsers == 40)
    #expect(ranks[1].value == 2)
    #expect(abs(ranks[1].percentile - 0.775) < 0.0001)
}

@Test func weekRanksKeepTheWebOrderAndScale() throws {
    let ranks = try DashboardDecode.weekRanks(json(#"""
    {"period":"7d","metrics":[
      {"metric":"streak","value":4,"rank":20,"total_users":300,"percentile":0.93,"computed_at":"2026-12-04T00:15:00Z"},
      {"metric":"commits","value":31,"rank":12,"total_users":300,"percentile":0.96},
      {"metric":"lines_net","value":8200,"rank":5,"total_users":300,"percentile":0.983},
      {"metric":"mystery_board","value":1,"rank":1,"total_users":300,"percentile":1}
    ]}
    """#))
    #expect(ranks.map(\.metric) == ["lines_net", "commits", "streak", "mystery_board"])
    #expect(ranks[0].title == "Lines Shipped")
    #expect(ranks[0].topPercent == 2)
    #expect(ranks[2].title == "Streak")
}

@Test func weekRanksSkipRowsWithoutARank() throws {
    let ranks = try DashboardDecode.weekRanks(json(#"{"period":"7d","metrics":[{"metric":"prs","value":1},{"metric":"commits","rank":4,"percentile":0.5}]}"#))
    #expect(ranks.map(\.metric) == ["commits"])
    #expect(ranks[0].totalUsers == 0)
}

@Test func emptyRanksDecodeToNothing() throws {
    #expect(try DashboardDecode.weekRanks(json(#"{"period":"7d","metrics":[]}"#)).isEmpty)
    #expect(try DashboardDecode.todayRanks(json(#"{"period":"today"}"#)).isEmpty)
}

private func daily(entries: Int, you: Int?) -> Data {
    let rows = (1...entries).map { #"{"rank":\#($0),"name":"user\#($0)","value":\#(1000 - $0),"user_id":"u\#($0)","is_you":\#($0 == you)}"# }
    let rank = you.map(String.init) ?? "null"
    return json(#"{"metric":"lines_net","today":{"your_rank":\#(rank),"total_users":\#(entries),"entries":[\#(rows.joined(separator: ","))]},"yesterday":{}}"#)
}

@Test func raceKeepsTheTopFiveAndAddsYou() throws {
    let race = try DashboardDecode.race(daily(entries: 20, you: 12))
    #expect(race.rows.map(\.rank) == [1, 2, 3, 4, 5, 12])
    #expect(race.yourRank == 12)
    #expect(race.rows.last?.isYou == true)
    #expect(race.rows.last?.value == 988)
}

@Test func raceWithYouInTheTopFiveHasNoExtraRow() throws {
    let race = try DashboardDecode.race(daily(entries: 20, you: 2))
    #expect(race.rows.map(\.rank) == [1, 2, 3, 4, 5])
    #expect(race.yourRank == 2)
}

@Test func raceWithoutYouOrAnyone() throws {
    let race = try DashboardDecode.race(daily(entries: 3, you: nil))
    #expect(race.rows.count == 3)
    #expect(race.yourRank == nil)
    let empty = try DashboardDecode.race(json(#"{"metric":"lines_net","today":{"your_rank":null,"total_users":0,"entries":[]}}"#))
    #expect(empty.rows.isEmpty)
}

@Test func personalReadsStreakAndBests() throws {
    let personal = try DashboardDecode.personal(json(#"""
    {"streak":{"current":6,"longest":21,"last_active_date":"2026-12-04"},
     "personal_bests":{"lines":{"value":3412,"date":"2026-11-02"},"prs":{"value":"4","date":null},
       "commits":{"value":17,"date":null},"active_seconds":{"value":"20520.5","date":null}},
     "rising_star":false,"work_pattern":"balanced","trends":{}}
    """#))
    #expect(personal.currentStreak == 6)
    #expect(personal.longestStreak == 21)
    #expect(personal.bestLines == 3412)
    #expect(personal.bestPRs == 4)
    #expect(personal.bestActiveSeconds == 20520.5)
}

@Test func personalWithNothingYetIsZeros() throws {
    let personal = try DashboardDecode.personal(json("{}"))
    #expect(personal == DashboardPersonal(currentStreak: 0, longestStreak: 0, bestLines: 0, bestPRs: 0, bestCommits: 0, bestActiveSeconds: 0))
}

// MARK: Headline

@Test func headlineLeadsWithTheBestRankToday() {
    var boards = DashboardBoards()
    boards.todayRanks = [rank("prs", 9, of: 40, percentile: 0.775), rank("lines_net", 3, of: 75, percentile: 0.96)]
    let words = DashboardWords.headline(.ready(boards))
    #expect(words.top == "#3 in lines.")
    #expect(words.accent == "Top 4% today.")
}

@Test func headlineFallsBackToTheRace() {
    var boards = DashboardBoards()
    boards.race = DashboardRace(yourRank: 4, rows: [
        .init(rank: 1, name: "a", value: 900, isYou: false), .init(rank: 4, name: "me", value: 300, isYou: true),
    ])
    #expect(DashboardWords.headline(.ready(boards)).top == "#4 in lines.")
}

@Test func headlineForFirstPlaceAndFarDown() {
    #expect(DashboardWords.standing(rank("lines_net", 1, of: 50, percentile: 0.98)) == "First of 50 today.")
    #expect(DashboardWords.standing(rank("lines_net", 1, of: 1, percentile: 0)) == "First today.")
    #expect(DashboardWords.standing(rank("lines_net", 30, of: 40, percentile: 0.25)) == "Ahead of 10 today.")
    #expect(DashboardWords.standing(rank("lines_net", 40, of: 40, percentile: 0)) == "On the board today.")
}

@Test func headlineWithoutARank() {
    #expect(DashboardWords.headline(.ready(DashboardBoards())) == ("No rank yet today.", "Ship something to get on the board."))
    #expect(DashboardWords.headline(.signedOut).accent == "Sign in to join.")
    #expect(DashboardWords.headline(.loading).top == "Checking the boards.")
    #expect(DashboardWords.headline(.unavailable).top == "The boards are out of reach.")
}

@Test func dashboardFormats() {
    #expect(DashboardWords.duration(8040) == "2 h 14 m")
    #expect(DashboardWords.duration(59) == "0 m")
    #expect(DashboardWords.cost(4.2) == "$4.20")
    #expect(DashboardWords.cost(152.4) == "$152")
    #expect(DashboardWords.count(1204) == "1,204" || DashboardWords.count(1204) == "1\u{202F}204" || DashboardWords.count(1204) == "1.204")
    #expect(DashboardWords.count(-1_500_000) == "-1.5M")
    #expect(DashboardWords.duration(3600) == "1 h 0 m")
}

// MARK: Tiles

@Test func rankStandingMatchesTheTopShare() {
    #expect(abs(rank("lines_net", 2, of: 8, percentile: 0.86).standing - 0.86) < 0.0001)
    #expect(abs(rank("prs", 2, of: 8, percentile: 0.749).standing - 0.75) < 0.0001)
    // "Top 1%" is the floor, so the meter stops just short of full.
    #expect(abs(rank("lines_net", 1, of: 500, percentile: 1).standing - 0.99) < 0.0001)
    #expect(rank("lines_net", 40, of: 40, percentile: 0).standing == 0)
}

@Test func weekFractionsScaleToTheBusiestDay() {
    #expect(DashboardWeek.fractions([0, 50, 100, 25]) == [0, 0.5, 1, 0.25])
    #expect(DashboardWeek.fractions([0, 0, 0]) == [0, 0, 0])
    #expect(DashboardWeek.fractions([Int]()).isEmpty)
    #expect(DashboardWeek.averageFraction([0, 0]) == nil)
    #expect(DashboardWeek.averageFraction([100, 50, 0, 50]) == 0.5)
}

@Test func raceBarsDrawNothingBackwards() {
    let race = DashboardRace(yourRank: 3, rows: [
        .init(rank: 1, name: "a", value: 2000, isYou: false), .init(rank: 2, name: "b", value: 500, isYou: false),
        .init(rank: 3, name: "me", value: -40, isYou: true),
    ])
    #expect(race.fractions == [1, 0.25, 0])
    #expect(!race.justYou)
    #expect(DashboardRace(yourRank: 1, rows: [.init(rank: 1, name: "me", value: 4614, isYou: true)]).justYou)
}

@Test func weekDotsFollowTheTokenBuckets() {
    let burn = SevenDayBurn.from([0, 1200, 0, 5].enumerated().map { i, tokens in
        DailyUsage(date: "2026-12-0\(i + 1)", inputTokens: tokens, outputTokens: 0, costUsd: 0)
    })
    #expect(DashboardWeek.activeDays(burn) == [false, true, false, true])
    #expect(DashboardWeek.activeDays(nil).isEmpty)
}

@Test func figuresSplitIntoNumbersAndUnits() {
    func runs(_ s: String) -> [String] { DashboardWords.figureRuns(s).map { ($0.isNumber ? "#" : "u") + $0.text } }
    #expect(runs("566K") == ["#566", "uK"])
    #expect(runs("$66.80") == ["u$", "#66.80"])
    #expect(runs("1h 28m") == ["#1", "uh ", "#28", "um"])
    #expect(runs("4,614") == ["#4,614"])
    #expect(runs("-1.5M") == ["#-1.5", "uM"])
    #expect(DashboardWords.shortDuration(88 * 60) == "1h 28m")
    #expect(DashboardWords.shortDuration(38 * 60) == "38m")
}

// MARK: Dashboard and Leaderboard, split

private let today = DashboardToday(tokens: 1_400_000, costUsd: 142, activeSeconds: 11_220, linesNet: 2216,
                                   sessions: 6, commits: 19, prs: 15)
private let personal = DashboardPersonal(currentStreak: 29, longestStreak: 38, bestLines: 36_783, bestPRs: 40,
                                         bestCommits: 90, bestActiveSeconds: 50_520)

@Test func dayHeadlineLeadsWithLinesThenTheStreak() {
    let words = DashboardWords.day(today, personal: personal, state: .ready(DashboardBoards()))
    #expect(words.top.hasSuffix(" lines today."))
    #expect(words.accent == "Day 29 in a row.")
    var one = personal; one.currentStreak = 1
    #expect(DashboardWords.day(today, personal: one, state: .loading).accent == "Day one of a streak.")
}

@Test func dayHeadlineWithoutLinesOrFigures() {
    var tokensOnly = today; tokensOnly.linesNet = 0
    #expect(DashboardWords.day(tokensOnly, personal: nil, state: .loading).top == "1.4M tokens today.")
    #expect(DashboardWords.day(tokensOnly, personal: nil, state: .loading).accent == "One moment.")
    var nothing = tokensOnly; nothing.tokens = 0
    #expect(DashboardWords.day(nothing, personal: nil, state: .signedOut).top == "A quiet day so far.")
    #expect(DashboardWords.day(nil, personal: nil, state: .ready(DashboardBoards())).top == "Your day so far.")
    #expect(DashboardWords.day(nil, personal: nil, state: .ready(DashboardBoards())).accent == "Ship today to start a streak.")
}

@Test func streakNoteCountsTheDaysToBeatTheRecord() {
    #expect(DashboardWords.streakNote(current: 29, longest: 38) == "10 more days to beat your record.")
    #expect(DashboardWords.streakNote(current: 37, longest: 38) == "2 more days to beat your record.")
    #expect(DashboardWords.streakNote(current: 38, longest: 38) == "Your longest streak yet.")
    #expect(DashboardWords.streakNote(current: 1, longest: 1) == "Day one. Come back tomorrow.")
    #expect(DashboardWords.streakNote(current: 0, longest: 12) == "Ship today to start one.")
}

@Test func bestDayShareAndCostPerThousand() {
    #expect(DashboardWords.shareOfBest(15, best: 40) == 0.375)
    #expect(DashboardWords.shareOfBest(50, best: 40) == 1)
    #expect(DashboardWords.shareOfBest(5, best: 0) == nil)
    #expect(DashboardWords.costPerThousand(today) == "$0.10 per 1K tokens")
    var cheap = today; cheap.costUsd = 12
    #expect(DashboardWords.costPerThousand(cheap) == "$0.009 per 1K tokens")
    var none = today; none.tokens = 0
    #expect(DashboardWords.costPerThousand(none) == nil)
}

@Test func raceValuesFollowTheBoard() {
    #expect(DashboardRaceBoard.value("active_seconds", 7500) == "2h 5m")
    #expect(DashboardRaceBoard.amount("prs", 1) == "1 PR")
    #expect(DashboardRaceBoard.amount("commits", 3) == "3 commits")
    #expect(DashboardRaceBoard.label("active_seconds") == "Time")
}

@Test func raceNoteSaysHowFarAheadOrBehind() {
    func row(_ rank: Int, _ value: Double, you: Bool = false) -> DashboardRace.Row {
        .init(rank: rank, name: "user\(rank)", value: value, isYou: you)
    }
    let ahead = DashboardRace(yourRank: 1, rows: [row(1, 2216, you: true), row(2, 1730)])
    #expect(DashboardRaceBoard.note(ahead, metric: "lines_net") == "486 lines ahead of second place.")
    let behind = DashboardRace(yourRank: 3, rows: [row(1, 9), row(2, 6), row(3, 5, you: true)])
    #expect(DashboardRaceBoard.note(behind, metric: "prs") == "1 PR behind #2.")
    let level = DashboardRace(yourRank: 2, rows: [row(1, 600), row(2, 600, you: true)])
    #expect(DashboardRaceBoard.note(level, metric: "active_seconds") == "Level with #1.")
    #expect(DashboardRaceBoard.note(DashboardRace(yourRank: 1, rows: [row(1, 10, you: true)]), metric: "lines_net") == "Just you on this board so far.")
    #expect(DashboardRaceBoard.note(DashboardRace(yourRank: nil, rows: [row(1, 10)]), metric: "lines_net") == "You\u{2019}re not on this board yet today.")
    #expect(DashboardRaceBoard.note(DashboardRace(yourRank: nil, rows: []), metric: "lines_net") == "Nobody on this board yet today.")
}

@MainActor
@Test func serviceKeepsLinesWithTheBoardsAndOthersAsRead() {
    let lines = DashboardRace(yourRank: 1, rows: [.init(rank: 1, name: "you", value: 10, isYou: true)])
    let prs = DashboardRace(yourRank: 2, rows: [.init(rank: 1, name: "a", value: 4, isYou: false)])
    let service = DashboardService(today: nil, burn: nil, state: .ready(DashboardBoards(race: lines)),
                                   raceMetric: "prs", otherRaces: ["prs": prs])
    #expect(service.race("lines_net") == .ready(lines))
    #expect(service.race("prs") == .ready(prs))
    #expect(service.race("commits") == .loading)
    let signedOut = DashboardService(today: nil, burn: nil, state: .signedOut)
    #expect(signedOut.race("lines_net") == nil)
}

@MainActor
@Test func signingOutDropsTheAccountAndSigningInReadsAgain() {
    let service = DashboardService(today: today, burn: nil, quota: .empty, state: .ready(DashboardBoards()))
    #expect(!service.boardsNeedSignIn)
    service.accountChanged(signedIn: false)
    #expect(!service.signedIn)
    #expect(service.boardsNeedSignIn)
    #expect(service.state == .signedOut)
    #expect(service.today == nil)
    #expect(service.quota == nil)
    service.accountChanged(signedIn: true)
    #expect(service.signedIn)
    #expect(service.state == .loading)
}

@MainActor
@Test func anEndedSessionKeepsTodayButTheBoardsNeedSignIn() {
    let service = DashboardService(today: today, burn: nil, state: .signedOut)
    #expect(service.signedIn)
    #expect(service.boardsNeedSignIn)
    #expect(service.today != nil)
}

// MARK: Board near you

private func rows(_ count: Int, you: Int?) -> [DashboardRace.Row] {
    (1...count).map { .init(rank: $0, name: "user\($0)", value: Double(1000 - $0), isYou: $0 == you) }
}

@Test func boardNearYouKeepsThreeAboveAndThreeBelow() {
    #expect(DashboardRace.window(rows(30, you: 12), span: 3).map(\.rank) == [9, 10, 11, 12, 13, 14, 15])
}

@Test func boardNearYouStaysFullAtTheTopAndBottom() {
    #expect(DashboardRace.window(rows(30, you: 2), span: 3).map(\.rank) == [1, 2, 3, 4, 5, 6, 7])
    #expect(DashboardRace.window(rows(30, you: 29), span: 3).map(\.rank) == [24, 25, 26, 27, 28, 29, 30])
    #expect(DashboardRace.window(rows(4, you: 3), span: 3).map(\.rank) == [1, 2, 3, 4])
}

@Test func boardWithoutYouShowsTheTop() {
    #expect(DashboardRace.window(rows(30, you: nil), span: 3).map(\.rank) == [1, 2, 3, 4, 5, 6, 7])
}

@Test func boardNearYouDecodesTheWindow() throws {
    let board = try DashboardDecode.nearYou(daily(entries: 40, you: 20))
    #expect(board.yourRank == 20)
    #expect(board.rows.map(\.rank) == Array(17...23))
}

@Test func boardNearYouAddsYouAtZeroWhenTheBoardLeavesYouOut() throws {
    let board = try DashboardDecode.nearYou(daily(entries: 2, you: nil))
    #expect(board.rows.map(\.rank) == [1, 2, 3])
    #expect(board.rows.last?.isYou == true)
    #expect(board.rows.last?.value == 0)
    #expect(board.yourRank == 3)
}

@Test func boardNearYouOnAnEmptyBoardIsJustYou() throws {
    let board = try DashboardDecode.nearYou(json(#"{"metric":"prs","today":{"your_rank":null,"total_users":0,"entries":[]}}"#))
    #expect(board.rows.count == 1)
    #expect(board.rows[0].isYou && board.rows[0].rank == 1)
}

@Test func boardRowsCarryUserIds() throws {
    let board = try DashboardDecode.nearYou(json(#"{"metric":"lines_net","today":{"your_rank":2,"entries":[{"rank":1,"name":"Tina","value":517,"is_you":false,"user_id":"u-tina"},{"rank":2,"name":"Pierre","value":122,"is_you":true,"user_id":"u-me"}]}}"#))
    #expect(board.rows.map(\.userId) == ["u-tina", "u-me"])
}

@Test func boardReactionsDecodeAndGive() throws {
    let r = try DashboardDecode.reactions(json(#"{"reactions":{"u-tina":{"🔥":2,"👏":1}},"my_reactions":{"u-tina":"🔥"}}"#))
    #expect(r.counts["u-tina"] == ["🔥": 2, "👏": 1])
    #expect(r.mine["u-tina"] == "🔥")
    let switched = r.giving("🚀", to: "u-tina")
    #expect(switched.counts["u-tina"] == ["🔥": 1, "👏": 1, "🚀": 1])
    #expect(switched.mine["u-tina"] == "🚀")
    let back = BoardReactions(counts: ["u-david": ["👍": 1]], mine: ["u-david": "👍"]).giving(nil, to: "u-david")
    #expect(back.counts["u-david"] == nil)
    #expect(back.mine["u-david"] == nil)
    #expect(try DashboardDecode.reactions(json("{}")) == BoardReactions())
}
