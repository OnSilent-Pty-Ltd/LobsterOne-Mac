import Foundation

/// Today's figures for the Dashboard page, taken from the status poll the app already makes.
struct DashboardToday: Equatable {
    var tokens: Int
    var costUsd: Double
    var activeSeconds: Double
    var linesNet: Int
    var sessions: Int
    var commits: Int
    var prs: Int

    static func from(_ realtime: RealtimeResponse) -> DashboardToday {
        DashboardToday(tokens: realtime.tokens.total, costUsd: realtime.cost_usd,
                       activeSeconds: realtime.active_seconds.total, linesNet: realtime.lines.net,
                       sessions: realtime.sessions, commits: realtime.commits, prs: realtime.prs)
    }

    /// What a thousand tokens cost today, or nil before any tokens.
    var costPerThousandTokens: Double? {
        tokens > 0 && costUsd > 0 ? costUsd / Double(tokens) * 1000 : nil
    }
}

/// The boards the race can show, in the order of their switch.
enum DashboardRaceBoard {
    static let metrics = ["lines_net", "prs", "commits", "active_seconds"]

    /// The switch's short name for a board.
    static func label(_ metric: String) -> String {
        switch metric {
        case "lines_net": "Lines"
        case "prs": "PRs"
        case "commits": "Commits"
        case "active_seconds": "Time"
        default: DashboardRank.title(metric)
        }
    }

    /// A value on that board as the race prints it: time as hours and minutes, the rest counted.
    static func value(_ metric: String, _ value: Double) -> String {
        metric == "active_seconds" ? DashboardWords.shortDuration(value) : DashboardWords.count(value)
    }

    /// The same, with its unit, for sentences and VoiceOver: "486 lines", "1 PR", "2h 5m".
    static func amount(_ metric: String, _ value: Double) -> String {
        let n = Int(value.rounded())
        switch metric {
        case "lines_net": return "\(DashboardWords.count(value)) \(n == 1 ? "line" : "lines")"
        case "prs": return "\(DashboardWords.count(value)) \(n == 1 ? "PR" : "PRs")"
        case "commits": return "\(DashboardWords.count(value)) \(n == 1 ? "commit" : "commits")"
        default: return Self.value(metric, value)
        }
    }

    /// The line under the race: how far ahead or behind you are, or who is on the board.
    static func note(_ race: DashboardRace, metric: String) -> String {
        guard !race.rows.isEmpty else { return "Nobody on this board yet today." }
        if race.justYou { return "Just you on this board so far." }
        guard let you = race.rows.first(where: \.isYou) else { return "You\u{2019}re not on this board yet today." }
        if you.rank == 1, let second = race.rows.first(where: { $0.rank == 2 }) {
            let gap = you.value - second.value
            return gap > 0 ? "\(amount(metric, gap)) ahead of second place." : "Level with second place."
        }
        if let above = race.rows.last(where: { $0.rank < you.rank }) {
            let gap = above.value - you.value
            return gap > 0 ? "\(amount(metric, gap)) behind #\(above.rank)." : "Level with #\(above.rank)."
        }
        return "#\(you.rank) on this board today."
    }
}

/// Where the person stands on one board.
struct DashboardRank: Equatable {
    let metric: String
    let value: Double
    let rank: Int
    let totalUsers: Int
    /// 0 to 1: the share of people behind you. The today-ranks route sends 0 to 100; it is
    /// brought to this scale when decoded so the rest of the page needs one rule.
    let percentile: Double

    /// "Top 4%", worked out the way the web does it so the two never disagree.
    var topPercent: Int { max(1, Int(((1 - percentile) * 100).rounded())) }

    var title: String { Self.title(metric) }

    /// 0 to 1: how far up the board you stand, for the meter beside a rank. Taken from the
    /// rounded "top N%" so the meter and the words beside it always agree.
    var standing: Double { min(1, max(0, 1 - Double(topPercent) / 100)) }

