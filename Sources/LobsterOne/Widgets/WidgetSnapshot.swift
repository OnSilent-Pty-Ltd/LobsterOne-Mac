import Foundation

/// What the app hands to the desktop widgets: one small file it rewrites as figures arrive, and
/// the photos beside it. The widgets run sandboxed in their own process, hold no credentials and
/// make no network calls, so this file is all they know.
///
/// Foundation only, on purpose: the app and the widget extension both compile this file.
nonisolated struct WidgetSnapshot: Codable, Equatable {
    /// Bump when a change would mislead an older reader. Readers ignore files they don't know.
    static let currentVersion = 1

    var version = WidgetSnapshot.currentVersion
    /// When the app last heard from the backend.
    var updatedAt: Date
    var signedIn = true
    var race: Race?
    var log: Log?
    var now: Now?
    var kudos: Kudos?
    var moment: Moment?
    var day: Day?
    var session: Session?

    /// The app reads every five minutes, so after this long it isn't running or can't get through.
    static let freshFor: TimeInterval = 45 * 60

    func isFresh(at date: Date) -> Bool { date.timeIntervalSince(updatedAt) < Self.freshFor }

    static func signedOut(at date: Date = Date()) -> WidgetSnapshot {
        WidgetSnapshot(updatedAt: date, signedIn: false)
    }

    struct Person: Codable, Equatable {
        var id: String
        var name: String
        var isYou = false
        /// The photo's file name in the faces folder; nil draws the initial.
        var photo: String?

        /// "Maya Okafor" → "Maya": widgets are on first-name terms.
        var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
    }

    /// Lines added today, you and the people you follow, on your clock.
    struct Race: Codable, Equatable {
        /// The local date the figures belong to, "yyyy-MM-dd".
        var day: String
        var size: Int
        /// In rank order. You are always in it.
        var members: [Member]
        /// The last time someone's place changed against yours.
        var event: Event?

        struct Member: Codable, Equatable {
            var person: Person
            var rank: Int
            var total: Double
            /// Lines added per half hour of the day, up to now.
            var slots: [Double]
        }

        struct Event: Codable, Equatable {
            enum Kind: String, Codable { case youPassed, passedYou }
            var kind: Kind
            var personId: String
            var name: String
            var at: Date
        }

        var you: Member? { members.first { $0.person.isYou } }
    }

    struct Log: Codable, Equatable {
        /// "yyyy-MM-dd", oldest first, today last.
        var days: [String]
        var members: [Member]

        struct Member: Codable, Equatable {
            var person: Person
            var streak: Int
            var lines: [Double]
        }
    }

    struct Now: Codable, Equatable {
        /// False when nobody you follow is coding and these are others.
        var following: Bool
        var total: Int
        var people: [Person]
        /// You, while your own agents are working: the others' list leaves you out.
        var you: Person?
    }

    struct Kudos: Codable, Equatable {
        var total: Int
        /// "You ranked 2nd this week".
        var reason: String
        var people: [Cheer]

        struct Cheer: Codable, Equatable {
            var person: Person
            var emoji: String
        }
    }

    struct Moment: Codable, Equatable {
        var id: String
        var person: Person
        /// "Ranked 3rd this week".
        var title: String
        /// What the medal says: "3rd", "Lv 12". Nil draws none.
        var medal: String?
        var kudos: Int
        var hasKudos: Bool
        /// When your kudos went, so the card can stay a while to say so.
        var kudosAt: Date?
    }

    struct Day: Codable, Equatable {
        var day: String
        var lines: Int
        var prs: Int
        var activeSeconds: Double
        /// Tokens per half hour of the day, up to now.
        var slots: [Double]
    }

    struct Session: Codable, Equatable {
        /// 0 to 100.
        var percent: Double
        var isReal: Bool
        var resetsAt: Date?
    }
}

/// Which widget is which, shared by the extension that draws them and the app that reloads them.
enum WidgetKind: String, CaseIterable {
    case chase = "com.lobsterone.widget.chase"
    case codingNow = "com.lobsterone.widget.now"
    case kudos = "com.lobsterone.widget.kudos"
    case moment = "com.lobsterone.widget.moment"
    case crewLog = "com.lobsterone.widget.log"
    case day = "com.lobsterone.widget.day"
    case session = "com.lobsterone.widget.session"

    /// The part of GET /v1/social/widgets it needs. The session comes from the menu bar's own poll.
    var part: String? {
        switch self {
        case .chase: "race"
        case .codingNow: "now"
        case .kudos: "kudos"
        case .moment: "moment"
        case .crewLog: "log"
        case .day: "day"
        case .session: nil
        }
    }

    /// Its name in the widget gallery and on the app's Widgets page.
    var title: String {
        switch self {
        case .chase: "The Chase"
        case .codingNow: "Coding now"
        case .kudos: "Kudos"
        case .moment: "Moments"
        case .crewLog: "Crew log"
        case .day: "Your day"
        case .session: "Session"
        }
    }

