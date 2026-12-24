import AppIntents
import SwiftUI
import WidgetKit

/// One widget, drawn from the snapshot: the same view on the desktop and in the render test.
struct WidgetTile: View {
    enum Size { case small, medium, large }

    let kind: WidgetKind
    let size: Size
    /// Nil before the app has written anything.
    let snapshot: WidgetSnapshot?
    let date: Date
    let faces: URL?
    /// Kudos left from the widget that the app has not sent yet.
    var kudosWaiting = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let look = WidgetLook(dark: scheme == .dark, flat: mode != .fullColor, mood: mood)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.look, look)
            .environment(\.faces, faces)
            .containerBackground(for: .widget) { look.ground }
    }

    /// The Chase changes its ground when places change.
    private var mood: WidgetLook.Mood {
        guard kind == .chase, let race = live?.race else { return .plain }
        return switch ChaseStory(race, at: date).mood {
        case .tookPlace: .orange
        case .lostPlace: .ink
        default: .plain
        }
    }

    private var live: WidgetSnapshot? { snapshot?.signedIn == true ? snapshot : nil }
    /// "yyyy-MM-dd" now: yesterday's race and day are over, and must not pass for today's.
    private var today: String { Self.day(date) }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot, !snapshot.signedIn {
            WidgetEmpty(title: "Sign in to join in", text: "Click to open LobsterOne")
        } else if snapshot == nil {
            // Nothing here says whether anyone is signed in, so this must not claim they aren't.
            WidgetEmpty(title: "Getting your crew", text: "Should take a few seconds. If not, open LobsterOne.")
        } else {
            switch kind {
            case .chase:
                if let race = live?.race, race.day == today, race.members.count > 1 {
                    ChaseTile(race: race, story: ChaseStory(race, at: date), size: size, date: date, coding: coding, asOf: asOf)
                } else if let race = live?.race, race.day == today, race.size <= 1 {
                    WidgetEmpty(title: "Nobody\u{2019}s out yet", text: "The race starts when someone you follow does.")
                } else { waiting("The Chase", "Today\u{2019}s race is on its way.") }
            case .codingNow:
                if let asOf {
                    WidgetEmpty(title: "Out of touch", text: "Last heard from LobsterOne \(asOf).")
                } else if let now = live?.now {
                    if now.people.isEmpty, let you = now.you {
                        JustYouTile(you: you)
                    } else if now.people.isEmpty {
                        WidgetEmpty(title: "All quiet", text: "Start coding and you\u{2019}ll be the first one out.")
                    } else { CodingNowTile(now: now, size: size) }
                } else { waiting("Coding now", "Looking for who\u{2019}s out there.") }
            case .kudos:
                if let kudos = live?.kudos { KudosTile(kudos: kudos, size: size) }
                else if live != nil { WidgetEmpty(title: "No kudos this week", text: "Give some. They tend to come back.") }
                else { waiting("Kudos", "Who cheered, and what for.") }
            case .moment:
                if let moment = live?.moment { MomentTile(moment: moment, waiting: kudosWaiting) }
                else if live != nil { WidgetEmpty(title: "Nothing new from your crew", text: "Follow more people and their moments show here.") }
                else { waiting("Moments", "What your crew just did.") }
            case .crewLog:
                if let log = live?.log, !log.members.isEmpty { CrewLogTile(log: log, coding: coding, isCurrent: log.days.last == today) }
                else { waiting("Crew log", "Your crew\u{2019}s week is on its way.") }
            case .day:
                if let day = live?.day, day.day == today { DayTile(day: day, kudos: live?.kudos, you: live?.race?.you?.person, size: size, date: date) }
                else { waiting("Your day", "It starts with your first session.") }
            case .session:
                if let session = live?.session { SessionTile(session: session, date: date, asOf: asOf) }
                else { waiting("Session", "No plan limits to show yet.") }
            }
        }
    }

    private func waiting(_ title: String, _ text: String) -> some View { WidgetEmpty(title: title, text: text) }

    /// Who is coding now, for the green dots.
    private var coding: Set<String> { asOf == nil ? Set((live?.now?.people ?? []).map(\.id)) : [] }

    /// "at 9:12 am" when the app has not been heard from for a while, else nil: old figures say so.
    private var asOf: String? {
        guard let live, !live.isFresh(at: date) else { return nil }
        return "at \(live.updatedAt.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - The Chase

struct ChaseTile: View {
    let race: WidgetSnapshot.Race
    let story: ChaseStory
    let size: WidgetTile.Size
    let date: Date
    let coding: Set<String>
    /// Set when the figures are old: when they are from.
    var asOf: String?
    @Environment(\.look) private var look

    /// Half hours since midnight.
    private var now: Double { date.timeIntervalSince(Calendar.current.startOfDay(for: date)) / 1800 }

    var body: some View {
        Group {
            if story.mood == .notStarted, size != .large, let first = story.rival { notStarted(first) }
            else {
                switch size {
                case .small: duel(wide: false)
                case .medium: duel(wide: true)
                case .large: field
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        let places = race.members.prefix(5).map { "\(WidgetWords.ordinal($0.rank)), \($0.person.isYou ? "you" : $0.person.firstName), \(WidgetWords.lines($0.total))" }
        return ([story.headline, asOf.map { "As it stood \($0)" } ?? story.detail].compactMap { $0 } + (size == .large ? places : [])).joined(separator: ". ")
    }

    private func series(_ member: WidgetSnapshot.Race.Member) -> WidgetSeries { WidgetSeries(slots: member.slots, now: now) }

    /// Where the drawing starts: just before the first of them did anything.
    private func start(_ members: [WidgetSnapshot.Race.Member]) -> Double {
        let first = members.compactMap { $0.slots.firstIndex { $0 != 0 } }.min() ?? 0
        return max(0, Double(first) - 0.5)
    }

    // MARK: You and one other

    private func duel(wide: Bool) -> some View {
        GeometryReader { geo in
            let (w, h) = (geo.size.width, geo.size.height)
            let pair = [story.you, story.rival].compactMap { $0 }
            // The small tile shows the last stretch, close up; the medium one the whole day.
            let from = wide ? start(pair) : max(start(pair), now - 6)
            let all = pair.map { series($0).from(from).smoothed() }
            let low = min(all.flatMap(\.points).map(\.y).min() ?? 0, wide ? 0 : .infinity)
            let high = max(all.flatMap(\.points).map(\.y).max() ?? 1, low + 1)
            let right = wide ? w - 76 : w - 28
            let bottom = h - (wide ? 8 : 14)
            let end = max(all.map(\.end).max() ?? 1, from + 0.5)
            // An early lead would run through the words, so the whole chart sits lower when it has to.
            let underWords = from + (end - from) * Double((Self.wordsWidth + 4) / (right + 4))
            let early = all.flatMap(\.points).filter { $0.x <= underWords }.map { ($0.y - low) / (high - low) }.max() ?? 0
            let top = wide ? Self.top(clearing: early, bottom: bottom, words: 100) : h * 0.54
            let place = { (x: Double, y: Double) -> CGPoint in
                let (along, up) = (CGFloat((x - from) / (end - from)), CGFloat((y - low) / (high - low)))
                return CGPoint(x: (right + 4) * along - 4, y: bottom - (bottom - top) * up)
            }
            let lines = all.map { $0.points.map { place($0.x, $0.y) } }

            ZStack(alignment: .topLeading) {
                if lines.count > 1 { WidgetLine(points: lines[1]) }
                if let mine = lines.first {
                    WidgetArea(points: mine, floor: h + 4)
                    WidgetLine(points: mine, isYou: true)
                }
                faces(pair, lines, size: wide ? 38 : 36, back: 36, wide: wide)
                if wide {
                    ForEach(Array(tips(pair, lines, height: h).enumerated()), id: \.offset) { _, tip in
                        Text(WidgetWords.count(tip.member.total))
                            .font(BrandFonts.sans(14, weight: .bold)).tracking(-0.3)
                            .foregroundStyle(tip.member.person.isYou ? look.youText : look.secondary)
                            .fixedSize()
                            .position(x: right + 27 + 24, y: tip.y)
                    }
                }
                WidgetHead(figure: story.figure, line: wide && story.mood == .chasing && story.figure != "Level" ? "lines \(story.line)" : story.line,
                           detail: asOf.map { "As it stood \($0)" } ?? (wide ? story.detail : nil))
                    .padding(.leading, 15).padding(.trailing, wide ? 110 : 10).padding(.top, 11)
            }
        }
    }

    /// How far across the medium tile its words reach.
    private static let wordsWidth: CGFloat = 150

    /// Where the chart's highest figure goes, so that one `share` of the way up stays below the words.
    static func top(clearing share: Double, bottom: CGFloat, words: CGFloat) -> CGFloat {
        guard share > 0 else { return 36 }
        return min(words, max(36, bottom - (bottom - words) / CGFloat(share)))
    }

    /// The two faces on their lines. Whoever trails rides a little way back on their own line, so
    /// the chaser chases and neither covers the other.
    @ViewBuilder
    private func faces(_ pair: [WidgetSnapshot.Race.Member], _ lines: [[CGPoint]], size: CGFloat, back: CGFloat, wide: Bool) -> some View {
        if let you = pair.first, let mine = lines.first, let myTip = mine.last {
            if pair.count > 1, let theirTip = lines[1].last {
                let ahead = you.rank < pair[1].rank
                let close = abs(myTip.y - theirTip.y) < size + 4
                let me = ahead || !close ? myTip : Self.along(mine, back: back)
                let them = !ahead || !close ? theirTip : Self.along(lines[1], back: back)
                if (wide && close && !ahead) { Circle().fill(look.you).frame(width: 8, height: 8).position(myTip) }
                WidgetFace(person: pair[1].person, size: size, live: coding.contains(pair[1].person.id)).position(them).zIndex(ahead ? 1 : 2)
                WidgetFace(person: you.person, size: size).position(me).zIndex(ahead ? 2 : 1)
            } else {
                WidgetFace(person: you.person, size: size).position(myTip)
            }
        }
    }

    /// The point `back` before a line's end.
    static func along(_ line: [CGPoint], back: CGFloat) -> CGPoint {
        guard let last = line.last else { return .zero }
        let x = last.x - back
        guard let i = line.lastIndex(where: { $0.x <= x }), i + 1 < line.count else { return line.first ?? last }
        let (a, b) = (line[i], line[i + 1])
        return CGPoint(x: x, y: b.x > a.x ? a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) : b.y)
    }

    /// The figures beside the tips, kept apart so close ones can both be read.
    private func tips(_ pair: [WidgetSnapshot.Race.Member], _ lines: [[CGPoint]], height: CGFloat) -> [(member: WidgetSnapshot.Race.Member, y: CGFloat)] {
        let sorted = zip(pair, lines).map { ($0, $1.last?.y ?? 0) }.sorted { $0.0.rank < $1.0.rank }
        let ys = Self.spread(sorted.map(\.1), gap: 18, in: 20...(height - 14))
        return zip(sorted, ys).map { ($0.0, $1) }
    }

    /// Pushes heights apart to at least `gap`, inside the bounds, in the order given (top first).
    static func spread(_ ys: [CGFloat], gap: CGFloat, in bounds: ClosedRange<CGFloat>) -> [CGFloat] {
        var out = ys
        for i in out.indices { out[i] = max(out[i], i == 0 ? bounds.lowerBound : out[i - 1] + gap) }
        for i in out.indices.reversed() { out[i] = min(out[i], i == out.count - 1 ? bounds.upperBound : out[i + 1] - gap) }
        return out
    }

    /// When someone has just passed you, the others stand back so the two of you stand out.
    private func quiet(_ member: WidgetSnapshot.Race.Member) -> Bool {
        story.mood == .lostPlace && !member.person.isYou && member.person.id != story.rival?.person.id
    }

    // MARK: Before you start

    private func notStarted(_ first: WidgetSnapshot.Race.Member) -> some View {
        ZStack(alignment: .bottomLeading) {
            VStack {
                WidgetHead(figure: story.figure, line: story.line, size: 23)
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            HStack(spacing: 14) {
                ForEach(size == .small ? [first] : race.members.filter { $0.total > 0 && !$0.person.isYou }.prefix(4).map { $0 }, id: \.person.id) {
                    WidgetFace(person: $0.person, size: size == .small ? 58 : 50, live: coding.contains($0.person.id))
                }
                WidgetSeat(size: size == .small ? 58 : 50)
            }
            .padding(.leading, 3).padding(.bottom, 16)
        }
        .padding(.horizontal, 15)
    }

    // MARK: Everyone

    private var field: some View {
        GeometryReader { geo in
            let (w, h) = (geo.size.width, geo.size.height)
            let members = ChaseStory.field(race)
            let from = start(members)
            let all = members.map { series($0).from(from).smoothed() }
            let low = min(0, all.flatMap(\.points).map(\.y).min() ?? 0)
            let high = max(all.flatMap(\.points).map(\.y).max() ?? 1, low + 1)
            let end = max(all.map(\.end).max() ?? 1, from + 0.5)
            let (top, base) = (CGFloat(104), h - 24)
            let faceX = w - 108, right = faceX - 26
            let place = { (x: Double, y: Double) -> CGPoint in
                let (along, up) = (CGFloat((x - from) / (end - from)), CGFloat((y - low) / (high - low)))
                return CGPoint(x: (right + 4) * along - 4, y: base - 6 - (base - 6 - top) * up)
            }
            let lines = all.map { $0.points.map { place($0.x, $0.y) } }
            let ys = Self.spread(lines.map { $0.last?.y ?? base }, gap: 39, in: top...(base - 22))

            ZStack(alignment: .topLeading) {
                ForEach(Array(members.enumerated()), id: \.element.person.id) { i, member in
                    let isYou = member.person.isYou
                    if isYou { WidgetArea(points: lines[i], floor: base) }
                    // A lead from the line's end to its face, which may have moved to make room.
                    Path { $0.move(to: lines[i].last ?? .zero); $0.addLine(to: CGPoint(x: faceX, y: ys[i])) }
                        .stroke(isYou ? look.you : look.other, style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                        .opacity(quiet(member) ? 0.45 : 1)
                    WidgetLine(points: lines[i], isYou: isYou).opacity(quiet(member) ? 0.45 : 1).zIndex(isYou ? 2 : 1)
                }
                Rectangle().fill(look.rule).frame(width: w, height: 1).position(x: w / 2, y: base)
                pass(Array(zip(members, all)), lines, from: from, place: place).zIndex(3)
                ForEach(Array(members.enumerated()), id: \.element.person.id) { i, member in
                    WidgetFace(person: member.person, size: 36, live: coding.contains(member.person.id))
                        .position(x: faceX, y: ys[i]).zIndex(member.person.isYou ? 5 : 4)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(member.person.isYou ? "You" : member.person.firstName)
                            .font(BrandFonts.sans(13.5, weight: .bold)).tracking(-0.2)
                            .foregroundStyle(member.person.isYou ? look.youText : look.text)
                        Text((member.total < 0 ? "\u{2212}" : "") + WidgetWords.count(member.total))
                            .font(BrandFonts.sans(12.5, weight: .medium))
                            .foregroundStyle(member.person.isYou ? look.youText : look.secondary)
                    }
                    .lineLimit(1)
                    .frame(width: 74, alignment: .leading)
                    .position(x: faceX + 26 + 37, y: ys[i])
                }
                Text(WidgetWords.time(slot: from.rounded(.up), on: date)).position(x: 38, y: h - 11)
                Text("Now").position(x: right, y: h - 11)
                WidgetHead(figure: story.headline, line: asOf.map { "Lines today, as it stood \($0)" } ?? "Lines today, people you follow", size: 25)
                    .padding(.horizontal, 16).padding(.top, 13)
            }
            .font(BrandFonts.sans(11, weight: .medium))
            .foregroundStyle(look.secondary)
        }
    }

    @ViewBuilder
    private func pass(_ field: [(WidgetSnapshot.Race.Member, WidgetSeries)], _ lines: [[CGPoint]], from: Double, place: (Double, Double) -> CGPoint) -> some View {
        if let mine = field.first(where: \.0.person.isYou)?.1,
           let last = ChaseStory.lastPass(field.map { (member: $0.0, line: $0.1) }), last.slot > from, last.slot < now - 0.5 {
            let dot = place(last.slot, mine.value(at: last.slot))
            Circle().fill(look.ground).frame(width: 9, height: 9)
                .background(Circle().fill(look.you).padding(-2.5))
                .position(dot)
            // Up and to the left of the crossing, above every line there. With no such room, the dot says it alone.
            let x = max(16 + 65, min(dot.x - 76, 200))
            let near: [CGPoint] = lines.joined().filter { (point: CGPoint) -> Bool in point.x < x + 40 }
            let highest: CGFloat = near.map(\.y).min() ?? dot.y
            let y = min(dot.y - 40, highest - 24)
            if y >= 86 {
                VStack(alignment: .leading, spacing: 0) {
                    Text("You passed \(last.name)").foregroundStyle(look.text)
                    Text("at \(WidgetWords.time(slot: last.slot, on: date))").fontWeight(.bold).foregroundStyle(look.youText)
                }
                .font(BrandFonts.sans(11.5, weight: .semibold))
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
                .position(x: x, y: y)
            }
        }
    }
}

/// The empty seat: a dashed ring where your face goes.
struct WidgetSeat: View {
    var size: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        Circle()
            .strokeBorder(look.you, style: StrokeStyle(lineWidth: 2.5, dash: [5, 4]))
            .frame(width: size, height: size)
            .overlay(Text("You?").font(BrandFonts.sans(12.5, weight: .bold)).foregroundStyle(look.youText))
            .widgetAccentable()
    }
}

// MARK: - Coding now

struct CodingNowTile: View {
    let now: WidgetSnapshot.Now
    let size: WidgetTile.Size
    @Environment(\.look) private var look

    var body: some View {
        Group { size == .small ? AnyView(small) : AnyView(medium) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) coding now: \(WidgetWords.names((now.you == nil ? [] : ["you"]) + now.people.map(\.firstName), total: count))")
    }

    /// Everyone coding, you included when you are.
    private var count: Int { now.total + (now.you == nil ? 0 : 1) }

    private var small: some View {
        VStack(spacing: 0) {
            let shown = Array((now.people.prefix(now.you == nil ? 4 : 3) + [now.you].compactMap { $0 }))
            Group {
                if shown.count == 4 {
                    VStack(spacing: 2) {
                        HStack(spacing: 2) { WidgetPhoto(person: shown[0]); WidgetPhoto(person: shown[1]) }
                        HStack(spacing: 2) { WidgetPhoto(person: shown[2]); WidgetPhoto(person: shown[3]) }
                    }
                } else {
                    HStack(spacing: 2) { ForEach(shown, id: \.id) { WidgetPhoto(person: $0) } }
                }
            }
            HStack(spacing: 7) {
                Circle().fill(look.live).frame(width: 9, height: 9)
                Text(count == 1 ? "\(now.people[0].firstName) is coding" : "\(count) coding now")
                    .font(BrandFonts.sans(13, weight: .bold))
                    .foregroundStyle(look.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 37)
        }
    }

    private var medium: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(now.people.prefix(4), id: \.id) { person in
                    WidgetPhoto(person: person)
                        .overlay(alignment: .bottom) {
                            Text(person.firstName)
                                .font(BrandFonts.sans(12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 4).padding(.top, 24).padding(.bottom, 11)
                                .frame(maxWidth: .infinity)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.62)], startPoint: .top, endPoint: .bottom))
                        }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("\(count)").font(BrandFonts.sans(36, weight: .heavy)).tracking(-1.4)
                    Circle().fill(look.live).frame(width: 9, height: 9)
                }
                Text("coding now").font(BrandFonts.sans(13, weight: .semibold)).fixedSize()
                Spacer(minLength: 0)
                if let you = now.you { WidgetFace(person: you, size: 54, live: true).padding(2) } else { WidgetSeat(size: 58) }
            }
            .foregroundStyle(look.text)
            .padding(.top, 9).padding(.bottom, 16)
            .frame(width: 100)
        }
    }
}