    /// The board's name for the scene's headline, short enough to keep it to two lines.
    var shortTitle: String {
        switch metric {
        case "lines_net": "lines"
        case "prs": "PRs"
        case "commits": "commits"
        case "cost_efficiency": "cost efficiency"
        case "active_seconds": "active time"
        case "streak": "streak"
        default: title.lowercased()
        }
    }

    /// The boards' names as the web shows them.
    static func title(_ metric: String) -> String {
        switch metric {
        case "lines_net": "Lines Shipped"
        case "prs": "PRs Merged"
        case "commits": "Commits"
        case "cost_efficiency": "Cost Efficiency"
        case "active_seconds": "Active Time"
        case "streak": "Streak"
        default: metric.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// The order the boards are listed in, on the web and here.
    static let order = ["lines_net", "prs", "commits", "cost_efficiency", "active_seconds", "streak"]
}

/// Today's Lines Shipped board: its top and, if further down, you.
/// Emoji reactions on one board, shared with the web's boards: by person, emoji → count, and
/// the emoji I gave each person (one each).
struct BoardReactions: Equatable {
    var counts: [String: [String: Int]] = [:]
    var mine: [String: String] = [:]

    /// The board after I give `emoji` to `userId`, or take mine back with nil.
    func giving(_ emoji: String?, to userId: String) -> BoardReactions {
        var next = self
        var person = next.counts[userId] ?? [:]
        if let old = next.mine[userId], let n = person[old] {
            person[old] = n > 1 ? n - 1 : nil
        }
        if let emoji { person[emoji, default: 0] += 1 }
        next.counts[userId] = person.isEmpty ? nil : person
        next.mine[userId] = emoji
        return next
    }
}

struct DashboardRace: Equatable {
    struct Row: Equatable {
        let rank: Int
        let name: String
        let value: Double
        let isYou: Bool
        /// The person's id, for reactions. Empty when the API sent none.
        var userId: String = ""
    }

    var yourRank: Int?
    var rows: [Row]

    /// Each row's bar as a share of the leader's value. Negative days (more lines removed than
    /// added) draw no bar rather than a backwards one.
    var fractions: [Double] { DashboardWeek.fractions(rows.map(\.value)) }

    /// The race with a row for you at 0 when it has none: the board lists only people above zero.
    /// Rank 0, as the rows here may be cut short of the last place.
    var withYou: DashboardRace {
        guard yourRank == nil, !rows.contains(where: \.isYou) else { return self }
        return DashboardRace(yourRank: nil, rows: rows + [.init(rank: 0, name: "You", value: 0, isYou: true)])
    }

    /// True when you are the only one on today's board.
    var justYou: Bool { rows.count == 1 && rows[0].isYou }

    /// The rows around you: `span` above and `span` below, more on one side when you are near
    /// the top or the bottom, so the window stays full. Without you, the top of the board.
    static func window(_ all: [Row], span: Int) -> [Row] {
        let size = span * 2 + 1
        guard let you = all.firstIndex(where: \.isYou) else { return Array(all.prefix(size)) }
        let end = min(all.count, max(you - span, 0) + size)
        return Array(all[max(0, end - size)..<end])
    }
}

/// The week's seven token buckets, shaped for the small chart and the streak dots.
enum DashboardWeek {
    /// Each value as a share of the largest, 0 to 1. All zeros (or nothing) gives all zeros.
    static func fractions(_ values: [Double]) -> [Double] {
        let peak = values.max() ?? 0
        guard peak > 0 else { return values.map { _ in 0 } }
        return values.map { min(1, max(0, $0 / peak)) }
    }

    static func fractions(_ values: [Int]) -> [Double] { fractions(values.map(Double.init)) }

    /// The daily average over the days shown, as a share of the busiest day; nil when the week
    /// is empty, so no line is drawn.
    static func averageFraction(_ values: [Int]) -> Double? {
        guard let peak = values.max(), peak > 0 else { return nil }
        let average = Double(values.reduce(0, +)) / Double(values.count)
        return average / Double(peak)
    }

    /// One dot per day: whether any tokens were used that day.
    static func activeDays(_ burn: SevenDayBurn?) -> [Bool] {
        (burn?.days ?? []).map { $0.tokens > 0 }
    }
}

/// Streak and personal bests.
struct DashboardPersonal: Equatable {
    var currentStreak: Int
    var longestStreak: Int
    var bestLines: Double
    var bestPRs: Double
    var bestCommits: Double
    var bestActiveSeconds: Double
}

/// Everything the boards gave back. A part that could not be read is nil or empty; the rest stands.
struct DashboardBoards: Equatable {
    var todayRanks: [DashboardRank] = []
    var race: DashboardRace?
    var weekRanks: [DashboardRank] = []
    var personal: DashboardPersonal?

    /// The rank to lead with: the best place on any of today's boards, falling back to the race
    /// when the today-ranks route had nothing.
    var best: DashboardRank? {
        let ranked = todayRanks.filter { $0.rank > 0 }
        if let best = ranked.min(by: { ($0.rank, -$0.percentile) < ($1.rank, -$1.percentile) }) { return best }
        guard let race, let rank = race.yourRank, let you = race.rows.first(where: \.isYou) else { return nil }
        let total = max(rank, race.rows.count)
        return DashboardRank(metric: "lines_net", value: you.value, rank: rank, totalUsers: total,
                             percentile: Double(total - rank) / Double(total))
    }
}

// MARK: - Decoding

/// The leaderboard responses, read loosely: Postgres numbers can arrive as strings, and a field
/// missing from an older backend should not cost the whole page.
enum DashboardDecode {
    static let raceRows = 5

    static func todayRanks(_ data: Data) throws -> [DashboardRank] {
        try JSONDecoder().decode(RanksResponse.self, from: data).ranks(percentScale: 100)
    }

    static func weekRanks(_ data: Data) throws -> [DashboardRank] {
        try JSONDecoder().decode(RanksResponse.self, from: data).ranks(percentScale: 1)
            .sorted { (DashboardRank.order.firstIndex(of: $0.metric) ?? 99) < (DashboardRank.order.firstIndex(of: $1.metric) ?? 99) }
    }

    static func race(_ data: Data) throws -> DashboardRace {
        let (all, yourRank) = try dailyRows(data)
        var rows = Array(all.prefix(raceRows))
        if let you = all.first(where: \.isYou), !rows.contains(where: \.isYou) { rows.append(you) }
        return DashboardRace(yourRank: yourRank, rows: rows)
    }

    /// The reactions on a board: GET /v1/social/kudos/leaderboard.
    static func reactions(_ data: Data) throws -> BoardReactions {
        let decoded = try JSONDecoder().decode(ReactionsResponse.self, from: data)
        return BoardReactions(counts: decoded.reactions ?? [:], mine: decoded.my_reactions ?? [:])
    }

    private struct ReactionsResponse: Decodable {
        let reactions: [String: [String: Int]]?
        let my_reactions: [String: String]?
    }

    /// How many people the popover's board shows above you, and below.
    static let nearYouSpan = 3

    /// Today's board cut to the people around you, for the popover.
    /// The board lists only people above zero today, so with nothing yet you are added at the
    /// bottom at 0: the board still shows where you stand and who to catch. Not when the
    /// backend gives you a rank past the rows it sent, as your figure is then not zero.
    static func nearYou(_ data: Data) throws -> DashboardRace {
        var (all, yourRank) = try dailyRows(data)
        if yourRank == nil, !all.contains(where: \.isYou) {
            let rank = (all.last?.rank ?? 0) + 1
            all.append(.init(rank: rank, name: "You", value: 0, isYou: true))
            yourRank = rank
        }
        return DashboardRace(yourRank: yourRank, rows: DashboardRace.window(all, span: nearYouSpan))
    }

    private static func dailyRows(_ data: Data) throws -> ([DashboardRace.Row], Int?) {
        let today = try JSONDecoder().decode(DailyResponse.self, from: data).today
        let all = (today?.entries ?? []).compactMap { entry -> DashboardRace.Row? in
            guard let rank = entry.rank?.int else { return nil }
            return .init(rank: rank, name: entry.name ?? "Someone", value: entry.value?.value ?? 0,
                         isYou: entry.is_you ?? false, userId: entry.user_id ?? "")
        }
        return (all, today?.your_rank?.int ?? all.first(where: \.isYou)?.rank)
    }

    static func personal(_ data: Data) throws -> DashboardPersonal {
        let decoded = try JSONDecoder().decode(PersonalResponse.self, from: data)
        let bests = decoded.personal_bests
        return DashboardPersonal(
            currentStreak: decoded.streak?.current?.int ?? 0,
            longestStreak: decoded.streak?.longest?.int ?? 0,
            bestLines: bests?.lines?.value?.value ?? 0,
            bestPRs: bests?.prs?.value?.value ?? 0,
            bestCommits: bests?.commits?.value?.value ?? 0,
            bestActiveSeconds: bests?.active_seconds?.value?.value ?? 0)
    }

    /// A number that may come as a number or a string.
    struct Loose: Decodable {
        let value: Double
        var int: Int { Int(value.rounded()) }

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let number = try? c.decode(Double.self) {
                value = number
            } else if let text = try? c.decode(String.self), let number = Double(text) {
                value = number
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a number")
            }
        }
    }

    private struct RanksResponse: Decodable {
        let metrics: [Metric]?

        struct Metric: Decodable {
            let metric: String?
            let value: Loose?
            let rank: Loose?
            let total_users: Loose?
            let percentile: Loose?
        }

        func ranks(percentScale: Double) -> [DashboardRank] {
            (metrics ?? []).compactMap { m in
                guard let metric = m.metric, let rank = m.rank?.int else { return nil }
                let percentile = min(1, max(0, (m.percentile?.value ?? 0) / percentScale))
                return DashboardRank(metric: metric, value: m.value?.value ?? 0, rank: rank,
                                     totalUsers: m.total_users?.int ?? 0, percentile: percentile)
            }
        }
    }

    private struct DailyResponse: Decodable {
        let today: Today?

        struct Today: Decodable {
            let your_rank: Loose?
            let entries: [Entry]?
        }

        struct Entry: Decodable {
            let rank: Loose?
            let name: String?
            let value: Loose?
            let is_you: Bool?
            let user_id: String?
        }
    }

    private struct PersonalResponse: Decodable {
        let streak: Streak?
        let personal_bests: Bests?

        struct Streak: Decodable {
            let current: Loose?
            let longest: Loose?
        }

        struct Bests: Decodable {
            let lines: Best?
            let prs: Best?
            let commits: Best?
            let active_seconds: Best?
        }

        struct Best: Decodable {
            let value: Loose?
        }
    }
}

// MARK: - Words

enum DashboardWords {
    /// What the boards say, as the scene's two lines.
    static func headline(_ state: DashboardState) -> (top: String, accent: String) {
        switch state {
        case .loading:
            return ("Checking the boards.", "One moment.")
        case .signedOut:
            return ("Race other builders.", "Sign in to join.")
        case .unavailable:
            return ("The boards are out of reach.", "Try again soon.")
        case .ready(let boards):
            guard let best = boards.best else { return ("No rank yet today.", "Ship something to get on the board.") }
            return ("#\(best.rank) in \(best.shortTitle).", standing(best))
        }
    }

