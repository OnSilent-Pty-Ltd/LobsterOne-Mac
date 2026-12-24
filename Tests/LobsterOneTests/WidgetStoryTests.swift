import XCTest
@testable import LobsterOne

final class WidgetStoryTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 10))!

    private func race(_ people: [(String, [Double])], you: String = "Me", event: WidgetSnapshot.Race.Event? = nil, day: String = "2026-12-24") -> WidgetSnapshot.Race {
        let sorted = people.map { ($0.0, $0.1, $0.1.reduce(0, +)) }.sorted { $0.2 > $1.2 }
        return .init(day: day, size: people.count, members: sorted.enumerated().map { i, p in
            .init(person: .init(id: p.0, name: "\(p.0) Surname", isYou: p.0 == you), rank: i + 1, total: p.2, slots: p.1)
        }, event: event)
    }

    func testChasesWhoeverIsJustAhead() {
        let story = ChaseStory(race([("Maya", [900]), ("Tom", [500]), ("Me", [300]), ("Lena", [10])]), at: now)
        XCTAssertEqual(story.mood, .chasing)
        XCTAssertEqual([story.figure, story.line, story.headline], ["200", "behind Tom", "200 to catch Tom"])
    }

    func testInFrontItLooksBack() {
        let story = ChaseStory(race([("Me", [900]), ("Tom", [500])]), at: now)
        XCTAssertEqual(story.mood, .clear)
        XCTAssertEqual([story.figure, story.line], ["400", "clear of Tom"])
    }

    func testAloneOutThere() {
        XCTAssertEqual(ChaseStory(race([("Me", [9]), ("Tom", [0])]), at: now).line, "First one out today")
        XCTAssertEqual(ChaseStory(race([("Me", [0]), ("Tom", [0])]), at: now).mood, .quiet)
        XCTAssertEqual(ChaseStory(race([]), at: now).mood, .quiet)
    }

    func testBeforeYouStart() {
        let story = ChaseStory(race([("Maya", [320]), ("Me", [0])]), at: now)
        XCTAssertEqual(story.mood, .notStarted)
        XCTAssertEqual([story.figure, story.line], ["Maya\u{2019}s out already", "320 lines today"])
    }

    func testADayBelowZeroIsStillADayBegun() {
        let story = ChaseStory(race([("Maya", [320]), ("Me", [-500])]), at: now)
        XCTAssertEqual(story.mood, .chasing)
        XCTAssertEqual(story.figure, "820")
    }

    func testAPassHoldsTheTileForAnHourAndOnlyWhileItIsTrue() {
        let event = WidgetSnapshot.Race.Event(kind: .youPassed, personId: "Maya", name: "Maya Surname", at: now)
        let ahead = race([("Me", [500]), ("Maya", [400])], event: event)
        XCTAssertEqual(ChaseStory(ahead, at: now).mood, .tookPlace)
        XCTAssertEqual(ChaseStory(ahead, at: now).figure, "1st")
        XCTAssertEqual(ChaseStory(ahead, at: now.addingTimeInterval(3601)).mood, .clear)
        // She has gone back past since: the tile must not still say you passed her.
        XCTAssertEqual(ChaseStory(race([("Me", [500]), ("Maya", [600])], event: event), at: now).mood, .chasing)
    }

    func testEventsComeFromPlacesChanging() {
        let before = race([("Maya", [500]), ("Me", [400]), ("Tom", [300])])
        let passed = WidgetSnapshot.Race.event(from: before, to: race([("Me", [600]), ("Maya", [500]), ("Tom", [300])]), at: now)
        XCTAssertEqual(passed?.kind, .youPassed)
        XCTAssertEqual(passed?.personId, "Maya")
        let lost = WidgetSnapshot.Race.event(from: before, to: race([("Maya", [500]), ("Tom", [450]), ("Me", [400])]), at: now)
        XCTAssertEqual(lost?.kind, .passedYou)
        XCTAssertEqual(lost?.personId, "Tom")
        XCTAssertNil(WidgetSnapshot.Race.event(from: before, to: before, at: now))
        // A new day starts level, and your first lines pass nobody.
        XCTAssertNil(WidgetSnapshot.Race.event(from: before, to: race([("Me", [9]), ("Maya", [5])], day: "2026-12-25"), at: now))
        XCTAssertNil(WidgetSnapshot.Race.event(from: race([("Maya", [5]), ("Me", [0])]), to: race([("Me", [9]), ("Maya", [5])]), at: now))
    }

    func testTheLargeTileKeepsYouInIt() {
        let field = ChaseStory.field(race((0..<9).map { ("P\($0)", [Double(100 - $0)]) } + [("Me", [93.5])]))
        XCTAssertEqual(field.map(\.rank), [1, 2, 3, 7, 8])
        XCTAssertTrue(field.last!.person.isYou)
    }

    func testLastPassIsWhereTheLinesCross() {
        let r = race([("Me", [0, 300]), ("Tom", [100, 100])])
        let pass = ChaseStory.lastPass(r.members.map { (member: $0, line: WidgetSeries(slots: $0.slots, now: 2)) })
        XCTAssertEqual(pass?.name, "Tom")
        XCTAssertEqual(pass?.slot ?? 0, 1.5, accuracy: 0.001)
    }

    func testARunningTotalNeverDipsBetweenPoints() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 50), CGPoint(x: 3, y: 50), CGPoint(x: 4, y: 60)]
        XCTAssertEqual(WidgetCurve.slopes(points)[1], 0)
        XCTAssertEqual(WidgetCurve.slopes(points)[2], 0)
    }

    func testSmoothingKeepsTheFactsStraight() {
        // A real morning: long flats and two bursts.
        let slots: [Double] = [0, 0, 120, 30, 0, 0, 0, 0, 174, 0, 0, 0]
        let raw = WidgetSeries(slots: slots, now: 11.6), soft = raw.smoothed()
        XCTAssertEqual(soft.points.first!.y, raw.points.first!.y, accuracy: 0.001)
        XCTAssertEqual(soft.last, raw.last, accuracy: 0.001)
        XCTAssertEqual(soft.end, raw.end, accuracy: 0.001)
        for (a, b) in zip(soft.points, soft.points.dropFirst()) { XCTAssertGreaterThanOrEqual(b.y, a.y - 0.0001) }
        XCTAssertGreaterThanOrEqual(soft.points.map(\.y).min()!, -0.0001)
        XCTAssertLessThanOrEqual(soft.points.map(\.y).max()!, 324.0001)
        // Gentler: no stretch climbs as steeply as the burst did.
        let steepest = { (s: WidgetSeries) in zip(s.points, s.points.dropFirst()).map { ($1.y - $0.y) / ($1.x - $0.x) }.max()! }
        XCTAssertLessThan(steepest(soft), steepest(raw) * 0.75)
        // Too short to smooth is left alone.
        XCTAssertEqual(WidgetSeries(slots: [5], now: 0.5).smoothed(), WidgetSeries(slots: [5], now: 0.5))
    }

    func testSeriesStopsAtNow() {
        let series = WidgetSeries(slots: [10, 20, 5], now: 2.4)
        XCTAssertEqual(series.points.map(\.x), [0, 1, 2, 2.4])
        XCTAssertEqual(series.last, 35)
        XCTAssertEqual(series.from(1.5).points.first?.y, 10)
        XCTAssertEqual(series.value(at: 1.5), 20)
    }

    func testFacesAreKeptApart() {
        let ys = ChaseTile.spread([100, 101, 102], gap: 39, in: 90...300)
        XCTAssertEqual(ys, [100, 139, 178])
        XCTAssertEqual(ChaseTile.spread([290, 295], gap: 39, in: 90...300), [261, 300])
    }

    func testTheChartKeepsClearOfTheWords() {
        XCTAssertEqual(ChaseTile.top(clearing: 0, bottom: 156, words: 82), 36)
        XCTAssertEqual(ChaseTile.top(clearing: 0.4, bottom: 156, words: 82), 36)
        // Half way up by the end of the words: at 82 there, so the leader's end is above it.
        let top = ChaseTile.top(clearing: 0.8, bottom: 156, words: 82)
        XCTAssertEqual(156 - (156 - top) * 0.8, 82, accuracy: 0.01)
        XCTAssertEqual(ChaseTile.top(clearing: 1, bottom: 156, words: 82), 82)
    }

    func testWords() {
        XCTAssertEqual([0, 999, 9999, 10_000, 36_783, 999_499, 1_250_000].map(WidgetWords.count), ["0", "999", "9999", "10K", "36.8K", "999K", "1.2M"])
        XCTAssertEqual([1, 2, 3, 4, 11, 12, 13, 21, 102, 111].map(WidgetWords.ordinal), ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "102nd", "111th"])
        XCTAssertEqual(WidgetWords.names(["Maya"], total: 1), "Maya")
        XCTAssertEqual(WidgetWords.names(["Maya", "Tom"], total: 2), "Maya and Tom")
        XCTAssertEqual(WidgetWords.names(["Maya", "Tom", "Lena"], total: 7), "Maya, Tom and 5 others")
    }

    func testSessionAgreesWithTheMenuBar() {
        let reset = now.addingTimeInterval(2 * 3600)
        XCTAssertEqual(SessionStory(.init(percent: 41, isReal: true, resetsAt: reset), at: now).line, "On pace")
        XCTAssertEqual(SessionStory(.init(percent: 90, isReal: false, resetsAt: reset), at: now).line, "Capped in 20m")
        XCTAssertEqual(SessionStory(.init(percent: 90, isReal: false, resetsAt: reset), at: now).figure, "~90%")
        XCTAssertEqual(SessionStory(.init(percent: 100, isReal: true, resetsAt: reset), at: now).line, "Used up")
        // The app may not have polled since the reset: the old figure is wrong by then.
        let after = SessionStory(.init(percent: 90, isReal: true, resetsAt: reset), at: reset.addingTimeInterval(5))
        XCTAssertEqual([after.figure, after.line], ["0%", "A fresh session"])
    }

    func testOnlyTheWidgetsOwnLinksAreTaken() {
        for kind in WidgetKind.allCases { XCTAssertEqual(WidgetKind(url: kind.url), kind) }
        for bad in ["lobsterone://widget/", "lobsterone://other/chase", "https://widget/chase", "lobsterone://widget/chase/../day"] {
            XCTAssertNil(WidgetKind(url: URL(string: bad)!), bad)
        }
    }
}
