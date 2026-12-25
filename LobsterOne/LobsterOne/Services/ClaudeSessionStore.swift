import Foundation

/// The reading half of the Claude scanner: finds the logs, counts what is new in them, and keeps
/// the counts on disk. All of it runs on one low-priority queue, never on the main thread.
nonisolated final class ClaudeSessionStore: @unchecked Sendable {
    /// The sessions whose tokens changed since the server last took them.
    struct Found: Sendable {
        var sessions: [SessionImportItem] = []
        /// The logs they were read from.
        fileprivate var logs: [String] = []
        /// They came out of a read long enough to show its progress.
        fileprivate var wasLong = false
    }

    /// Raised to end a scan early, from any thread.
    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var isRaised: Bool { lock.withLock { raised } }
        func raise() { lock.withLock { raised = true } }
    }

    /// How often every log is looked at, whatever the file system reported in between.
    static let fullCheckInterval: TimeInterval = 15 * 60
    /// A log written this lately is looked at by every scan. The file system reports a log that a
    /// program holds open only once it is closed.
    static let recentWindow: TimeInterval = 3600
    /// The cache is written when it changed, and then at most this often or once this much was
    /// read since; also after a forced rescan, on sign-out and on quit. A crash costs reading that much again.
    static let saveInterval: TimeInterval = 10 * 60
    static let saveAfterReading = 1 << 30
    /// More than this to read is worth showing progress for.
    static let longRead = 64 << 20

    private let projectsDir: URL
    private let cachePath: URL
    private let fullCheckInterval: TimeInterval
    private let saveInterval: TimeInterval
    private let changes: ClaudeLogChanges
    private let queue = DispatchQueue(label: "ai.lobsterone.claude-scanner", qos: .utility, autoreleaseFrequency: .workItem)

    // Touched only on `queue`.
    private var cache = ClaudeScannerCache()
    private var loaded = false
    private var unsaved = false
    private var lastSave = Date()
    private var readSinceSave = 0
    /// Nil until a scan of everything got to its end, and again after one that was cut short.
    private var lastFullCheck: Date?
    /// The logs of sessions found but not taken by the server.
    private var unsent: [String] = []

    init(projectsDir: URL, cachePath: URL,
         fullCheckInterval: TimeInterval = ClaudeSessionStore.fullCheckInterval,
         saveInterval: TimeInterval = ClaudeSessionStore.saveInterval) {
        self.projectsDir = projectsDir
        self.cachePath = cachePath
        self.fullCheckInterval = fullCheckInterval
        self.saveInterval = saveInterval
        changes = ClaudeLogChanges(folder: projectsDir)
    }

    // MARK: - From the main thread

    /// Reads what is new and returns the sessions to send. Nil when there is no projects folder, or
    /// when stopped; what was read by then is kept. `onProgress` gets the share read, 0 to 1, a
    /// percent at a time, and only for a long read.
    func scan(username: String?, stop: StopFlag, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Found? {
        await onQueue { self.look(username: username, stop: stop, onProgress: onProgress) }
    }

    /// What became of the sessions a scan found. Those not taken are found again by the next scan.
    func uploaded(_ found: Found, accepted: Bool) async {
        await onQueue {
            if accepted {
                for key in found.logs {
                    guard let state = self.cache.files[key], state.lastUploadedTokens != state.tokens else { continue }
                    self.cache.files[key]?.lastUploadedTokens = state.tokens
                    self.unsaved = true
                }
                self.unsent = []
            }
            if found.wasLong { self.save() } else { self.saveIfDue() }
        }
    }

    func encode(_ payload: SessionImportPayload) async -> Data? {
        await onQueue { try? JSONEncoder().encode(payload) }
    }

    /// Forgets every count, so the next scan reads and sends everything again.
    func clear() async {
        await onQueue {
            self.load()
            self.cache = ClaudeScannerCache(worktreeProjects: self.cache.worktreeProjects)
            self.lastFullCheck = nil
            self.unsent = []
            self.save()
        }
    }

    /// Writes what is not on disk yet.
    func saveNow() async {
        await onQueue { if self.unsaved { self.save() } }
    }

    /// The same, and holds the caller until it is done, for quitting. Raise the scan's flag first.
    /// Gives up after `seconds`: the cache on disk is then an older one, and still whole.
    func saveAndWait(seconds: TimeInterval = 2) {
        let done = DispatchSemaphore(value: 0)
        queue.async(qos: .userInitiated, flags: .enforceQoS) {
            if self.unsaved { self.save() }
            done.signal()
        }
        _ = done.wait(timeout: .now() + seconds)
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - Scanning

    private struct Log {
        let url: URL
        let stamp: ClaudeLogStamp?
        var key: String { url.path }

        init(_ url: URL) {
            self.url = url
            stamp = ClaudeLogStamp(path: url.path)
        }
    }

    private struct Session {
        /// A session's file is named after its id.
        let id: String
        let projectName: String
        let log: Log
        let agents: [Log]
    }

    /// A session to send, and the parts that do not come from its log.
    private struct Changed {
        let key: String
        let sessionId: String
        var parentSessionId: String?
        let projectName: String
        var subagentCount = 0
        var subagentTokens = 0
    }

    private func look(username: String?, stop: StopFlag, onProgress: (Double) -> Void) -> Found? {
        load()
        let checked = lastFullCheck
        // Until this scan gets to its end: one cut short leaves changes behind that were already reported.
        lastFullCheck = nil

        let fm = FileManager.default
        guard fm.fileExists(atPath: projectsDir.path) else { return nil }
        // Asked before looking, so whatever changes from here on comes with the next scan.
        var scope = changes.take()
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let now = Date()
        // As the listing writes it, which is how the cache names its files.
        let root = projectDirs.first?.deletingLastPathComponent().path ?? projectsDir.path
        if let checked, Self.isWithin(fullCheckInterval, of: checked, now: now) {
            let recent = Int64((now.timeIntervalSince1970 - Self.recentWindow) * 1000)
            for (key, state) in cache.files where state.mtimeUnixMs > recent { scope.add(path: key, under: root) }
            for key in unsent { scope.add(path: key, under: root) }
        } else {
            scope = .everything
        }

        let sessions = list(projectDirs, in: scope, username: username)
        var unread = 0
        for session in sessions {
            for log in [session.log] + session.agents { unread += unreadBytes(log) }
        }
        let isLong = unread >= Self.longRead
        var read = 0, percent = -1
        func onPiece(_ bytes: Int) -> Bool {
            read += bytes
            readSinceSave += bytes
            if isLong, min(read, unread) * 100 / unread > percent {
                percent = min(read, unread) * 100 / unread
                onProgress(Double(percent) / 100)
            }
            return !stop.isRaised
        }

        var changed: [Changed] = []
        for session in sessions {
            guard !stop.isRaised, let found = self.read(session, onPiece: onPiece) else { return nil }
            changed += found
            saveIfDue()
        }

        prune(in: scope, root: root)
        lastFullCheck = scope.isEverything ? now : checked
        unsent = changed.map(\.key)
        // With sessions to send, `uploaded` comes next and writes the cache then.
        if isLong, changed.isEmpty { save() } else { saveIfDue() }

        // Built last, so the person's choice about details is the one in force as they are sent.
        let includeDetails = SessionDetailsPreference.isEnabled()
        return Found(sessions: changed.compactMap { item in
            cache.files[item.key].map {
                ClaudeSessionScanner.buildImportItem(
                    state: $0, sessionId: item.sessionId, parentSessionId: item.parentSessionId,
                    isSubagent: item.parentSessionId != nil, projectName: item.projectName,
                    subagentCount: item.subagentCount, subagentTokens: item.subagentTokens,
                    includeDetails: includeDetails)
            }
        }, logs: unsent, wasLong: isLong)
    }

    /// The sessions in `scope`, each with its background agents' logs.
    private func list(_ projectDirs: [URL], in scope: ClaudeScanScope, username: String?) -> [Session] {
        let fm = FileManager.default
        var sessions: [Session] = []
        for projectDir in projectDirs where scope.includes(project: projectDir.lastPathComponent) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: projectDir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            // Find JSONL files in the project directory
            guard let jsonlFiles = try? fm.contentsOfDirectory(
                at: projectDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            // A session in a worktree counts toward its repository's project.
            let dirName = projectDir.lastPathComponent
            if cache.worktreeProjects?[dirName] == nil,
               let repository = ClaudeSessionScanner.toolWorktreeRepository(dirName: dirName, transcripts: jsonlFiles) {
                cache.worktreeProjects = (cache.worktreeProjects ?? [:]).merging([dirName: repository]) { $1 }
                unsaved = true
            }
            let projectName = ClaudeSessionScanner.projectName(
                from: cache.worktreeProjects?[dirName] ?? ClaudeSessionScanner.repositoryDirName(from: dirName), username: username)

            for jsonlFile in jsonlFiles where jsonlFile.pathExtension == "jsonl" {
                let sessionDir = jsonlFile.deletingPathExtension()
                guard scope.includes(project: dirName, session: sessionDir.lastPathComponent) else { continue }
                let subFiles = (try? fm.contentsOfDirectory(
                    at: sessionDir.appendingPathComponent("subagents"),
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
                sessions.append(Session(id: sessionDir.lastPathComponent, projectName: projectName, log: Log(jsonlFile),
                                        agents: subFiles.filter { $0.pathExtension == "jsonl" }.map(Log.init)))
            }
        }
        return sessions
    }

    /// Reads what is new in a session and its background agents, and returns the ones whose tokens
    /// changed since they were last sent. Nil when stopped on the way.
    private func read(_ session: Session, onPiece: (Int) -> Bool) -> [Changed]? {
        var state = cache.files[session.log.key] ?? ClaudeFileState()
        // A forked or resumed session starts as a copy of the one it came from, lines and id included.
        if let known = state.sessionId, known != session.id {
            // Read before forks were told apart, under the other session's name and
            // with its history counted in. Read it again from the top.
            state = ClaudeFileState()
        }

        // Parse new bytes if file changed
        if isNew(session.log, to: state) {
            guard ClaudeSessionScanner.parseSession(url: session.log.url, id: session.id, state: &state, onPiece: onPiece) else { return nil }
            keep(state, for: session.log.key)
        }

        guard let sessionId = state.sessionId, state.tokens > 0 else { return [] }

        var agents: [Changed] = []
        var subagentTokens = 0
        for log in session.agents {
            var subState = cache.files[log.key] ?? ClaudeFileState()
            if isNew(log, to: subState) {
                guard ClaudeSessionScanner.parseFile(url: log.url, state: &subState, onPiece: onPiece) else { return nil }
                keep(subState, for: log.key)
            }

            guard subState.tokens > 0 else { continue }
            subagentTokens += subState.tokens

            // Only include subagents whose tokens actually changed
            guard subState.tokens != subState.lastUploadedTokens else { continue }
            // Use filename as subagent ID — sessionId in JSONL is the parent's
            agents.append(Changed(key: log.key, sessionId: log.url.deletingPathExtension().lastPathComponent,
                                  parentSessionId: sessionId, projectName: session.projectName))
        }

        // Only upload main session if its tokens changed
        guard state.tokens != state.lastUploadedTokens else { return agents }
        return [Changed(key: session.log.key, sessionId: sessionId, projectName: session.projectName,
                        subagentCount: agents.count, subagentTokens: subagentTokens)] + agents
    }

    private func isNew(_ log: Log, to state: ClaudeFileState) -> Bool {
        guard let stamp = log.stamp else { return false }
        return stamp.mtimeUnixMs != state.mtimeUnixMs || stamp.size != state.size
    }

    private func unreadBytes(_ log: Log) -> Int {
        let state = cache.files[log.key] ?? ClaudeFileState()
        guard let stamp = log.stamp, isNew(log, to: state) else { return 0 }
        return Int(stamp.size >= state.parsedBytes ? stamp.size - state.parsedBytes : stamp.size)
    }

    private func keep(_ state: ClaudeFileState, for key: String) {
        guard cache.files[key] != state else { return }
        cache.files[key] = state
        unsaved = true
    }

    private func prune(in scope: ClaudeScanScope, root: String) {
        // Prune by file existence, NOT by age. Age-based pruning evicted
        // entries for >30d-old files that still exist on disk, so every scan
        // re-parsed them from byte 0 (lastUploadedTokens reset to 0) and
        // re-uploaded them — an infinite re-upload loop for old sessions.
        let fm = FileManager.default
        for key in cache.files.keys where scope.includes(path: key, under: root) && !fm.fileExists(atPath: key) {
            cache.files[key] = nil
            unsaved = true
        }
    }

    // MARK: - Cache Persistence

    private func load() {
        guard !loaded else { return }
        loaded = true
        lastSave = Date()
        // One that cannot be read is as good as none: everything is read and sent again, and the
        // server keeps one row for each session however often it is sent.
        guard let data = try? Data(contentsOf: cachePath),
              let decoded = try? JSONDecoder().decode(ClaudeScannerCache.self, from: data) else { return }
        cache = ClaudeSessionScanner.upgraded(decoded)
        if cache.version != decoded.version { save() }
    }

    private func saveIfDue() {
        guard unsaved || !FileManager.default.fileExists(atPath: cachePath.path) else { return }
        guard readSinceSave >= Self.saveAfterReading || !Self.isWithin(saveInterval, of: lastSave, now: Date()) else { return }
        save()
    }

    /// Writes the cache whole, beside the old one, and swaps them: a crash leaves one or the other.
    private func save() {
        lastSave = Date()
        readSinceSave = 0
        cache.lastScanUnixMs = Int64(lastSave.timeIntervalSince1970 * 1000)
        let dir = cachePath.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(cache), (try? data.write(to: cachePath, options: .atomic)) != nil else { return }
        unsaved = false
    }

    /// False as well for a date ahead of `now`, after the clock was set back.
    private static func isWithin(_ interval: TimeInterval, of date: Date, now: Date) -> Bool {
        (0..<interval).contains(now.timeIntervalSince(date))
    }
}