    /// Under the Dashboard: where the full history is, or how far the first read of it has got.
    static func history(_ progress: Double?) -> String {
        guard let progress else { return "Your full history is on the web." }
        return "Reading your Claude Code history: \(Int((progress * 100).rounded()))%. Then it goes to the web."
    }

    /// The Dashboard's scene: today's lines on top, the streak under them.
    static func day(_ today: DashboardToday?, personal: DashboardPersonal?, state: DashboardState) -> (top: String, accent: String) {
        let top: String
        if let today, today.linesNet != 0 {
            top = "\(count(Double(today.linesNet))) \(abs(today.linesNet) == 1 ? "line" : "lines") today."
        } else if let today, today.tokens > 0 {
            top = "\(tokens(today.tokens)) tokens today."
        } else if today != nil {
            top = "A quiet day so far."
        } else {
            top = "Your day so far."
        }
        let accent: String
        if let streak = personal?.currentStreak, streak > 0 {
            accent = streak == 1 ? "Day one of a streak." : "Day \(streak) in a row."
        } else {
            switch state {
            case .loading: accent = "One moment."
            case .signedOut: accent = "Sign in for your streak."
            case .unavailable: accent = "Your streak is out of reach."
            case .ready: accent = "Ship today to start a streak."
            }
        }
        return (top, accent)
    }

