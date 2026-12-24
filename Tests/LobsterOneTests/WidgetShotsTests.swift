import AppKit
import SwiftUI
import WidgetKit
import XCTest
@testable import LobsterOne

/// Renders every desktop widget to PNG files from the sample, at desktop sizes. Runs only when
/// WIDGET_SHOTS names a folder; WIDGET_FACES may name one with photos called "Maya.jpg" and so on.
@MainActor
final class WidgetShotsTests: XCTestCase {
    private static let sizes: [WidgetTile.Size: CGSize] = [
        .small: CGSize(width: 164, height: 164), .medium: CGSize(width: 344, height: 164), .large: CGSize(width: 344, height: 344),
    ]
    /// 24 December 2026, 14:47 here.
    private static let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 14, minute: 47))!

    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["WIDGET_SHOTS"] else { throw XCTSkip("WIDGET_SHOTS not set") }
        let faces = ProcessInfo.processInfo.environment["WIDGET_FACES"].map { URL(fileURLWithPath: $0) }
        _ = BrandFonts.registered
        var sample = WidgetSnapshot.sample(at: Self.date)
        if faces != nil { sample = sample.withPhotos() }

        let tiles: [(String, WidgetKind, WidgetTile.Size)] = [
            ("chase-s", .chase, .small), ("chase-m", .chase, .medium), ("chase-l", .chase, .large),
            ("now-s", .codingNow, .small), ("now-m", .codingNow, .medium), ("kudos-s", .kudos, .small), ("kudos-m", .kudos, .medium),
            ("moment-m", .moment, .medium), ("log-l", .crewLog, .large), ("day-s", .day, .small), ("day-m", .day, .medium), ("session-s", .session, .small),
        ]
        for dark in [false, true] {
            for (name, kind, size) in tiles { try shot(name + (dark ? "-dark" : ""), kind, size, sample, faces, folder, dark: dark) }
        }

        var took = sample, lost = sample, clear = sample, idle = sample, sent = sample, close = sample, fast = sample, few = sample
        func race(_ s: inout WidgetSnapshot, _ change: (inout [WidgetSnapshot.Race.Member]) -> Void) {
            var m = s.race!.members
            change(&m)
            for i in m.indices { m[i].total = m[i].slots.reduce(0, +) }
            m.sort { $0.total > $1.total }
            for i in m.indices { m[i].rank = i + 1 }
            s.race!.members = m
        }
        race(&took) { $0[1].slots[$0[1].slots.count - 1] += 524 }
        took.race!.event = .init(kind: .youPassed, personId: "sample-Maya", name: "Maya", at: Self.date.addingTimeInterval(-300))
        race(&lost) { $0[2].slots[$0[2].slots.count - 2] += 700 }
        lost.race!.event = .init(kind: .passedYou, personId: "sample-Tom", name: "Tom", at: Self.date.addingTimeInterval(-300))
        race(&clear) { $0.removeFirst() }
        race(&idle) { $0[1].slots = $0[1].slots.map { _ in 0 } }
        race(&close) { for i in $0.indices { $0[i].slots = $0[0].slots.map { ($0 * (1 - Double(i) * 0.01)).rounded() } } }
        sent.moment!.hasKudos = true; sent.moment!.kudos = 13
        fast.session = .init(percent: 88, isReal: false, resetsAt: Self.date.addingTimeInterval(2 * 3600))
        few.now = .init(following: true, total: 1, people: Array(few.now!.people.prefix(1)))
        for (name, s) in [("took", took), ("lost", lost), ("clear", clear), ("idle", idle), ("close", close)] {
            for (suffix, size) in [("s", WidgetTile.Size.small), ("m", .medium), ("l", .large)] { try shot("chase-\(name)-\(suffix)", .chase, size, s, faces, folder) }
        }
        try shot("moment-sent", .moment, .medium, sent, faces, folder)
        try shot("session-fast", .session, .small, fast, faces, folder)
        try shot("now-one-s", .codingNow, .small, few, faces, folder)
        try shot("now-one-m", .codingNow, .medium, few, faces, folder)
        for (name, kind, size) in tiles {
            try shot("empty-" + name, kind, size, WidgetSnapshot(updatedAt: Self.date), faces, folder)
            try shot("initials-" + name, kind, size, .sample(at: Self.date), nil, folder)
        }
        // A morning like a real one: bursts and long flats.
        var real = sample
        real.race!.members = [("You", [0, 60, 150, 0, 0, 0, 0, 0, 0, 174, 0, 0, 0, 0]), ("Maya", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 130, 42, 0]), ("Lena", [0, 9, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])].enumerated().map { i, p in
            let slots = Array(repeating: 0.0, count: 16) + p.1.map(Double.init)
            return .init(person: sample.race!.members.first { $0.person.name == p.0 }!.person, rank: i + 1, total: slots.reduce(0, +), slots: slots)
        }
        real.day = .init(day: real.day!.day, lines: 324, prs: 11, activeSeconds: 5400, slots: Array(repeating: 0, count: 16) + [2, 9, 14, 8, 6, 1, 0, 3, 8, 21, 24, 20, 12, 10])
        for (suffix, size) in [("s", WidgetTile.Size.small), ("m", .medium), ("l", .large)] { try shot("real-chase-\(suffix)", .chase, size, real, faces, folder) }
        try shot("real-day-m", .day, .medium, real, faces, folder)
        try shot("real-day-s", .day, .small, real, faces, folder)
        var seated = sample, alone = sample
        seated.now!.you = sample.race!.you!.person
        alone.now = .init(following: true, total: 0, people: [], you: sample.race!.you!.person)
        for (suffix, size) in [("s", WidgetTile.Size.small), ("m", .medium)] {
            try shot("now-seated-\(suffix)", .codingNow, size, seated, faces, folder)
            try shot("now-alone-\(suffix)", .codingNow, size, alone, faces, folder)
        }
        // As macOS draws them clear, tinted or behind a window: one colour, no ground of their own.
        for (name, kind, size) in tiles { try shot("flat-" + name, kind, size, sample, faces, folder, flat: true) }
        try shot("signed-out", .chase, .small, .signedOut(at: Self.date), nil, folder)
    }

    /// The app's Widgets page: in the window with its sidebar, then whole, signed out and dark.
    func testPageShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["WIDGET_SHOTS"] else { throw XCTSkip("WIDGET_SHOTS not set") }
        _ = BrandFonts.registered
        let service = DashboardService(today: nil, burn: nil, state: .ready(DashboardBoards()))
        let controller = StatusBarController(dashboard: service)
        let settings = SettingsRouter(), router = ShellRouter()
        router.place = .widgets
        let view = SettingsView(router: settings, sourceStatuses: [], onDisconnect: { _ in }, onAddTool: { _ in }, onRefreshSources: { [] })
        let parts = ShellParts(dashboard: service, awake: nil, disk: controller.diskMonitor, team: controller.teamMonitor,
                               calendar: controller.calendarMonitor, crewEnabled: true, settingsRouter: settings,
                               makeSettings: { view }, signIn: {})
        page("page-window", AppShellView(router: router, parts: parts, settings: view), nil, folder)
        let width = AppWindow.size.width - AppShellView.sidebarWidth - 1
        let some: Set<WidgetKind> = [.chase, .codingNow, .day]
        let whole = { (signedIn: Bool) in WidgetsView(signedIn: signedIn, placed: some, readPlaced: { some }).background(LanternPalette.canvas) }
        page("page-whole", whole(true), CGSize(width: width, height: 1260), folder)
        page("page-dark", whole(true), CGSize(width: width, height: 1260), folder, dark: true)
        page("page-signed-out", whole(false), CGSize(width: width, height: 790), folder)
    }

    private func page<V: View>(_ name: String, _ view: V, _ size: CGSize?, _ folder: String, dark: Bool = false) {
        let host = NSHostingView(rootView: view)
        let size = size ?? host.fittingSize
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }

    private func shot(_ name: String, _ kind: WidgetKind, _ size: WidgetTile.Size, _ snapshot: WidgetSnapshot, _ faces: URL?, _ folder: String, dark: Bool = false, flat: Bool = false) throws {
        let frame = Self.sizes[size]!
        let mood: WidgetLook.Mood = kind == .chase && snapshot.race != nil && snapshot.signedIn ? {
            switch ChaseStory(snapshot.race!, at: Self.date).mood { case .tookPlace: .orange; case .lostPlace: .ink; default: .plain }
        }() : .plain
        // Outside a widget there is no container background, so the ground is painted here.
        let view = WidgetTile(kind: kind, size: size, snapshot: snapshot, date: Self.date, faces: faces)
            .frame(width: frame.width, height: frame.height)
            .background(flat ? Color(widget: 0x46705A) : WidgetLook(dark: dark, flat: false, mood: mood).ground)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.widgetRenderingMode, flat ? .accented : .fullColor)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

private extension WidgetSnapshot {
    func withPhotos() -> WidgetSnapshot {
        var copy = self
        func photo(_ p: inout Person) { p.photo = p.name + ".jpg" }
        for i in copy.race!.members.indices { photo(&copy.race!.members[i].person) }
        for i in copy.log!.members.indices { photo(&copy.log!.members[i].person) }
        for i in copy.now!.people.indices { photo(&copy.now!.people[i]) }
        for i in copy.kudos!.people.indices { photo(&copy.kudos!.people[i].person) }
        photo(&copy.moment!.person)
        return copy
    }
}