/// Nobody else is at it, but you are.
struct JustYouTile: View {
    let you: WidgetSnapshot.Person
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetFace(person: you, size: 54, live: true).padding(.leading, 4).padding(.top, 5)
            Spacer(minLength: 0)
            Text("Just you out there")
                .font(BrandFonts.sans(19, weight: .heavy)).tracking(-0.5)
                .lineLimit(2).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            Text("Nobody else is coding.")
                .font(BrandFonts.sans(12.5, weight: .medium)).foregroundStyle(look.secondary)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(look.text)
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Kudos

struct KudosTile: View {
    let kudos: WidgetSnapshot.Kudos
    let size: WidgetTile.Size

    /// Centres (from the cluster's own corner) and sizes, biggest first.
    private static let small: [(x: CGFloat, y: CGFloat, d: CGFloat)] = [(82, 129, 52), (35, 113, 40), (128, 113, 40)]
    private static let medium: [(x: CGFloat, y: CGFloat, d: CGFloat)] =
        [(208, 68, 68), (254, 118, 56), (268, 52, 52), (160, 108, 46), (310, 93, 38), (206, 134, 34), (315, 41, 30)]

    var body: some View {
        GeometryReader { geo in
            let spots = size == .small ? Self.small : Self.medium
            let scale = CGPoint(x: geo.size.width / (size == .small ? 164 : 344), y: geo.size.height / 164)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(kudos.people, spots).enumerated()), id: \.offset) { i, item in
                    WidgetFace(person: item.0.person, size: item.1.d, emoji: item.0.emoji)
                        .position(x: item.1.x * scale.x, y: item.1.y * scale.y)
                        .zIndex(i == 0 ? 0.5 : Double(i))
                }
                VStack(alignment: .leading) {
                    WidgetHead(figure: "\(WidgetWords.count(Double(kudos.total))) kudos", line: kudos.reason)
                        .frame(width: size == .small ? nil : 136 * scale.x)
                    Spacer(minLength: 0)
                    if size == .medium { from }
                }
                .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 14)
                .zIndex(10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kudos.total) kudos. \(kudos.reason). From \(names)")
    }

    private var names: String { WidgetWords.names(kudos.people.map(\.person.firstName), total: kudos.total) }
    private var from: some View { WidgetFrom(text: names) }
}