    /// The line under the streak: how far to the record, or that this is it.
    static func streakNote(current: Int, longest: Int) -> String {
        if current <= 0 { return "Ship today to start one." }
        if current >= longest { return current == 1 ? "Day one. Come back tomorrow." : "Your longest streak yet." }
        let left = longest - current + 1
        return "\(left) more \(left == 1 ? "day" : "days") to beat your record."
    }

    /// Today as a share of the best day, 0 to 1; nil when there is no best day yet.
    static func shareOfBest(_ today: Double, best: Double) -> Double? {
        guard best > 0 else { return nil }
        return min(1, max(0, today / best))
    }

    /// "$0.10 per 1K tokens"; nil before any tokens.
    static func costPerThousand(_ today: DashboardToday) -> String? {
        guard let value = today.costPerThousandTokens else { return nil }
        // Two decimals read well down to a dime; below that the third digit is the one that moves.
        return String(format: value >= 0.1 ? "$%.2f per 1K tokens" : "$%.3f per 1K tokens", value)
    }

    /// The second line under a rank: first place, a top share, or how many are behind.
    static func standing(_ rank: DashboardRank) -> String {
        if rank.rank == 1 { return rank.totalUsers > 1 ? "First of \(rank.totalUsers) today." : "First today." }
        if rank.topPercent <= 50 { return "Top \(rank.topPercent)% today." }
        let behind = rank.totalUsers - rank.rank
        return behind > 0 ? "Ahead of \(behind) today." : "On the board today."
    }

