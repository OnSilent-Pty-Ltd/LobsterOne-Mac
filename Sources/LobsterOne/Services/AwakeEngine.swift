import Combine
import Foundation

/// What the rules have to go on at one moment. Plain values, so the decision can be tested
/// without a Mac behind it.
struct AwakeFacts {
    var now: Date
    var settings: AwakeSettings
    var sessions: [AwakeSession]
    /// The last token or turn end in any session.
    var lastActivity: Date?
    var power: AwakePower
    var hot = false
    var lowPowerMode = false
    /// Which programs are running, by `AwakeSettings.App` id. Only those asked about can be here.
    var running: Set<String> = []
    /// A timer the person set: nil for none, `.some(nil)` for one with no end.
    var timer: Date?? = nil
    /// Activity before this starts no wait: the person said to let the Mac sleep.
    var quietFrom: Date?
    /// The programs that were open when the person said to let the Mac sleep. The apps rule
    /// stays out of the way until that set changes.
    var appsReleased: Set<String>?
    /// When the present stretch awake began.
    var holdingSince: Date?
}

/// Why the Mac is being let go although a rule would hold it.
enum AwakeLimit: Equatable {
    case lowPowerMode
    case battery(Int)
    case heat
    case tooLong(hours: Int)

    /// "Let go at 20% battery".
    var title: String {
        switch self {
        case .lowPowerMode: "Let go for Low Power Mode"
        case .battery(let floor): "Let go at \(floor)% battery"
        case .heat: "Let go because the Mac ran hot"
        case .tooLong(let hours): "Let go after \(hours) hours awake"
        }
    }
}

/// Decides whether the Mac should be held awake, from the session logs and the person's rules,
/// and holds it. Lid open only: nothing here can keep a closed MacBook running.
@MainActor
final class AwakeEngine {
    let model: AwakeModel

    private let system: AwakeSystem
    private let defaults: UserDefaults
    private let logFile: URL?
    private let clock: () -> Date

    private var tracker = AwakeSessionTracker()
    private var watcher: LiveActivityWatcher?
    private var ticker: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    private var settlingQueued = false

    /// What the last look at the programs was for: those a rule watches, or all of them while the
    /// page that lists them is on screen.
    private struct Question: Equatable {
        var watched: Set<String> = []
        var listed = false

        var programs: Set<String> { listed ? Set(AwakeSettings.programs.map(\.id)) : watched }
    }

    private var asked = Question()
    /// The programs that look found running. Log lines are judged with these: looking goes through
    /// every process on the Mac, and agents write several lines a second.
    private var running: Set<String> = []
    /// The ticker's look at the programs is still under way, on a Mac too busy to finish it in time.
    private var looking = false
    /// Counts the looks taken here and now. They overtake the ticker's, whose answer is then dropped.
    private var looks = 0

    /// Sessions the person said not to wait for. A session leaves the set when its turn ends.
    private var skipped: Set<String> = []
    private var timer: Date?? = nil
    private var quietFrom: Date?
    private var appsReleased: Set<String>?
    private var holdingSince: Date?
    /// The person has just said to let the Mac sleep, for the log's next line.
    private var saidSo = false
    /// The limit in force, so it is written in the log once and not on every look.
    private var activeLimit: AwakeLimit?

    static let tick: TimeInterval = 15
    /// How late a tick may be, so macOS can wake up for several things at once.
    static let tickTolerance: TimeInterval = 1.5
    static let logLength = 200

