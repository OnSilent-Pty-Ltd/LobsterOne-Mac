import Foundation

/// Words and numbers the widgets share.
enum WidgetWords {
    /// "486", "36.8K": no thousands separators, which some readers take for a decimal point.
    static func count(_ value: Double) -> String {
        let n = Int(abs(value).rounded())
        if n < 10_000 { return "\(n)" }
        let (figure, unit) = n < 999_500 ? (Double(n) / 1000, "K") : (Double(n) / 1_000_000, "M")
        let text = String(format: figure >= 100 ? "%.0f" : "%.1f", figure)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
    }

    /// "1st", "2nd", "11th", "23rd".
    static func ordinal(_ n: Int) -> String {
        let suffix = switch (n % 100, n % 10) {
        case (11...13, _): "th"
        case (_, 1): "st"
        case (_, 2): "nd"
        case (_, 3): "rd"
        default: "th"
        }
        return "\(n)\(suffix)"
    }

    static func lines(_ value: Double) -> String { "\(count(value)) \(Int(abs(value).rounded()) == 1 ? "line" : "lines")" }

    /// "Maya, Tom and 5 others", from the first names and how many there are in all.
    static func names(_ first: [String], total: Int) -> String {
        let shown = total <= 3 ? Array(first.prefix(3)) : Array(first.prefix(2))
        let rest = total - shown.count
        if rest > 0 { return shown.isEmpty ? "\(rest) people" : shown.joined(separator: ", ") + " and \(rest) \(rest == 1 ? "other" : "others")" }
        guard shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
    }

    /// When a half-hour slot starts, on the reader's own clock format.
    static func time(slot: Double, on date: Date, calendar: Calendar = .current) -> String {
        let moment = calendar.startOfDay(for: date).addingTimeInterval(slot * 1800)
        return moment.formatted(date: .omitted, time: .shortened)
    }
}

/// A running total through the day, one point per half hour, starting where the drawing starts.
struct WidgetSeries: Equatable {
    /// (slots since midnight, total by then).
    var points: [(x: Double, y: Double)]

    static func == (a: WidgetSeries, b: WidgetSeries) -> Bool {
        a.points.count == b.points.count && zip(a.points, b.points).allSatisfy { $0.x == $1.x && $0.y == $1.y }
    }

    /// The slots added up. The last slot is still running, so it ends at `now`, not on the half hour.
    init(slots: [Double], now: Double) {
        var total = 0.0
        points = [(0, 0)]
        for (i, value) in slots.enumerated() {
            total += value
            points.append((min(Double(i + 1), max(now, Double(i) + 0.05)), total))
        }
    }

    var last: Double { points.last?.y ?? 0 }
    var end: Double { points.last?.x ?? 0 }

    /// From `start` on, with the total it had by then as the first point.
    func from(_ start: Double) -> WidgetSeries {
        var copy = self
        let before = points.last { $0.x <= start }
        copy.points = [(start, before?.y ?? 0)] + points.filter { $0.x > start }
        return copy
    }

    init(points: [(x: Double, y: Double)]) { self.points = points }

    /// The same day drawn with an easy hand. Work lands in bursts, so the true total is a staircase;
    /// this rounds the steps over about half an hour either side. It starts and ends on the true
    /// figures and a total that only rose still only rises, so who is ahead now is never changed.
    func smoothed(count: Int = 64) -> WidgetSeries {
        guard let first = points.first, let last = points.last, last.x > first.x, points.count > 2 else { return self }
        let span = last.x - first.x, step = span / Double(count - 1)
        let even = (0..<count).map { value(at: first.x + step * Double($0)) }
        let spread = min(1.3, max(0.45, span * 0.075))
        let soft = Self.soften(even, spread: spread / step, pinned: true)
        return WidgetSeries(points: soft.enumerated().map { (first.x + step * Double($0), $1) })
    }

    /// A Gaussian average, `spread` samples wide. Pinned, the ends keep their values: past them the
    /// line goes on turned about its end point, which also keeps a rising line rising.
    static func soften(_ values: [Double], spread: Double, pinned: Bool) -> [Double] {
        guard values.count > 2, spread > 0, let first = values.first, let last = values.last else { return values }
        let reach = Int((spread * 3).rounded(.up)), n = values.count
        let weights = (-reach...reach).map { exp(-pow(Double($0) / spread, 2) / 2) }
        let total = weights.reduce(0, +)
        func at(_ i: Int) -> Double {
            if i < 0 { let v = values[min(n - 1, -i)]; return pinned ? 2 * first - v : v }
            if i >= n { let v = values[max(0, 2 * (n - 1) - i)]; return pinned ? 2 * last - v : v }
            return values[i]
        }
        return values.indices.map { i in
            zip(weights, -reach...reach).reduce(0) { $0 + $1.0 * at(i + $1.1) } / total
        }
    }