    static func tokens(_ value: Int) -> String { SevenDayBurn.formatTokens(value) }

    static func cost(_ usd: Double) -> String {
        usd >= 100 ? String(format: "$%.0f", usd) : String(format: "$%.2f", usd)
    }

    /// "2 h 14 m", "38 m", "0 m".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes >= 60 { return "\(minutes / 60) h \(minutes % 60) m" }
        return "\(minutes) m"
    }

    /// Whole numbers with thousands separators; large ones shortened.
    static func count(_ value: Double) -> String {
        let whole = Int(value.rounded())
        if abs(whole) >= 100_000 { return SevenDayBurn.formatTokens(abs(whole)).withSign(whole < 0) }
        return whole.formatted(.number.grouping(.automatic))
    }

    /// "1h 28m", "38m": tighter, for the big figures where the units are drawn small.
    static func shortDuration(_ seconds: Double) -> String {
        duration(seconds).replacingOccurrences(of: " h", with: "h").replacingOccurrences(of: " m", with: "m")
    }

    /// A figure split into its number runs and its unit runs ("$", "K", "h ", "m"), so the units
    /// can be drawn smaller than the digits.
    static func figureRuns(_ value: String) -> [(text: String, isNumber: Bool)] {
        var runs: [(text: String, isNumber: Bool)] = []
        for character in value {
            let number = character.isNumber || ".,-\u{2212}\u{202F}".contains(character)
            if let last = runs.last, last.isNumber == number {
                runs[runs.count - 1].text.append(character)
            } else {
                runs.append((String(character), number))
            }
        }
        return runs
    }

    static func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
}

private extension String {
    func withSign(_ negative: Bool) -> String { negative ? "-" + self : self }
}

/// Where the boards stand: still loading, not signed in, out of reach, or read.
enum DashboardState: Equatable {
    case loading
    case signedOut
    case unavailable
    case ready(DashboardBoards)
}
