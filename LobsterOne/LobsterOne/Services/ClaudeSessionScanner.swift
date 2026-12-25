import AppKit
import Combine
import Foundation

/// Scans ~/.claude/projects/ for session JSONL files, extracts token usage and
/// subagent hierarchy, and uploads enriched session data to the Robocog backend.
/// Mirrors the CodexSessionScanner pattern but uses structured session import
/// instead of OTel metrics forwarding.
///
/// This half decides when to scan and sends what a scan found; `ClaudeSessionStore` does the
/// reading, off the main thread.
@MainActor
final class ClaudeSessionScanner: ObservableObject {
    let activeInterval: TimeInterval = Constants.scannerActiveInterval
    let idleInterval: TimeInterval = Constants.scannerIdleInterval

    private let activityMonitor: ActivityMonitor
    private let clientPolicy: ClientPolicyService
    private let ingestURL: String
    private let session: URLSession
    private let store: ClaudeSessionStore
    /// Whether Claude Code is connected to LobsterOne (our key is in its settings). Checked
    /// before every scan, so disconnecting stops uploads within a minute and they stay stopped
    /// across restarts, however the scanner was started.
    private let isConnected: () -> Bool

    private var apiKey: String?
    private var timer: Timer?
    private var cancellable: AnyCancellable?
    private var quitObserver: NSObjectProtocol?
    private var username: String?
    private var skippingDisconnected = false
    private var isStarted = false
    /// The scan on its way or the last one. Scans run one after another.
    private var current: Task<Void, Never>?
    /// Ends the scan that is reading now.
    private var reading: ClaudeSessionStore.StopFlag?

    /// How much of a long read is done, 0 to 1: the first scan, or everything again. Nil the rest
    /// of the time. Nothing is sent before it is over, so no total is ever half a history.
    @Published private(set) var historyProgress: Double?

    init(
        activityMonitor: ActivityMonitor = ActivityMonitor(),
        clientPolicy: ClientPolicyService? = nil,
        ingestURL: String = Constants.ingestURL,
        session: URLSession = .shared,
        projectsDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects"),
        cachePath: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LobsterOne/claude-scanner-cache.json"),
        isConnected: @escaping () -> Bool = { ConfigService().readAPIKey() != nil }
    ) {
        self.activityMonitor = activityMonitor
        self.clientPolicy = clientPolicy ?? ClientPolicyService()
        self.ingestURL = ingestURL
        self.session = session
        self.store = ClaudeSessionStore(projectsDir: projectsDir, cachePath: cachePath)
        self.isConnected = isConnected
    }

