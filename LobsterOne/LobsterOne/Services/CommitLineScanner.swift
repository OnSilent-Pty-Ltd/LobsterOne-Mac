import Combine
import Foundation

/// Every few minutes, counts the lines in new commits Claude Code made and sends the two totals.
/// `CommitLineCounter` does the reading, off the main thread.
@MainActor
final class CommitLineScanner {
    /// Often enough that a worktree is still there when its commits are read.
    static let interval: TimeInterval = 300

    private let activityMonitor: ActivityMonitor
    private let clientPolicy: ClientPolicyService
    private let ingestURL: String
    private let session: URLSession
    private let projectsDir: URL
    private let statePath: URL
    /// Checked before every scan and again before sending, as `ClaudeSessionScanner` does.
    private let isConnected: () -> Bool
    private let defaults: UserDefaults
    /// Told after each scan which guarded folders are left out.
    var onFolders: (CommitFolders) -> Void = { _ in }

    private var apiKey: String?
    private var timer: Timer?
    private var cancellable: AnyCancellable?
    private var isScanning = false

    init(
        activityMonitor: ActivityMonitor,
        clientPolicy: ClientPolicyService,
        ingestURL: String = Constants.ingestURL,
        session: URLSession = .shared,
        projectsDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects"),
        statePath: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LobsterOne/commit-lines.json"),
        isConnected: @escaping () -> Bool = { ConfigService().readAPIKey() != nil },
        defaults: UserDefaults = .standard
    ) {
        self.activityMonitor = activityMonitor
        self.clientPolicy = clientPolicy
        self.ingestURL = ingestURL
        self.session = session
        self.projectsDir = projectsDir
        self.statePath = statePath
        self.isConnected = isConnected
        self.defaults = defaults
    }

    func start(apiKey: String) {
        self.apiKey = apiKey
        cancellable = activityMonitor.$isSleeping.dropFirst().sink { [weak self] isSleeping in
            guard !isSleeping else { return }
            Task { @MainActor in await self?.scan() }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.scan() }
        }
        Task { await scan() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancellable = nil
        apiKey = nil
        onFolders(CommitFolders())
    }

    /// The person read what is sent and agreed. The scan that follows is what makes macOS ask.
    func allowFolders() async {
        if CommitFolders.allowedAt(defaults) == nil { defaults.set(Date(), forKey: CommitFolders.allowedKey) }
        while isScanning { try? await Task.sleep(for: .milliseconds(100)) }
        await scan()
    }

    func scan() async {
        guard !isScanning, !activityMonitor.isSleeping, apiKey != nil else { return }
        guard isConnected() else {
            onFolders(CommitFolders())
            return
        }
        isScanning = true
        defer { isScanning = false }

        // The first run starts from now: earlier lines were counted by Claude Code.
        let before = load() ?? CommitLinesState(since: Date())
        let (projects, access) = (projectsDir, CommitFolders.access(defaults))
        let guardedSince = CommitFolders.allowedAt(defaults).map { Calendar.current.startOfDay(for: $0) } ?? .distantPast
        let found = await Task.detached(priority: .utility) { () -> (deltas: [CommitLinesDelta], state: CommitLinesState, folders: CommitFolders)? in
            guard let git = WorktreeGit.find() else { return nil }
            let sessions = WorktreeScanner.sessions(projects: projects, now: Date())
            let folders = CommitFolders.find(sessions: sessions, access: access, now: Date())
            let counted = CommitLineCounter(git: git, access: access, guardedSince: guardedSince).scan(folders: sessions.keys.sorted(), state: before)
            return (counted.deltas, counted.state, folders)
        }.value
        guard let found, apiKey != nil else { return }
        onFolders(found.folders)
        if !found.deltas.isEmpty {
            guard let apiKey, isConnected(), await send(found.deltas, apiKey: apiKey) else { return }
        }
        save(found.state)
    }

    /// True when the server took them. Otherwise nothing is kept and the next scan finds them again.
    private func send(_ deltas: [CommitLinesDelta], apiKey: String) async -> Bool {
        guard clientPolicy.current.level != .block,
              let body = try? JSONSerialization.data(withJSONObject: CommitLinesPayload.build(deltas)),
              let url = URL(string: "\(ingestURL)/v1/metrics") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.httpBody = body
        do {
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DebugLog.shared.log("[CommitLines] Sent lines from \(deltas.count) commits: HTTP \(status)")
            return (200..<300).contains(status)
        } catch {
            DebugLog.shared.log("[CommitLines] Send failed: \(error.localizedDescription)")
            return false
        }
    }

    private func load() -> CommitLinesState? {
        (try? Data(contentsOf: statePath)).flatMap { try? JSONDecoder().decode(CommitLinesState.self, from: $0) }
    }

    private func save(_ state: CommitLinesState) {
        try? FileManager.default.createDirectory(at: statePath.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: statePath, options: .atomic)
    }
}