private struct WidgetFrom: View {
    let text: String
    @Environment(\.look) private var look

    var body: some View {
        Text(text).font(BrandFonts.sans(12, weight: .medium)).foregroundStyle(look.secondary)
            .lineLimit(2).frame(width: 130, alignment: .leading)
    }
}

// MARK: - Moments

struct MomentTile: View {
    let moment: WidgetSnapshot.Moment
    let waiting: Bool
    @Environment(\.look) private var look

    private var given: Bool { moment.hasKudos || waiting }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                WidgetPhoto(person: moment.person)
                    .frame(width: geo.size.height)
                    .overlay(alignment: .bottomTrailing) {
                        if let medal = moment.medal { WidgetMedal(text: medal).offset(x: 24, y: -10) }
                    }
                    .zIndex(1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(moment.person.firstName).font(BrandFonts.sans(13, weight: .semibold))
                    Text(moment.title)
                        .font(BrandFonts.sans(21, weight: .heavy)).tracking(-0.7)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text(count).font(BrandFonts.sans(12, weight: .medium)).foregroundStyle(look.secondary).lineLimit(1)
                    button
                }
                .foregroundStyle(look.text)
                .padding(.leading, moment.medal == nil ? 16 : 30).padding(.trailing, 10).padding(.top, 14).padding(.bottom, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Kudos you have just given are not in the app's count until it has sent them.
    private var others: Int { moment.hasKudos ? max(0, moment.kudos - 1) : moment.kudos }

    private var count: String {
        if given { return others == 0 ? "You were first" : "You and \(others) \(others == 1 ? "other" : "others")" }
        return moment.kudos == 0 ? "Be the first" : "\(moment.kudos) kudos so far"
    }

    @ViewBuilder
    private var button: some View {
        if given {
            label("\u{1F44F} Kudos sent", fill: look.you.opacity(0.13), text: look.youText)
        } else {
            Button(intent: GiveKudosIntent(post: moment.id)) {
                label("\u{1F44F} Give kudos", fill: look.you, text: look.onYou)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Give \(moment.person.firstName) kudos")
        }
    }

    private func label(_ title: String, fill: Color, text: Color) -> some View {
        Text(title)
            .font(BrandFonts.sans(13, weight: .bold))
            .foregroundStyle(text)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(height: 31)
            .background(fill, in: Capsule())
    }
}

/// A round medal for a rank or a level, lying across the photo's edge.
struct WidgetMedal: View {
    let text: String
    @Environment(\.look) private var look

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(text.count > 3 ? 13 : 17, weight: .heavy)).tracking(-0.5)
            .multilineTextAlignment(.center)
            .foregroundStyle(look.onYou)
            .frame(width: 48, height: 48)
            .background(Circle().fill(look.you))
            .overlay(Circle().strokeBorder(look.onYou.opacity(0.55), lineWidth: 1.5).padding(3))
            .background(Circle().fill(look.ring).padding(-3))
            .accessibilityHidden(true)
    }
}

