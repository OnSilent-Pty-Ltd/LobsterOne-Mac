import Combine
import Foundation

/// Keeps the GitHub Actions figures for the Infra page. Off until switched on in Settings.
/// The calls are free, but each refresh starts several `gh` runs, so it asks only when the
/// page is opened and the figures are a quarter of an hour old, or on Refresh.
@MainActor
final class ActionsMonitor: ObservableObject {
    static let enabledKey = "githubActionsEnabled"
    static let menuOpenInterval: TimeInterval = 15 * 60
    static let manualRefreshInterval: TimeInterval = 60

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled { Task { await refreshNow() } } else { reset() }
        }
    }
    @Published private(set) var snapshot: ActionsSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var error: ActionsError?

    private let fetcher: ActionsFetcher
    private let defaults: UserDefaults
    private let cacheURL: URL?
    private let now: () -> Date
    private var lastAttempt: Date?

    init(api: any GitHubReading = GitHubCLI(runner: AWSProcessRunner()),
         defaults: UserDefaults = .standard,
         cacheURL: URL? = ActionsMonitor.defaultCacheURL,
         now: @escaping () -> Date = Date.init) {
        self.fetcher = ActionsFetcher(api: api)
        self.defaults = defaults
        self.cacheURL = cacheURL
        self.now = now
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        self.snapshot = isEnabled ? cacheURL.flatMap(Self.load) : nil
    }

    /// The organizations to show: only from a reading of the current month.
    var orgs: [ActionsOrgUsage] {
        guard isEnabled, let snapshot, snapshot.month == CostMath.month(now()) else { return [] }
        return snapshot.orgs
    }

    func menuOpened() async { await refresh(ifOlderThan: Self.menuOpenInterval) }

    func refresh(ifOlderThan maxAge: TimeInterval) async {
        guard isEnabled, !isRefreshing else { return }
        let current = now()
        let snapshotIsCurrent = snapshot?.month == CostMath.month(current)
        let lastSent = [snapshotIsCurrent ? snapshot?.fetchedAt : nil, lastAttempt].compactMap { $0 }.max()
        if let lastSent, current.timeIntervalSince(lastSent) < maxAge { return }
        await fetch(now: current)
    }

    func refreshNow() async {
        guard isEnabled, !isRefreshing else { return }
        await fetch(now: now())
    }

    /// Forgets everything fetched, for switching off or signing out. The switch itself stays.
    func reset() {
        snapshot = nil
        error = nil
        lastAttempt = nil
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
    }

    #if DEBUG
    /// Sample mode: a month's figures in place. Nothing is fetched while it is on.
    func showSample(_ snapshot: ActionsSnapshot) {
        self.snapshot = snapshot
        error = nil
    }
    #endif

    private func fetch(now current: Date) async {
        if SampleData.isOn { return }
        isRefreshing = true
        lastAttempt = current
        defer { isRefreshing = false }
        do {
            let fresh = try await fetcher.fetch(now: current)
            // Switched off while the answer was on its way.
            guard isEnabled else { return }
            snapshot = fresh
            error = nil
            if let cacheURL { Self.save(fresh, to: cacheURL) }
        } catch {
            guard isEnabled else { return }
            self.error = (error as? ActionsError) ?? .other("GitHub usage couldn't be read.")
        }
    }

    // MARK: - Cache

    nonisolated static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LobsterOne", isDirectory: true)
            .appendingPathComponent("github-actions.json")
    }

    private static func load(_ url: URL) -> ActionsSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ActionsSnapshot.self, from: data)
    }

    /// Written to a 0600 temp file and renamed over the cache, as the AWS figures are.
    private static func save(_ snapshot: ActionsSnapshot, to url: URL) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(temp.path, url.path) != 0 { try? fm.removeItem(at: temp) }
    }
}

/// Plain-language wording for each GitHub error, with the one thing to do next.
nonisolated enum ActionsErrorCopy {
    static let installCLI = URL(string: "https://cli.github.com")!
    static let billing = URL(string: "https://github.com/settings/billing")!

    struct Info: Equatable, Sendable {
        let title: String
        let detail: String
        var command: String? = nil
        var link: URL? = nil
    }

    static func describe(_ error: ActionsError) -> Info {
        switch error {
        case .cliMissing:
            Info(title: "GitHub usage needs the GitHub CLI",
                 detail: "LobsterOne reads GitHub through the gh command, which isn't installed on this Mac.",
                 link: installCLI)
        case .needsSignIn:
            Info(title: "Sign in to the GitHub CLI",
                 detail: "Run gh auth login in Terminal and the usage comes back on its own.",
                 command: "gh auth login")
        case .noOrganizations:
            Info(title: "No organization billing to show",
                 detail: "GitHub shares Actions usage only with an organization's owners and billing managers.")
        case .network:
            Info(title: "Couldn't reach GitHub",
                 detail: "Check your internet connection. Usage will update next time you open this.")
        case .other(let message):
            Info(title: "Couldn't load GitHub usage", detail: message)
        }
    }
}
