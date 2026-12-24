import Foundation

extension WidgetSnapshot {
    /// Whether there is anything for this widget to draw.
    func fills(_ kind: WidgetKind) -> Bool {
        switch kind {
        case .chase: race != nil
        case .codingNow: now != nil
        case .kudos: kudos != nil
        case .moment: moment != nil
        case .crewLog: log != nil
        case .day: day != nil
        case .session: session != nil
        }
    }

    /// What a widget has to ask the app for: always everything with no file yet, which is how
    /// every first widget starts; never once signed out, when there are none to have.
    static func missing(_ snapshot: WidgetSnapshot?, for kind: WidgetKind) -> WidgetStore.Missing? {
        guard let snapshot else { return .everything }
        return snapshot.signedIn && !snapshot.fills(kind) ? .part : nil
    }

    /// Made-up people and figures, for the widget gallery, the app's Widgets page and the render
    /// test. Their photos were generated: nobody in them exists.
    static func sample(at date: Date = Date(), calendar: Calendar = .current) -> WidgetSnapshot {
        func person(_ name: String, you: Bool = false) -> Person { Person(id: "sample-\(name)", name: name, isYou: you, photo: WidgetPhoto.bundled + name.lowercased()) }
        let (you, maya, tom, aiko, lena, dev) = (person("You", you: true), person("Maya"), person("Tom"), person("Aiko"), person("Lena"), person("Dev"))
        // Shaped over the hours up to now, whenever the gallery is opened.
        let slots = max(1, min(48, Int(date.timeIntervalSince(calendar.startOfDay(for: date)) / 1800) + 1))
        func member(_ who: Person, _ rank: Int, _ totals: [Double]) -> Race.Member {
            let steps = min(slots, 14)
            let at = { (i: Int) -> Double in
                let x = Double(i) / Double(steps) * Double(totals.count - 1), k = min(totals.count - 2, Int(x))
                return totals[k] + (totals[k + 1] - totals[k]) * (x - Double(k))
            }
            var run = (0..<steps).map { (at($0 + 1) - at($0)).rounded() }
            run[steps - 1] += totals[totals.count - 1] - run.reduce(0, +)
            let all = Array(repeating: 0, count: slots - steps) + run
            return .init(person: who, rank: rank, total: all.reduce(0, +), slots: all)
        }
        let race = Race(day: WidgetTile.day(date, calendar: calendar), size: 5, members: [
            member(maya, 1, [0, 120, 300, 520, 900, 1500, 2100, 2496, 2702]),
            member(you, 2, [0, 0, 160, 700, 1250, 1480, 1700, 1950, 2216]),
            member(tom, 3, [0, 380, 820, 980, 1050, 1200, 1400, 1600, 1730]),
            member(aiko, 4, [0, 0, 0, 90, 300, 520, 700, 960, 1128]),
            member(lena, 5, [0, 60, 200, 260, 260, 300, 480, 600, 664]),
        ])
        let days = (0..<7).reversed().map { WidgetTile.day(calendar.date(byAdding: .day, value: -$0, to: date) ?? date, calendar: calendar) }
        let hills: [Double] = [0, 0.3, 1, 0.92, 0.38, 0.12, 0.45, 0.7, 1.05, 0.9, 0.55, 0.8, 1.15, 1.02]
        return WidgetSnapshot(
            updatedAt: date, race: race,
            log: Log(days: days, members: [
                .init(person: you, streak: 29, lines: [1100, 1400, 2200, 900, 3100, 3800, 2216]),
                .init(person: maya, streak: 12, lines: [1800, 600, 300, 2400, 2900, 4100, 2702]),
                .init(person: tom, streak: 41, lines: [2500, 400, 700, 3300, 1700, 2000, 1730]),
                .init(person: aiko, streak: 3, lines: [900, 1200, 1500, 0, 800, 1400, 1128]),
                .init(person: lena, streak: 6, lines: [0, 1600, 400, 2100, 2600, 900, 664]),
            ]),
            now: Now(following: true, total: 4, people: [maya, tom, aiko, dev]),
            kudos: Kudos(total: 7, reason: "You ranked 2nd this week", people: [
                .init(person: maya, emoji: "\u{1F44F}"), .init(person: lena, emoji: "\u{1F525}"), .init(person: tom, emoji: "\u{2764}\u{FE0F}"),
                .init(person: dev, emoji: "\u{1F680}"), .init(person: aiko, emoji: "\u{1F44F}"), .init(person: person("Ines"), emoji: "\u{1F525}"),
                .init(person: person("Omar"), emoji: "\u{1F44F}"),
            ]),
            moment: Moment(id: "00000000-0000-4000-8000-000000000000", person: tom, title: "Ranked 3rd this week", medal: "3rd", kudos: 12, hasKudos: false),
            day: Day(day: race.day, lines: 2216, prs: 15, activeSeconds: 11_220,
                     slots: Array(repeating: 0, count: max(0, slots - hills.count)) + hills.suffix(slots).map { $0 * 100_000 }),
            session: Session(percent: 41, isReal: true, resetsAt: date.addingTimeInterval(2 * 3600 + 13 * 60)))
    }
}
