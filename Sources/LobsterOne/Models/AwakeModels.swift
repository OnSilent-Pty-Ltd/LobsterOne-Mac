import Combine
import Foundation

/// One coding session on this Mac, as the keep-awake rules see it.
struct AwakeSession: Identifiable, Equatable {
    enum Tool: String, CaseIterable, Codable {
        case claude, codex

        var name: String {
            switch self {
            case .claude: "Claude Code"
            case .codex: "Codex"
            }
        }
    }

    /// Working holds the Mac awake. Waiting holds it for a while, since nothing moves until the
    /// person answers. Finished and ended hold nothing.
    enum State: Equatable {
        case working, waiting, finished, ended
    }

    let id: String
    let tool: Tool
    /// The folder the session runs in.
    let project: String
    var state: State
    /// What it is on, in a few words: "Running the tests", "Wants to run npm install".
    var doing: String
    /// When it entered this state.
    var since: Date
    var lastToken: Date?
    /// The person said not to wait for this one.
    var ignored = false

    var holds: Bool { state == .working && !ignored }
}

/// Why the Mac is being kept awake right now, if it is.
enum AwakeHold: Equatable {
    case none
    /// At least one session is working.
    case agents
    /// Every session has finished; the Mac sleeps at `until` unless work starts again.
    case quiet(since: Date, until: Date)
    /// Asked for by hand. No end means until it is turned off.
    case timer(until: Date?)
    /// One of the chosen apps is open.
    case apps([String])

    var isHolding: Bool { self != .none }
}

struct AwakeSettings: Equatable, Codable {
    /// What to do while an agent waits on the person.
    enum Waiting: Hashable, Codable {
        case sleep, hold(minutes: Int), stay
    }

    /// The helper that lets the Mac stay awake with its lid closed.
    enum Helper: Equatable, Codable {
        case notSetUp, allowed
    }

    struct App: Identifiable, Equatable, Codable {
        let id: String
        let name: String
        var on: Bool
        var running: Bool
    }

    var agents = true
    var tools: Set<AwakeSession.Tool> = Set(AwakeSession.Tool.allCases)
    /// Minutes with no token and no running turn before the Mac may sleep.
    var quietMinutes = 10
    var waiting: Waiting = .hold(minutes: 30)

    var apps: [App] = []

    var lidClosed = false
    var helper: Helper = .notSetUp
    var lidOnPowerOnly = true
    var lidSound = true

    /// Battery percentage under which nothing keeps the Mac awake. Nil is no floor.
    var batteryFloor: Int? = 20
    var stopWhenHot = true
    /// The longest one stretch awake may last, in hours. Nil is no limit.
    var longestHours: Int? = 12
    var respectLowPower = true

    static let defaultsKey = "awakeSettings"

    /// The programs the "while apps are open" rule can watch. The ids are `AwakeSystem`'s.
    static let programs: [App] = [
        App(id: "app.claude", name: "Claude", on: false, running: false),
        App(id: "cli.claude", name: "Claude Code", on: false, running: false),
        App(id: "cli.codex", name: "Codex", on: false, running: false),
    ]

    /// What is saved on this Mac. With nothing saved every rule is off: the app holds a Mac
    /// awake only once its owner has said so.
    static func load(_ defaults: UserDefaults = .standard) -> AwakeSettings {
        var settings = defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(AwakeSettings.self, from: $0) }
        if settings == nil {
            settings = AwakeSettings()
            settings?.agents = false
        }
        // The list of programs is the app's; only whether each is switched on is the person's.
        let saved = settings?.apps ?? []
        settings?.apps = programs.map { program in
            var program = program
            program.on = saved.first { $0.id == program.id }?.on ?? false
            return program
        }
        return settings ?? AwakeSettings()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    static let quietChoices = [2, 5, 10, 15, 30, 60]
    static let waitingChoices: [Waiting] = [.sleep, .hold(minutes: 10), .hold(minutes: 30), .hold(minutes: 60), .stay]
    static let batteryChoices: [Int?] = [nil, 10, 20, 30, 50]
    static let longestChoices: [Int?] = [4, 8, 12, 24, nil]
    static let timerChoices = [30, 60, 120, 240, 480]
}

struct AwakePower: Equatable {
    var onPower = true
    var battery = 100
    var lidClosed = false
}

/// Something other than LobsterOne that is keeping the Mac awake: another keep-awake app, a
/// call, a download. LobsterOne leaves these alone and says they are there.
struct AwakeOther: Identifiable, Equatable {
    let id: String
    /// The app's name.
    let name: String
    /// What it gave as its reason, in a few words: "Session running", "On a call".
    let reason: String
    let since: Date
}