    var about: String {
        switch self {
        case .chase: "You and the person just ahead, as the day goes."
        case .codingNow: "Who is out there right now."
        case .kudos: "Who cheered you on, and what for."
        case .moment: "What someone you follow just did. Give kudos right there."
        case .crewLog: "Your crew\u{2019}s last seven days, side by side."
        case .day: "Today\u{2019}s lines, PRs and hours."
        case .session: "How much of your plan\u{2019}s session is used, against the clock."
        }
    }

    var symbol: String {
        switch self {
        case .chase: "flag.checkered"
        case .codingNow: "person.2"
        case .kudos: "hands.clap"
        case .moment: "sparkles"
        case .crewLog: "calendar"
        case .day: "chart.xyaxis.line"
        case .session: "gauge.with.needle"
        }
    }

    /// "Small, medium, large".
    var sizesText: String {
        switch self {
        case .chase: "Small, medium, large"
        case .codingNow, .kudos, .day: "Small, medium"
        case .moment: "Medium"
        case .crewLog: "Large"
        case .session: "Small"
        }
    }

    /// Where a click goes. Only these are honoured, whoever opens the link.
    var url: URL { URL(string: "lobsterone://widget/\(slug)")! }

    init?(url: URL) {
        guard url.scheme == "lobsterone", url.host == "widget",
              let kind = Self.allCases.first(where: { "/\($0.slug)" == url.path }) else { return nil }
        self = kind
    }

    private var slug: String { rawValue.split(separator: ".").last.map(String.init) ?? "" }
}

/// The folder both sides can reach, and what is in it.
nonisolated struct WidgetStore {
    /// Prefixed with the team, so macOS grants it to anything we sign, with no profile.
    static let group = "7W5LRA7TSX.com.lobsterone.mac"
    /// Posted by the widgets, without contents: there is something in the outbox, or a widget
    /// was added that has nothing to show yet.
    static let knock = Notification.Name("com.lobsterone.mac.widgets.knock")

    let folder: URL

    /// Nil in a build signed without the group (local and test builds).
    static var shared: WidgetStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            .map { WidgetStore(folder: $0.appendingPathComponent("Widgets", isDirectory: true)) }
    }

    var snapshotURL: URL { folder.appendingPathComponent("snapshot.json") }
    var facesFolder: URL { folder.appendingPathComponent("Faces", isDirectory: true) }
    private var asks: URL { folder.appendingPathComponent("Asks", isDirectory: true) }
    private var outbox: URL { folder.appendingPathComponent("Outbox", isDirectory: true) }

    func read() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
              snapshot.version == WidgetSnapshot.currentVersion else { return nil }
        return snapshot
    }

    func write(_ snapshot: WidgetSnapshot) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
        // Names and figures of people you follow: nobody else's business on a shared Mac.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshotURL.path)
    }

    // MARK: Widgets with nothing to show, waiting for the app

    /// What a widget was missing when it asked.
    enum Missing: String { case everything, part }

    /// Leaves word that this widget came up empty, so the app redraws it once it can. The app
    /// can't tell by itself: its own figures may not have changed.
    func ask(_ missing: Missing, for kind: WidgetKind) {
        try? FileManager.default.createDirectory(at: asks, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? Data(missing.rawValue.utf8).write(to: asks.appendingPathComponent(kind.rawValue))
    }

    func waitingAsks() -> [WidgetKind: Missing] {
        Dictionary(uniqueKeysWithValues: WidgetKind.allCases.compactMap { kind in
            (try? String(contentsOf: asks.appendingPathComponent(kind.rawValue), encoding: .utf8))
                .flatMap(Missing.init(rawValue:)).map { (kind, $0) }
        })
    }

    func clearAsk(for kind: WidgetKind) {
        try? FileManager.default.removeItem(at: asks.appendingPathComponent(kind.rawValue))
    }

    // MARK: Kudos given from a widget, waiting for the app to send them

    /// Leaves kudos for the app to send. The id names a file, so only a plain id is taken.
    func leaveKudos(for id: String) throws {
        guard Self.isId(id) else { return }
        try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data().write(to: outbox.appendingPathComponent(id))
    }

    func hasWaitingKudos(for id: String) -> Bool {
        Self.isId(id) && FileManager.default.fileExists(atPath: outbox.appendingPathComponent(id).path)
    }

    func waitingKudos() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: outbox.path)) ?? []).filter(Self.isId).sorted()
    }

    func clearKudos(for id: String) {
        guard Self.isId(id) else { return }
        try? FileManager.default.removeItem(at: outbox.appendingPathComponent(id))
    }

    /// Everything the widgets know about an account, gone.
    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    static func isId(_ id: String) -> Bool { UUID(uuidString: id) != nil }
}