    /// The total at `x`, straight between points.
    func value(at x: Double) -> Double {
        guard let after = points.firstIndex(where: { $0.x >= x }) else { return last }
        guard after > 0 else { return points[0].y }
        let (a, b) = (points[after - 1], points[after])
        return b.x > a.x ? a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) : b.y
    }
}

/// What the Chase says: who you are racing, how it stands, and the mood of the tile.
struct ChaseStory: Equatable {
    enum Mood: Equatable {
        /// Someone is ahead, or you are ahead of everyone.
        case chasing, clear
        /// It just happened: the tile turns orange, or ink.
        case tookPlace, lostPlace
        /// You have nothing today and someone else does.
        case notStarted
        /// Nobody has anything today, or you follow nobody.
        case quiet
    }

    var mood: Mood
    var figure: String
    var line: String
    /// The large tile's one-line headline.
    var headline: String
    var detail: String?
    var you: WidgetSnapshot.Race.Member?
    var rival: WidgetSnapshot.Race.Member?

    /// How long a change of places holds the tile.
    static let eventLasts: TimeInterval = 60 * 60

    init(_ race: WidgetSnapshot.Race, at date: Date) {
        guard let you = race.you, race.members.contains(where: { $0.total > 0 }) else {
            self.init(mood: .quiet, figure: "0", line: "lines so far", headline: "All quiet so far", you: race.you)
            return
        }
        let others = race.members.filter { !$0.person.isYou }

        // More lines removed than added is still a day begun.
        guard you.slots.contains(where: { $0 != 0 }) else {
            let first = others.first
            let name = first?.person.firstName ?? "Someone"
            self.init(mood: .notStarted, figure: "\(name)\u{2019}s out already", line: "\(WidgetWords.lines(first?.total ?? 0)) today",
                      headline: "\(name)\u{2019}s out already", you: you, rival: first)
            return
        }

        if let event = race.event, date.timeIntervalSince(event.at) < Self.eventLasts, date >= event.at.addingTimeInterval(-60),
           let other = others.first(where: { $0.person.id == event.personId }) {
            let name = other.person.firstName
            // Only while it still holds: places may have changed back since.
            if event.kind == .youPassed, you.rank < other.rank {
                self.init(mood: .tookPlace, figure: WidgetWords.ordinal(you.rank), line: "You passed \(name)",
                          headline: "You passed \(name)", detail: "\(WidgetWords.lines(you.total - other.total)) ahead", you: you, rival: other)
                return
            }
            if event.kind == .passedYou, other.rank < you.rank {
                self.init(mood: .lostPlace, figure: WidgetWords.ordinal(you.rank), line: "\(name) passed you",
                          headline: "\(name) passed you", detail: "\(WidgetWords.lines(other.total - you.total)) to take it back", you: you, rival: other)
                return
            }
        }

        if let ahead = others.last(where: { $0.rank < you.rank }) {
            let gap = max(0, ahead.total - you.total), name = ahead.person.firstName
            self.init(mood: .chasing, figure: gap < 1 ? "Level" : WidgetWords.count(gap), line: gap < 1 ? "with \(name)" : "behind \(name)",
                      headline: gap < 1 ? "Level with \(name)" : "\(WidgetWords.count(gap)) to catch \(name)",
                      detail: Self.trend(you: you, rival: ahead, at: date), you: you, rival: ahead)
        } else if let behind = others.first(where: { $0.total > 0 }) {
            let gap = max(0, you.total - behind.total), name = behind.person.firstName
            self.init(mood: .clear, figure: gap < 1 ? "Level" : WidgetWords.count(gap), line: gap < 1 ? "with \(name)" : "clear of \(name)",
                      headline: gap < 1 ? "Level with \(name)" : "\(WidgetWords.count(gap)) clear of \(name)",
                      detail: Self.trend(you: you, rival: behind, at: date), you: you, rival: behind)
        } else {
            self.init(mood: .clear, figure: WidgetWords.count(you.total), line: "First one out today",
                      headline: "First one out today", you: you)
        }
    }

    private init(mood: Mood, figure: String, line: String, headline: String, detail: String? = nil,
                 you: WidgetSnapshot.Race.Member? = nil, rival: WidgetSnapshot.Race.Member? = nil) {
        (self.mood, self.figure, self.line, self.headline, self.detail, self.you, self.rival) = (mood, figure, line, headline, detail, you, rival)
    }