// MARK: - Crew log

struct CrewLogTile: View {
    let log: WidgetSnapshot.Log
    let coding: Set<String>
    /// False when the last column is no longer today.
    var isCurrent = true
    @Environment(\.look) private var look

    var body: some View {
        GeometryReader { geo in
            let (w, h) = (geo.size.width, geo.size.height)
            let left: CGFloat = 66, right = w - 54
            let step = (right - left) / CGFloat(max(1, log.days.count))
            let rows = CGFloat(max(4, log.members.count))
            let rowStep = (h - 98) / rows
            let peak = max(1, log.members.flatMap(\.lines).max() ?? 1)
            let x = { (i: Int) in left + step * (CGFloat(i) + 0.5) }
            let y = { (r: Int) in 96 + rowStep * (CGFloat(r) + 0.5) }

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10).fill(isCurrent ? look.band : .clear)
                    .frame(width: step, height: h - 72 - 12)
                    .position(x: x(log.days.count - 1), y: 72 + (h - 84) / 2)
                ForEach(Array(log.days.enumerated()), id: \.offset) { i, day in
                    Text(Self.initial(day)).foregroundStyle(isCurrent && i == log.days.count - 1 ? look.youText : look.secondary).position(x: x(i), y: 85)
                }
                Text("Streak").fixedSize().position(x: w - 30, y: 85)
                ForEach(Array(log.members.enumerated()), id: \.element.person.id) { r, member in
                    let isYou = member.person.isYou
                    WidgetFace(person: member.person, size: 34, live: coding.contains(member.person.id)).position(x: 35, y: y(r))
                    ForEach(Array(member.lines.enumerated()), id: \.offset) { i, lines in
                        // By area, so twice the lines looks like twice as much.
                        let d = lines > 0 ? max(5, sqrt(lines / peak) * min(step, rowStep) * 0.96) : 4
                        Circle().fill(isYou && lines > 0 ? look.you : look.dot).opacity(lines > 0 ? 1 : 0.6)
                            .frame(width: d, height: d).position(x: x(i), y: y(r))
                    }
                    Text("\(member.streak)")
                        .font(BrandFonts.sans(16, weight: .heavy)).tracking(-0.4)
                        .foregroundStyle(isYou ? look.youText : look.text)
                        .fixedSize()
                        .frame(width: 40, alignment: .leading)
                        .position(x: w - 28, y: y(r))
                }
                WidgetHead(figure: "\(WidgetWords.count(total)) lines, together", line: isCurrent ? "Your crew, last seven days" : "Your crew, when last heard from", size: 25)
                    .padding(.horizontal, 16).padding(.top, 13)
            }
            .font(BrandFonts.sans(11, weight: .medium))
            .foregroundStyle(look.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var total: Double { log.members.flatMap(\.lines).reduce(0, +) }

    private var spoken: String {
        "\(WidgetWords.lines(total)) together in the last seven days. " + log.members.map {
            "\($0.person.isYou ? "You" : $0.person.firstName): \(WidgetWords.lines($0.lines.reduce(0, +))), streak \($0.streak)"
        }.joined(separator: ". ")
    }

    /// "2026-12-24" → "T". Read as a plain date, so no time zone can move it a day.
    static func initial(_ day: String) -> String {
        guard let date = try? Date(day, strategy: .iso8601.year().month().day()) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = .current
        return calendar.veryShortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }
}

// MARK: - Your day

struct DayTile: View {
    let day: WidgetSnapshot.Day
    let kudos: WidgetSnapshot.Kudos?
    let you: WidgetSnapshot.Person?
    let size: WidgetTile.Size
    let date: Date
    @Environment(\.look) private var look

