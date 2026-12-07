import Foundation

/// What one crew member has on, as their row on the Team page shows it: the jobs on their
/// plate, when the next one is due, and the run that last finished, scheduled or asked for now.
nonisolated struct CrewDesk: Equatable, Sendable {
    /// The last run to finish, and where its report is.
    struct Last: Equatable, Sendable {
        enum Source: Equatable, Sendable {
            /// One time a calendar job was due.
            case calendar(job: UUID, due: Date)
            /// A job asked for now, outside the calendar.
            case direct(UUID)
        }

        let task: String
        let finished: Date
        let failed: Bool
        let source: Source
    }

    /// Their scheduled jobs still to come, soonest first. Paused jobs and one-off jobs already run are left out.
    var plate: [(job: CrewJob, next: Date)] = []
    /// True while one of their jobs is running.
    var running = false
    var last: Last?
    /// The folders they have worked in. Only these are chosen for a new job without asking.
    var folders: [String] = []
    /// Folders the rest of the crew works in, offered but never picked for them.
    var crewFolders: [String] = []

    var next: Date? { plate.first?.next }

    static func == (a: CrewDesk, b: CrewDesk) -> Bool {
        let jobs: Bool = a.plate.map { $0.job } == b.plate.map { $0.job }
        let times: Bool = a.plate.map { $0.next } == b.plate.map { $0.next }
        return jobs && times && a.last == b.last && a.running == b.running && a.folders == b.folders && a.crewFolders == b.crewFolders
    }

    init() {}

    init(agent: String, file: CrewCalendarFile, direct: [CrewDirectRun] = [], now: Date, calendar: Calendar) {
        let mine = file.jobs.filter { $0.agent == agent }
        let asked = direct.filter { $0.agent == agent }
        plate = mine.filter { !$0.paused }
            .compactMap { job in job.next(after: now, calendar: calendar).map { (job, $0) } }
            .sorted { $0.next < $1.next }
        let ids = Set(mine.map(\.id))
        let runs = file.runs.filter { ids.contains($0.job) }
        running = runs.contains { $0.state == .running } || asked.contains { $0.state == .running }

        var ended: [Last] = []
        for run in runs where run.state == .done || run.state == .failed {
            guard let job = mine.first(where: { $0.id == run.job }) else { continue }
            ended.append(Last(task: job.task, finished: run.finished ?? run.due, failed: run.state == .failed,
                              source: .calendar(job: job.id, due: run.due)))
        }
        for run in asked where run.state == .done || run.state == .failed {
            ended.append(Last(task: run.task, finished: run.finished ?? run.started, failed: run.state == .failed, source: .direct(run.id)))
        }
        last = ended.max { $0.finished < $1.finished }

        var seen = Set<String>()
        let theirs: [String] = mine.flatMap(\.folders) + asked.reversed().map(\.folder)
        folders = theirs.filter { seen.insert($0).inserted }
        crewFolders = (file.jobs.filter { $0.agent != agent }.flatMap(\.folders) + direct.filter { $0.agent != agent }.map(\.folder))
            .filter { seen.insert($0).inserted }
    }
}

/// The three ways a job can be given from a crew row. Anything else is set in the calendar.
nonisolated enum CrewQuickStart: String, CaseIterable, Sendable {
    case now, tonight, weekdays

    static let tonightHour = 22
    static let morningHour = 9

    var label: String {
        switch self {
        case .now: "Now"
        case .tonight: "Tonight"
        case .weekdays: "Every weekday"
        }
    }

    /// Tonight is offered until half an hour before it.
    func isOffered(now: Date, calendar: Calendar) -> Bool {
        guard self == .tonight else { return true }
        return calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) < Self.tonightHour * 60 - 30
    }

    /// A scheduled job for one member in one folder. "Now" is not one: it runs at once, outside the
    /// calendar (`CrewCalendarMonitor.runNow`); asked for here, it is due this minute.
    func job(agent: String, task: String, folder: String, now: Date, calendar: Calendar) -> CrewJob {
        let minute = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        let day = calendar.startOfDay(for: now)
        switch self {
        case .now:
            return CrewJob(agent: agent, task: task, folder: folder, repeats: .once, first: minute)
        case .tonight:
            let tonight = calendar.date(bySettingHour: Self.tonightHour, minute: 0, second: 0, of: day) ?? minute
            return CrewJob(agent: agent, task: task, folder: folder, repeats: .once, first: tonight)
        case .weekdays:
            // From the next morning it can make, so the first run is not one already missed.
            var morning = calendar.date(bySettingHour: Self.morningHour, minute: 0, second: 0, of: day) ?? minute
            if morning <= now { morning = calendar.date(byAdding: .day, value: 1, to: morning) ?? morning }
            return CrewJob(agent: agent, task: task, folder: folder, repeats: .weekdays, first: morning)
        }
    }

    /// What the row says once the job is given: "Starting now", "Tonight at 22:00", "Weekdays at 09:00".
    var confirmation: String {
        switch self {
        case .now: "Starting now"
        case .tonight: "Tonight at \(Self.tonightHour):00"
        case .weekdays: "Every weekday at 0\(Self.morningHour):00"
        }
    }
}