    nonisolated static var defaultLogFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LobsterOne/awake-log.json")
    }

    /// `system` nil is the Mac itself.
    init(system: AwakeSystem? = nil, defaults: UserDefaults = .standard, logFile: URL? = AwakeEngine.defaultLogFile,
         clock: @escaping () -> Date = Date.init) {
        let system = system ?? .live
        self.system = system
        self.defaults = defaults
        self.logFile = logFile
        self.clock = clock
        let log = logFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([AwakeLogEntry].self, from: $0) } ?? []
        model = AwakeModel(settings: AwakeSettings.load(defaults), power: system.power(), log: log, now: clock())
        model.lidAvailable = false
        model.detectsWaiting = false
        model.perform = { [weak self] in self?.perform($0) }
        model.programListOpened = { [weak self] in self?.queueSettling() }
        // A change made in the window is saved and takes effect at once.
        model.$settings
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] settings in
                guard let self else { return }
                var saved = settings
                // Whether a program is open is a fact of the moment, not a setting.
                for index in saved.apps.indices { saved.apps[index].running = false }
                saved.save(self.defaults)
                self.queueSettling()
            }
            .store(in: &subscriptions)
    }

    // MARK: Running

    /// Starts following the session logs and looking at the Mac every few seconds.
    func start(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        stop()
        let watcher = LiveActivityWatcher(home: home, post: { _ in }, onLines: { [weak self] path, lines, written in
            self?.read(lines, path: path, written: written)
        }, primeTail: 512_000)
        watcher.start()
        self.watcher = watcher
        let ticker = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.look() }
        }
        ticker.tolerance = Self.tickTolerance
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
        evaluate()
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        ticker?.invalidate()
        ticker = nil
        // A look still under way must not take the Mac back.
        looks += 1
        system.setHolding(false)
    }

    /// New lines from one session log. `written` is when they were written, where that is not now:
    /// a log read at launch must not look as if its last turn has only just ended.
    func read(_ lines: [Data], path: String, written: Date? = nil) {
        let now = written ?? clock()
        for line in lines { tracker.read(line, path: path, receivedAt: now) }
        queueSettling()
    }

    /// Several changes in one go are settled once, not one each.
    private func queueSettling() {
        guard !settlingQueued else { return }
        settlingQueued = true
        Task { @MainActor [weak self] in
            self?.settlingQueued = false
            self?.settle()
        }
    }

    // MARK: Looking at the Mac

    /// The ticker's look at everything. What the time and the logs decide is settled at once; the
    /// programs are looked at off the main thread, and matter only if the answer has changed.
    func look() {
        settle()
        lookAtOthers()
        let programs = asked.programs
        guard !programs.isEmpty, !looking else { return }
        looking = true
        let look = looks
        let runningPrograms = system.runningPrograms
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = runningPrograms(programs)
            await self?.found(found, since: look)
        }
    }

    private func found(_ programs: Set<String>, since look: Int) {
        looking = false
        guard look == looks, programs != running else { return }
        running = programs
        settle()
    }

    /// Looks at the programs here and now, for when the answer cannot wait: a rule was switched on,
    /// or the person said to let the Mac sleep.
    private func lookAtPrograms() {
        looks += 1
        asked = question
        running = asked.programs.isEmpty ? [] : system.runningPrograms(asked.programs)
    }

    private var question: Question {
        Question(watched: Set(model.settings.apps.filter(\.on).map(\.id)), listed: model.listsPrograms())
    }

    private func lookAtOthers() {
        let others = system.others()
        if model.others != others { model.others = others }
    }

    // MARK: What the person asks for

    private func perform(_ intent: AwakeIntent) {
        let now = clock()
        switch intent {
        case .keepAwake(let until):
            timer = .some(until)
            quietFrom = nil
            appsReleased = nil
        case .letSleep:
            saidSo = true
            release(now: now)
        case .skip(let id, let skip):
            if skip { skipped.insert(id) } else { skipped.remove(id) }
        }
        settle()
        lookAtOthers()
    }

    /// Lets go of everything that is going on now. Work that starts later holds the Mac again.
    private func release(now: Date) {
        timer = nil
        skipped.formUnion(tracker.sessions(now: now).filter { $0.state == .working }.map(\.id))
        quietFrom = now
        lookAtPrograms()
        appsReleased = asked.watched.intersection(running)
    }

    // MARK: Deciding

    /// Looks at everything again here and now, and settles it.
    func evaluate() {
        lookAtPrograms()
        settle()
        lookAtOthers()
    }

    /// Holds or lets go, and brings the model up to date, with the programs found at the last look.
    private func settle() {
        if question != asked { lookAtPrograms() }
        let now = clock()
        tracker.prune(now: now)
        // A skipped session is waited for again once it has finished and starts something new.
        let all = tracker.sessions(now: now, ignored: skipped)
        let stillWorking = Set(all.filter { $0.state == .working }.map(\.id))
        if !skipped.isSubset(of: stillWorking) {
            // A turn the person let go of has ended. Its end must not start a wait of its own.
            quietFrom = max(quietFrom ?? .distantPast, now)
            skipped.formIntersection(stillWorking)
        }
        let sessions = tracker.sessions(now: now, ignored: skipped).filter { model.settings.tools.contains($0.tool) }

        if case .some(.some(let until)) = timer, until <= now { timer = nil }
        let power = system.power()
        let facts = AwakeFacts(now: now, settings: model.settings, sessions: sessions, lastActivity: tracker.lastActivity(excluding: skipped),
                               power: power, hot: system.isHot(), lowPowerMode: system.lowPowerMode(), running: running,
                               timer: timer, quietFrom: quietFrom, appsReleased: appsReleased, holdingSince: holdingSince)
        let (wanted, limit) = Self.decide(facts)
        if appsReleased != nil, appsReleased != asked.watched.intersection(running) { appsReleased = nil }

        var hold = limit == nil ? wanted : AwakeHold.none
        if case .tooLong = limit {
            // Without this the rule that was holding would take the Mac back on the next look.
            release(now: now)
            hold = .none
        }
        note(from: model.hold, to: hold, wanted: wanted, limit: limit, sessions: sessions, now: now)
        activeLimit = limit
        saidSo = false

        if hold.isHolding {
            if holdingSince == nil { holdingSince = now }
        } else {
            holdingSince = nil
        }
        system.setHolding(hold.isHolding)

        var settings = model.settings
        for index in settings.apps.indices { settings.apps[index].running = running.contains(settings.apps[index].id) }
        if settings != model.settings { model.settings = settings }
        if model.sessions != sessions { model.sessions = sessions }
        if model.hold != hold { model.hold = hold }
        if model.power != power { model.power = power }
        model.now = now
    }

    /// What the rules ask for, and the limit that overrides it, if one does.
    nonisolated static func decide(_ facts: AwakeFacts) -> (hold: AwakeHold, limit: AwakeLimit?) {
        let now = facts.now
        let settings = facts.settings
        var hold = AwakeHold.none

        if case .some(let until) = facts.timer, until.map({ $0 > now }) ?? true {
            hold = .timer(until: until)
        } else if settings.agents, facts.sessions.contains(where: \.holds) {
            hold = .agents
        } else if settings.agents, let last = facts.lastActivity, last > (facts.quietFrom ?? .distantPast),
                  now < last.addingTimeInterval(TimeInterval(settings.quietMinutes * 60)) {
            hold = .quiet(since: last, until: last.addingTimeInterval(TimeInterval(settings.quietMinutes * 60)))
        } else {
            let open = settings.apps.filter { $0.on && facts.running.contains($0.id) }
            if !open.isEmpty, facts.appsReleased != Set(open.map(\.id)) {
                hold = .apps(open.map(\.name))
            }
        }
        guard hold.isHolding else { return (.none, nil) }

        if settings.respectLowPower, facts.lowPowerMode { return (hold, .lowPowerMode) }
        if let floor = settings.batteryFloor, !facts.power.onPower, facts.power.battery < floor { return (hold, .battery(floor)) }
        if settings.stopWhenHot, facts.hot { return (hold, .heat) }
        if let hours = settings.longestHours, let since = facts.holdingSince,
           now.timeIntervalSince(since) > TimeInterval(hours * 3600) {
            return (hold, .tooLong(hours: hours))
        }
        return (hold, nil)
    }

    // MARK: The log

    /// Writes down the moment the Mac starts being held, and the moment it is let go and why.
    private func note(from old: AwakeHold, to new: AwakeHold, wanted: AwakeHold, limit: AwakeLimit?, sessions: [AwakeSession], now: Date) {
        if let limit, limit != activeLimit, wanted.isHolding {
            add(AwakeLogEntry(date: now, kind: .stopped, title: limit.title, detail: Self.reason(wanted, sessions: sessions, quiet: model.settings.quietMinutes)))
            return
        }
        guard old.isHolding != new.isHolding, limit == nil else { return }
        if new.isHolding {
            add(AwakeLogEntry(date: now, kind: .stayed, title: "Stayed awake", detail: Self.reason(new, sessions: sessions, quiet: model.settings.quietMinutes)))
        } else {
            let why: String = switch old {
            case .quiet: "\(model.settings.quietMinutes) quiet minutes after the last agent finished"
            case .timer: saidSo ? "You said so" : "The timer ran out"
            case .apps(let names): saidSo ? "You said so" : "\(AwakeFormat.names(names)) closed"
            default: "You said so"
            }
            add(AwakeLogEntry(date: now, kind: .slept, title: "Let the Mac sleep", detail: why))
        }
    }

    /// What a hold is for, in a few words.
    private static func reason(_ hold: AwakeHold, sessions: [AwakeSession], quiet: Int) -> String {
        switch hold {
        case .none: return ""
        case .agents:
            let working = sessions.filter(\.holds)
            guard let first = working.first else { return "Agents working" }
            return working.count == 1 ? "\(first.tool.name) working in \(first.project)" : "\(working.count) agents working"
        case .quiet: return "Waiting \(quiet) minutes after the last agent"
        case .timer(let until): return until.map { "Timer until \(AwakeFormat.clock($0))" } ?? "Until you say"
        case .apps(let names): return "\(AwakeFormat.names(names)) open"
        }
    }

    private func add(_ entry: AwakeLogEntry) {
        model.log = Array(([entry] + model.log).prefix(Self.logLength))
        guard let logFile, let data = try? JSONEncoder().encode(model.log) else { return }
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: logFile, options: .atomic)
    }
}