    var body: some View {
        GeometryReader { geo in
            let (w, h) = (geo.size.width, geo.size.height)
            let line = Self.route(day.slots, width: w - 26, top: h * (size == .small ? 0.52 : 0.55), bottom: h - 8)
            ZStack(alignment: .topLeading) {
                WidgetArea(points: line, floor: h + 4)
                WidgetLine(points: line, isYou: true)
                if let tip = line.last, line.count > 1 {
                    Circle().fill(look.you).frame(width: 10, height: 10)
                        .background(Circle().fill(look.ring).padding(-2.5))
                        .position(tip)
                }
                if size == .small {
                    WidgetHead(figure: figure, line: "\(day.lines == 1 ? "line" : "lines"), \(prs)")
                        .padding(.leading, 15).padding(.trailing, you == nil ? 10 : 46).padding(.top, 11)
                    if let you { WidgetFace(person: Self.plain(you), size: 28).position(x: w - 27, y: 28) }
                } else {
                    HStack(alignment: .top, spacing: 24) {
                        stat(figure, day.lines == 1 ? "Line" : "Lines")
                        stat("\(day.prs)", day.prs == 1 ? "PR" : "PRs")
                        stat(SessionStory.duration(minutes: Int(day.activeSeconds / 60)), "Active")
                        Spacer(minLength: 0)
                        if let kudos { cheers(kudos) }
                    }
                    .padding(.horizontal, 16).padding(.top, 11)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your day so far: \(figure) \(day.lines == 1 ? "line" : "lines"), \(prs), \(SessionStory.duration(minutes: Int(day.activeSeconds / 60))) active")
    }

    private var figure: String { (day.lines < 0 ? "\u{2212}" : "") + WidgetWords.count(Double(day.lines)) }
    private var prs: String { "\(day.prs) \(day.prs == 1 ? "PR" : "PRs")" }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(BrandFonts.sans(27, weight: .heavy)).tracking(-1).contentTransition(.numericText())
            Text(label).font(BrandFonts.sans(13, weight: .semibold))
        }
        .foregroundStyle(look.text)
        .lineLimit(1)
        .fixedSize()
    }

    private func cheers(_ kudos: WidgetSnapshot.Kudos) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: -7) {
                ForEach(Array(kudos.people.prefix(3).enumerated()), id: \.offset) { i, cheer in
                    WidgetFace(person: cheer.person, size: 24).zIndex(Double(3 - i))
                }
            }
            Text("\(kudos.total) kudos").font(BrandFonts.sans(12, weight: .medium)).foregroundStyle(look.secondary).fixedSize()
        }
        .padding(.top, 3)
    }

    /// Your own small photo in the corner needs no orange ring: the whole tile is you.
    private static func plain(_ you: WidgetSnapshot.Person) -> WidgetSnapshot.Person {
        var copy = you
        copy.isYou = false
        return copy
    }

    /// The day's hours as a route: each half hour a height, from the first one that had anything,
    /// smoothed over its neighbours so single bursts read as hills and not needles.
    static func route(_ slots: [Double], width: CGFloat, top: CGFloat, bottom: CGFloat) -> [CGPoint] {
        guard let first = slots.firstIndex(where: { $0 > 0 }) else { return [CGPoint(x: -4, y: bottom), CGPoint(x: width, y: bottom)] }
        let used = [0] + Array(slots[first...])
        // Several points to each half hour, so the hills are round and not joined at corners.
        let fine = 6
        let between = (0...(used.count - 1) * fine).map { i -> Double in
            let (at, part) = (i / fine, Double(i % fine) / Double(fine))
            return at + 1 < used.count ? used[at] + (used[at + 1] - used[at]) * part : used[at]
        }
        let smooth = WidgetSeries.soften(between, spread: Double(fine) * 0.75, pinned: false)
        let peak = max(1, smooth.max() ?? 1)
        let step = (width + 4) / CGFloat(max(1, smooth.count - 1))
        return smooth.enumerated().map { i, height in
            let up = CGFloat(height / peak)
            return CGPoint(x: step * CGFloat(i) - 4, y: bottom - (bottom - top) * up)
        }
    }
}

