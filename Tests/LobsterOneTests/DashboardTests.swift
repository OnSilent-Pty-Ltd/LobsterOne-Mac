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
    #expect(words.top == "#3 in Lines Shipped.")
    #expect(words.accent == "Top 4% today.")
}

@Test func headlineFallsBackToTheRace() {
    var boards = DashboardBoards()
    boards.race = DashboardRace(yourRank: 4, rows: [
        .init(rank: 1, name: "a", value: 900, isYou: false), .init(rank: 4, name: "me", value: 300, isYou: true),
    ])
    #expect(DashboardWords.headline(.ready(boards)).top == "#4 in Lines Shipped.")
}

@Test func headlineForFirstPlaceAndFarDown() {
    #expect(DashboardWords.standing(rank("lines_net", 1, of: 50, percentile: 0.98)) == "First of 50 today.")
    #expect(DashboardWords.standing(rank("lines_net", 1, of: 1, percentile: 0)) == "First today.")
    #expect(DashboardWords.standing(rank("lines_net", 30, of: 40, percentile: 0.25)) == "Ahead of 10 today.")
    #expect(DashboardWords.standing(rank("lines_net", 40, of: 40, percentile: 0)) == "On the board today.")
}

@Test func headlineWithoutARank() {
    #expect(DashboardWords.headline(.ready(DashboardBoards())) == ("No rank yet today.", "Ship something to get on the board."))
    #expect(DashboardWords.headline(.signedOut).accent == "Ranks are on the web.")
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