/// One line of the log: the Mac stayed up, went to sleep, or was let go by a limit.
struct AwakeLogEntry: Identifiable, Equatable, Codable {
    enum Kind: String, Equatable, Codable {
        case stayed, slept, stopped
    }

    var id = UUID()
    let date: Date
    let kind: Kind
    let title: String
    let detail: String
}

/// What the person can ask for from the window.
enum AwakeIntent: Equatable {
    /// Keep awake until a time, or until told otherwise.
    case keepAwake(until: Date?)
    /// Stop holding the Mac awake for anything going on now. New work holds it again.
    case letSleep
    /// Stop, or go back to, waiting for one session.
    case skip(sessionID: String, Bool)
}

/// What the Awake window and the moon in the popover show.
@MainActor
final class AwakeModel: ObservableObject {
    @Published var sessions: [AwakeSession]
    @Published var hold: AwakeHold
    @Published var settings: AwakeSettings
    @Published var power: AwakePower
    @Published var log: [AwakeLogEntry]
    /// What else is keeping the Mac awake. While any of these holds, the Mac stays up whatever
    /// LobsterOne does.
    @Published var others: [AwakeOther]
    /// Lid-closed was already switched on when LobsterOne went to switch it on, so it is not
    /// LobsterOne's to switch off.
    @Published var lidHeldElsewhere: Bool
    /// The moment the figures are for.
    @Published var now: Date
    /// False until the app can keep a Mac awake with its lid closed; the window leaves that page out.
    var lidAvailable = true
    /// False until the app can tell an agent that is waiting on the person from one that is working.
    var detectsWaiting = true
    /// What carries out an intent. Without an engine behind the model, it just changes what is shown.
    var perform: ((AwakeIntent) -> Void)?
    /// Whether the page that says which programs are open is on screen. The engine then keeps
    /// track of all of them, and not only of those a rule watches.
    private(set) var listsPrograms: () -> Bool = { false }
    /// Tells the engine that the page has just come on screen.
    var programListOpened: (() -> Void)?

    func listPrograms(while onScreen: @escaping () -> Bool) {
        listsPrograms = onScreen
        programListOpened?()
    }

    func act(_ intent: AwakeIntent) {
        if let perform { return perform(intent) }
        switch intent {
        case .keepAwake(let until): hold = .timer(until: until)
        case .letSleep: hold = .none
        case .skip(let id, let skipped):
            if let index = sessions.firstIndex(where: { $0.id == id }) { sessions[index].ignored = skipped }
        }
    }

    init(sessions: [AwakeSession] = [], hold: AwakeHold = .none, settings: AwakeSettings = AwakeSettings(),
         power: AwakePower = AwakePower(), log: [AwakeLogEntry] = [], others: [AwakeOther] = [],
         lidHeldElsewhere: Bool = false, now: Date = Date()) {
        self.sessions = sessions
        self.hold = hold
        self.settings = settings
        self.power = power
        self.log = log
        self.others = others
        self.lidHeldElsewhere = lidHeldElsewhere
        self.now = now
    }

    var working: [AwakeSession] { sessions.filter(\.holds) }
    var waiting: [AwakeSession] { sessions.filter { $0.state == .waiting && !$0.ignored } }

    /// Whether closing the lid now would leave the Mac running.
    var survivesLid: Bool {
        hold.isHolding && settings.lidClosed && settings.helper == .allowed && (power.onPower || !settings.lidOnPowerOnly)
    }
}

nonisolated enum AwakeFormat {
    /// "7 min", "1 h 42 min", "2 h".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    /// "30 minutes", "1 hour", "8 hours".
    static func length(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minutes" }
        return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "20 s ago", "4 min ago", "1 h 5 min ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "\(Int(seconds)) s ago" }
        return duration(seconds - 30) + " ago"
    }

    static func count(_ count: Int, _ one: String, _ many: String) -> String {
        count == 1 ? "1 \(one)" : "\(count) \(many)"
    }

    /// "Amphetamine", "Amphetamine and Claude", "Amphetamine and 2 others".
    static func names(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names[0]) and \(names.count - 1) others"
        }
    }

    static func waiting(_ choice: AwakeSettings.Waiting) -> String {
        switch choice {
        case .sleep: "Sleep now"
        case .hold(let minutes): "Stay awake \(length(minutes: minutes))"
        case .stay: "Stay awake"
        }
    }
}