    func start(apiKey: String) {
        self.apiKey = apiKey
        self.username = NSUserName()
        isStarted = true

        cancellable = activityMonitor.$isSleeping
            .dropFirst()
            .sink { [weak self] isSleeping in
                guard let self else { return }
                if isSleeping {
                    self.timer?.invalidate()
                    self.timer = nil
                } else {
                    self.scanAndScheduleNext()
                }
            }
        if quitObserver == nil {
            quitObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reading?.raise()
                    self?.store.saveAndWait()
                }
            }
        }

        scanAndScheduleNext()
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        cancellable?.cancel()
        cancellable = nil
        apiKey = nil
        reading?.raise()
        Task { await store.saveNow() }
    }

    /// Clear the scan cache and immediately re-scan all session files.
    /// The next upload will re-import everything, recalculating cost estimates.
    func forceRescan() async {
        reading?.raise()
        await enqueue {
            await self.store.clear()
            await self.scan()
            await self.store.saveNow()
        }.value
    }

    // MARK: - Scan Cycle

    private func scanAndScheduleNext() {
        enqueue {
            guard self.isStarted else { return }
            await self.scan()
            self.scheduleNext()
        }
    }

    @discardableResult
    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let task = Task { @MainActor [current] in
            await current?.value
            await work()
        }
        current = task
        return task
    }

    func scan() async {
        guard isConnected() else {
            if !skippingDisconnected {
                DebugLog.shared.log("[ClaudeScanner] Claude Code isn't connected; nothing is sent until it is")
                skippingDisconnected = true
            }
            return
        }
        skippingDisconnected = false

        let flag = ClaudeSessionStore.StopFlag()
        reading = flag
        defer {
            reading = nil
            if historyProgress != nil { historyProgress = nil }
        }
        let found = await store.scan(username: username, stop: flag) { [weak self] progress in
            Task { @MainActor [weak self] in
                // One that lands after the scan is over has nothing left to say.
                if let self, self.reading === flag { self.historyProgress = progress }
            }
        }
        guard let found, !found.sessions.isEmpty else { return }

        // Asked again: a long read leaves time to disconnect or sign out.
        var accepted = false
        if let apiKey, isConnected() {
            accepted = await uploadSessions(found.sessions, apiKey: apiKey)
        }
        await store.uploaded(found, accepted: accepted)
    }

    // MARK: - Incremental File Parsing

    /// Reads a session's own file. Lines copied from the session it was forked from carry that
    /// session's id; they are its work, already counted under its name, and are left out here.
    /// `onPiece` and the answer are `parseFile`'s.
    @discardableResult
    nonisolated static func parseSession(url: URL, id: String, state: inout ClaudeFileState,
                                         onPiece: (Int) -> Bool = { _ in true }) -> Bool {
        guard parseFile(url: url, state: &state, own: state.countsEveryLine == true ? nil : id, onPiece: onPiece) else { return false }
        if state.sessionId == nil, state.countsEveryLine != true, state.parsedBytes > 0 {
            // Not one line under the file's own id: a layout this rule does not fit. Count it all
            // rather than lose it.
            state = ClaudeFileState()
            state.countsEveryLine = true
            guard parseFile(url: url, state: &state, onPiece: onPiece) else { return false }
        }
        if state.countsEveryLine == true, state.sessionId != nil { state.sessionId = id }
        return true
    }

    /// `own` is the id of the session the file belongs to; lines that name another are skipped.
    /// Nil counts every line, as for a background agent's file, whose lines name its parent.
    ///
    /// The log is read a piece at a time. `onPiece` is told each piece's length and says whether to
    /// go on; when it says no, the answer is false and `state` is half done, to be thrown away.
    @discardableResult
    nonisolated static func parseFile(url: URL, state: inout ClaudeFileState, own: String? = nil,
                                      onPiece: (Int) -> Bool = { _ in true }) -> Bool {
        // Taken before reading: lines written meanwhile make the log look changed to the next scan.
        let stamp = ClaudeLogStamp(path: url.path)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }
        defer { try? handle.close() }

        // If file was truncated/rewritten (smaller than where we left off), reset
        if let stamp, state.parsedBytes > stamp.size {
            state = ClaudeFileState()
        }

        // Read from where we left off
        var log = ClaudeLogPieces(handle, from: UInt64(max(0, state.parsedBytes)))
        guard !log.isAtEnd else { return true }
        let start = log.offset

        // Where each tool_use of this read is, for error attribution. By the id's hash: a long log
        // has a great many. Counted from the first call, whether or not that one is still held.
        var toolUses: [Int: Int] = [:]
        var dropped = 0

        func take(_ line: Data) {
            let events = ClaudeJSONLParser.parseLine(line)
            if let own, events.contains(where: { event in
                if case .metadata(let sessionId?, _, _, _, _) = event.kind { return sessionId != own }
                return false
            }) { return }

            for parsed in events {
                switch parsed.kind {
                case .assistantUsage(let model, let input, let output, let cacheRead, let cacheCreation, let cacheCreation1h):
                    state.inputTokens += input
                    state.outputTokens += output
                    state.cacheReadTokens += cacheRead
                    state.cacheCreationTokens += cacheCreation
                    state.cacheCreation1hTokens = (state.cacheCreation1hTokens ?? 0) + cacheCreation1h
                    if let model {
                        state.primaryModel = model
                        var record = state.modelUsage[model] ?? ModelTokenRecord()
                        record.inputTokens += input
                        record.outputTokens += output
                        record.cacheReadTokens += cacheRead
                        record.cacheCreationTokens += cacheCreation
                        record.cacheCreation1hTokens = (record.cacheCreation1hTokens ?? 0) + cacheCreation1h
                        record.messageCount += 1
                        state.modelUsage[model] = record
                    }
                    state.executionTurns += 1

                case .toolUse(let id, let name, let filePath, let timestamp):
                    let record = ToolCallRecord(toolName: name, isError: false, filePath: filePath, timestamp: timestamp)
                    if let id { toolUses[id.hashValue] = dropped + state.toolCalls.count }
                    state.toolCalls.append(record)
                    state.toolCallCount += 1
                    if let filePath, ["Write", "Edit"].contains(name) {
                        state.filesModified.insert(filePath)
                    }

                case .toolResult(let toolUseId, let isError):
                    if isError {
                        state.toolErrorCount += 1
                        // Match to the specific tool call by ID; one already dropped needs no mark
                        if let index = toolUses[toolUseId.hashValue] {
                            if index >= dropped { state.toolCalls[index - dropped].isError = true }
                        } else if let lastIdx = state.toolCalls.indices.last {
                            state.toolCalls[lastIdx].isError = true
                        }
                    }

                case .humanPrompt(let text, _):
                    if state.firstPrompt == nil {
                        state.firstPrompt = String(text.prefix(500))
                    }

                case .metadata(let sessionId, _, let timestamp, let gitBranch, let permissionMode):
                    if let sessionId, state.sessionId == nil {
                        state.sessionId = sessionId
                    }
                    if let timestamp, state.startedAt == nil {
                        state.startedAt = timestamp
                    }
                    if let gitBranch {
                        state.gitBranch = gitBranch
                    }
                    if permissionMode == "plan" {
                        state.planModeTurns += 1
                    }

                case .sessionTitle(let title):
                    state.sessionTitle = title

                case .entrypoint(let entrypoint):
                    if state.entrypoint == nil {
                        state.entrypoint = entrypoint
                    }
                }
            }
        }

        // Cap tool_calls array to prevent unbounded cache growth
        func dropOldToolCalls() {
            let extra = state.toolCalls.count - 500
            guard extra > 0 else { return }
            state.toolCalls.removeFirst(extra)
            dropped += extra
        }

        var more = true
        while more {
            let length = autoreleasepool { () -> Int in
                guard let lines = log.next() else { return 0 }
                ClaudeLogPieces.forEachLine(in: lines, take)
                dropOldToolCalls()
                return lines.count
            }
            more = length > 0
            if more, !onPiece(length) { return false }
        }

        state.filesModifiedCount = state.filesModified.count

        // Update file state
        if let stamp {
            state.mtimeUnixMs = stamp.mtimeUnixMs
            state.size = stamp.size
        }
        state.parsedBytes += Int64(log.offset - start)
        return true
    }

    // MARK: - Project Name Extraction

    /// Claude Code names a project folder after the path sessions started in, with every character
    /// that is not a letter or a digit turned into a dash.
    nonisolated static func dirName(for path: String) -> String {
        String(path.unicodeScalars.map { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) ? Character($0) : "-" })
    }

    /// The project folder name of the repository, for a folder named after one of Claude Code's own
    /// worktrees in it; any other name as it is.
    nonisolated static func repositoryDirName(from dirName: String) -> String {
        guard let range = dirName.range(of: Self.dirName(for: "/" + WorktreeScanner.folder + "/")), range.lowerBound > dirName.startIndex else {
            return dirName
        }
        return String(dirName[..<range.lowerBound])
    }

    /// The project folder name of the repository, for a folder named after a worktree in another
    /// tool's folder. Asks git, so nil once that checkout is gone; nil for every other folder,
    /// without reading anything.
    nonisolated static func toolWorktreeRepository(dirName: String, transcripts: [URL],
                                                   tools: [String: String] = WorktreeScanner.toolFolders()) -> String? {
        guard tools.keys.contains(where: { dirName.hasPrefix(Self.dirName(for: $0 + "/")) }),
              let transcript = transcripts.first(where: { $0.pathExtension == "jsonl" }),
              let cwd = WorktreeScanner.workingFolders(in: transcript, fromEnd: false).first,
              let repository = WorktreeScanner.repository(ofSession: cwd, tools: tools) else { return nil }
        // Git may have written the path through a link (`/tmp`); Claude Code names folders by the real one.
        // A guarded folder is not touched to find out.
        return Self.dirName(for: DiskAccess.standard().mayRead(repository) ? WorktreeScanner.resolved(repository) : repository)
    }

    nonisolated static func projectName(from dirName: String, username: String?) -> String {
        var name = dirName
        // Strip leading -Users-{username}- prefix
        if let username {
            let prefixes = ["-Users-\(username)-", "Users-\(username)-"]
            for prefix in prefixes {
                if name.hasPrefix(prefix) {
                    name = String(name.dropFirst(prefix.count))
                    break
                }
            }
        }
        // Convert remaining dashes to path separators for readability
        return name.isEmpty ? dirName : name
    }

    // MARK: - Import Item Builder

    nonisolated static func buildImportItem(
        state: ClaudeFileState, sessionId: String, parentSessionId: String?,
        isSubagent: Bool, projectName: String,
        subagentCount: Int, subagentTokens: Int,
        includeDetails: Bool = true
    ) -> SessionImportItem {
        // Without details (SessionDetailsPreference off), the prompt opening, title and file
        // paths stay on the Mac; tool names, counts and timings still go.
        let toolCalls: [ToolCallImportItem]? = state.toolCalls.isEmpty ? nil : state.toolCalls.map {
            ToolCallImportItem(tool_name: $0.toolName, is_error: $0.isError,
                               file_path: includeDetails ? $0.filePath : nil, timestamp: $0.timestamp)
        }
        let modelUsage: [ModelUsageImportItem]? = state.modelUsage.isEmpty ? nil : state.modelUsage.map { (model, record) in
            ModelUsageImportItem(
                model: model,
                input_tokens: record.inputTokens, output_tokens: record.outputTokens,
                cache_read_tokens: record.cacheReadTokens, cache_creation_tokens: record.cacheCreationTokens,
                message_count: record.messageCount,
                cache_creation_1h_tokens: record.cacheCreation1hTokens ?? 0
            )
        }
        return SessionImportItem(
            session_id: sessionId,
            parent_session_id: parentSessionId,
            is_subagent: isSubagent,
            project_path: projectName,
            started_at: state.startedAt,
            input_tokens: state.inputTokens,
            output_tokens: state.outputTokens,
            cache_read_tokens: state.cacheReadTokens,
            cache_creation_tokens: state.cacheCreationTokens,
            subagent_count: subagentCount,
            subagent_tokens: subagentTokens,
            first_prompt: includeDetails ? state.firstPrompt.map { String($0.prefix(500)) } : nil,
            session_title: includeDetails ? state.sessionTitle : nil,
            git_branch: state.gitBranch,
            primary_model: state.primaryModel,
            tool_call_count: state.toolCallCount,
            tool_error_count: state.toolErrorCount,
            files_modified_count: state.filesModifiedCount,
            plan_mode_turns: state.planModeTurns,
            execution_turns: state.executionTurns,
            tool_calls: toolCalls,
            model_usage: modelUsage,
            entrypoint: state.entrypoint,
            cache_creation_1h_tokens: state.cacheCreation1hTokens ?? 0
        )
    }

    // MARK: - API Upload

    @discardableResult
    private func uploadSessions(_ sessions: [SessionImportItem], apiKey: String) async -> Bool {
        if clientPolicy.current.level == .block {
            DebugLog.shared.log("[ClaudeScanner] Skipping upload: client policy is block")
            return false
        }
        var allSucceeded = true
        // The server takes each session once per request and refuses the whole batch otherwise.
        let sessions = Self.unique(sessions)
        // Send in batches of 500
        for batchStart in stride(from: 0, to: sessions.count, by: 500) {
            let batchEnd = min(batchStart + 500, sessions.count)
            let batch = Array(sessions[batchStart..<batchEnd])
            let payload = SessionImportPayload(sessions: batch)

            guard let body = await store.encode(payload) else {
                DebugLog.shared.log("[ClaudeScanner] Failed to encode payload")
                continue
            }

            guard let url = URL(string: "\(ingestURL)/v1/import/sessions") else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.httpBody = body

            do {
                let (responseData, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if !(200..<300).contains(status) {
                    // Not taken: the sessions stay marked as changed and go again on the next scan.
                    let said = String(data: responseData.prefix(200), encoding: .utf8) ?? ""
                    DebugLog.shared.log("[ClaudeScanner] Upload refused — HTTP \(status) \(said)")
                    allSucceeded = false
                } else if let result = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any] {
                    let imported = result["imported_sessions"] as? Int ?? 0
                    DebugLog.shared.log("[ClaudeScanner] Uploaded batch — HTTP \(status), imported=\(imported)")
                } else {
                    DebugLog.shared.log("[ClaudeScanner] Uploaded batch — HTTP \(status)")
                }
            } catch {
                DebugLog.shared.log("[ClaudeScanner] Upload failed: \(error.localizedDescription)")
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    /// One item per session id, the later one winning, in the order they first appeared.
    nonisolated static func unique(_ sessions: [SessionImportItem]) -> [SessionImportItem] {
        var order: [String] = []
        var latest: [String: SessionImportItem] = [:]
        for session in sessions {
            if latest[session.session_id] == nil { order.append(session.session_id) }
            latest[session.session_id] = session
        }
        return order.compactMap { latest[$0] }
    }

    // MARK: - Cache Persistence

    /// An older cache counted cache writes without their lifetime. It is emptied, keeping the
    /// worktree projects, so every session still on disk is read again and re-sent with the
    /// split; the server keeps the higher cost of the two uploads.
    nonisolated static func upgraded(_ cache: ClaudeScannerCache) -> ClaudeScannerCache {
        guard (cache.version ?? 1) < ClaudeScannerCache.currentVersion else { return cache }
        return ClaudeScannerCache(worktreeProjects: cache.worktreeProjects)
    }

    // MARK: - Timer Scheduling

    private func scheduleNext() {
        timer?.invalidate()
        guard isStarted, !activityMonitor.isSleeping else { return }
        let interval = activityMonitor.isIdle() ? idleInterval : activeInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.scanAndScheduleNext()
            }
        }
    }
}