    /// "Gained 60 since 14:00": how the gap moved over the last half hour or so. Nil when it barely did.
    static func trend(you: WidgetSnapshot.Race.Member, rival: WidgetSnapshot.Race.Member, at date: Date) -> String? {
        let count = min(you.slots.count, rival.slots.count)
        guard count >= 3 else { return nil }
        let recent = count - 2
        let gained = zip(you.slots, rival.slots).dropFirst(recent).reduce(0) { $0 + $1.0 - $1.1 }
        guard abs(gained) >= 10 else { return nil }
        return "\(gained > 0 ? "Gained" : "Lost") \(WidgetWords.count(gained)) since \(WidgetWords.time(slot: Double(recent), on: date))"
    }

    /// Who the large tile draws: the first five, or the first three with you and the person just ahead.
    static func field(_ race: WidgetSnapshot.Race) -> [WidgetSnapshot.Race.Member] {
        let running = race.members.filter { $0.total > 0 || $0.person.isYou }
        guard let you = running.firstIndex(where: \.person.isYou), you >= 5 else { return Array(running.prefix(5)) }
        return Array(running.prefix(3)) + Array(running[(you - 1)...you])
    }

    /// The last time you went past someone drawn and stayed past: who, and when in slots. Worked
    /// out on the lines as drawn, so the mark sits where they cross.
    static func lastPass(_ field: [(member: WidgetSnapshot.Race.Member, line: WidgetSeries)]) -> (name: String, slot: Double)? {
        guard let you = field.first(where: \.member.person.isYou) else { return nil }
        let mine = you.line.points
        return field.filter { !$0.member.person.isYou && $0.member.total < you.member.total }.compactMap { other -> (name: String, slot: Double)? in
            let theirs = other.line.points
            guard theirs.count == mine.count,
                  let i = mine.indices.dropLast().last(where: { mine[$0].y < theirs[$0].y && mine[$0 + 1].y >= theirs[$0 + 1].y }) else { return nil }
            let (before, after) = (theirs[i].y - mine[i].y, mine[i + 1].y - theirs[i + 1].y)
            let share = before + after > 0 ? before / (before + after) : 0
            return (other.member.person.firstName, mine[i].x + (mine[i + 1].x - mine[i].x) * share)
        }.max { $0.slot < $1.slot }
    }
}

extension WidgetSnapshot.Race {
    /// Who changed places with you between two reads of the same day. When several did, the one
    /// nearest to you now. With no change, the earlier event stands.
    static func event(from old: WidgetSnapshot.Race?, to new: WidgetSnapshot.Race, at date: Date) -> Event? {
        guard let old, old.day == new.day else { return nil }
        guard let was = old.you, let you = new.you, you.total > 0 else { return old.event }
        let changes = new.members.compactMap { other -> (Event, Int)? in
            guard !other.person.isYou, let before = old.members.first(where: { $0.person.id == other.person.id }),
                  // Someone who had not started was not passed, and did not lose a place.
                  before.total > 0, was.total > 0 else { return nil }
            let kind: Event.Kind
            if before.rank < was.rank, other.rank > you.rank { kind = .youPassed }
            else if before.rank > was.rank, other.rank < you.rank { kind = .passedYou }
            else { return nil }
            return (Event(kind: kind, personId: other.person.id, name: other.person.name, at: date), abs(other.rank - you.rank))
        }
        return changes.min { $0.1 < $1.1 }?.0 ?? old.event
    }
}

/// Where the session stands against the clock.
struct SessionStory: Equatable {
    var figure: String
    var line: String
    /// 0 to 1 of the five hours gone; nil without a reset time.
    var elapsed: Double?
    var used: Double
    var isHot: Bool

    static let length = SessionPace.Limit.session.window

    init(_ session: WidgetSnapshot.Session, at date: Date) {
        // Past its reset the old figure is wrong, and the new window has nothing in it yet.
        let over = session.resetsAt.map { $0 <= date } ?? false
        let percent = over ? 0 : min(100, max(0, session.percent))
        used = percent / 100
        elapsed = over ? 0 : session.resetsAt.map { min(1, max(0, 1 - $0.timeIntervalSince(date) / Self.length)) }
        figure = "\(session.isReal || over ? "" : "~")\(Int(percent.rounded()))%"
        isHot = percent >= 85
        // The same projection as the menu bar's, so the two never disagree.
        let warning = over ? nil : session.resetsAt.flatMap { SessionPace.warning(percent: percent, resetsAt: $0, now: date) }
        line = if over { "A fresh session" }
            else if percent >= 100 { "Used up" }
            else if let warning { "Capped in \(Self.duration(minutes: warning.minutesToCap))" }
            else if percent >= 85 { "Nearly used up" }
            else { "On pace" }
    }

    /// "52m", "2h 13m".
    static func duration(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