// MARK: - Session

struct SessionTile: View {
    let session: WidgetSnapshot.Session
    let date: Date
    var asOf: String?
    @Environment(\.look) private var look

    var body: some View {
        let story = SessionStory(session, at: date)
        GeometryReader { geo in
            let (w, h) = (geo.size.width, geo.size.height)
            let base = h - 4, top = h * 0.42
            let tip = CGPoint(x: w * CGFloat(story.elapsed ?? 0.5), y: base - (base - top) * CGFloat(story.used))
            ZStack(alignment: .topLeading) {
                // The even pace: used up exactly at the reset.
                Path { $0.move(to: CGPoint(x: 0, y: base)); $0.addLine(to: CGPoint(x: w, y: top)) }
                    .stroke(look.other, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 6]))
                if story.elapsed != nil {
                    let line = [CGPoint(x: 0, y: base), tip]
                    WidgetArea(points: line, floor: h + 4)
                    WidgetLine(points: line, isYou: true)
                }
                Circle().fill(look.you).frame(width: 12, height: 12)
                    .background(Circle().fill(look.ring).padding(-2.5))
                    .position(x: min(max(tip.x, 10), w - 10), y: min(tip.y, h - 10))
                WidgetHead(figure: story.figure, line: asOf.map { "As it stood \($0)" } ?? story.line)
                    .padding(.leading, 15).padding(.trailing, 10).padding(.top, 11)
                if let reset = session.resetsAt, reset > date {
                    // Clear of the line: under it late in the session, beside it early.
                    VStack(alignment: tip.x > w * 0.6 ? .leading : .trailing, spacing: 0) {
                        Text("Resets")
                        Text(reset, style: .time)
                    }
                    .font(BrandFonts.sans(12, weight: .medium))
                    .foregroundStyle(look.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .frame(width: w, height: h, alignment: .bottomTrailing)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(story.figure) of this session used. \(story.line)")
    }
}
