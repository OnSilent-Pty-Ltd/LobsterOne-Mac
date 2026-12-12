import Combine
import Foundation

/// "Keep this Mac fast": what Spotlight indexes where agents work, what Time Machine backs up that
/// a build brings back, and which repositories iCloud uploads. Looks off the main thread; every
/// change is the person's own press, except skipping new rebuildable folders, which they turn on.
@MainActor
final class MacSpeedMonitor: ObservableObject {
    static let autoSkipKey = "macSpeed.backups.autoSkip"

    @Published private(set) var spotlight: [SpotlightGuard.Folder]?
    /// Spotlight's share of a core when last looked.
    @Published private(set) var spotlightCPU: Double?
    @Published private(set) var backups: [BackupGuard.Folder]?
    @Published private(set) var timeMachineSetUp = true
    @Published private(set) var icloud: [ICloudCheck.Repository]?
    /// Paths a change is being made to now.
    @Published private(set) var changing: Set<String> = []
    @Published private(set) var problem: String?
    @Published private(set) var isRefreshing = false

    let defaults: UserDefaults
    private let claudeDirectory: URL
    private var sizes: [String: Int] = [:]

    init(claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, defaults: UserDefaults = .standard) {
        self.claudeDirectory = claudeDirectory
        self.defaults = defaults
    }

    #if DEBUG
    /// For the render test: a repository in a synced folder, which a Mac without the setting cannot show.
    func showSynced(_ repositories: [ICloudCheck.Repository]) { icloud = repositories }
    #endif

    var autoSkip: Bool {
        get { defaults.bool(forKey: Self.autoSkipKey) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Self.autoSkipKey)
            if newValue { Task { await skipAll() } }
        }
    }

    // MARK: Totals for the cards

    var indexedTotal: Int? {
        guard let spotlight, spotlight.allSatisfy({ $0.indexed != nil }) else { return nil }
        return spotlight.reduce(0) { $0 + ($1.indexed ?? 0) }
    }

    /// What is still backed up that need not be.
    var backupBytes: Int? {
        guard let backups else { return nil }
        let open = backups.filter { !$0.skipped }
        guard open.allSatisfy({ $0.bytes != nil }) else { return nil }
        return open.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    // MARK: Looking

    /// When the last look finished.
    @Published private(set) var lookedAt: Date?

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        guard !isRefreshing else { return }
        if let lookedAt, Date().timeIntervalSince(lookedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, access) = (claudeDirectory, DiskAccess.standard(defaults: defaults))
        let looked = await Task.detached(priority: .utility) { () -> ([SpotlightGuard.Folder], [BackupGuard.Folder], [ICloudCheck.Repository], Bool, Double) in
            let folders = WorktreeScanner.sessions(projects: claudeDirectory.appendingPathComponent("projects"), now: Date()).keys
            let repositories = ICloudCheck.repositories(sessionFolders: folders, access: access)
            let icloud = ICloudCheck.synced(sessionFolders: folders, roots: ICloudCheck.syncedRoots())
            return (SpotlightGuard.folders(repositories: repositories), BackupGuard.scan(repositories: repositories), icloud,
                    BackupGuard.isSetUp(), SpotlightGuard.cpu())
        }.value
        let known = Dictionary((spotlight ?? []).map { ($0.id, $0.indexed) }, uniquingKeysWith: { a, _ in a })
        spotlight = looked.0.map { folder in
            var folder = folder
            folder.indexed = known[folder.id] ?? nil
            return folder
        }
        backups = looked.1.map { folder in
            var folder = folder
            folder.bytes = sizes[folder.path]
            return folder
        }
        icloud = looked.2
        timeMachineSetUp = looked.3
        spotlightCPU = looked.4
        if autoSkip { await skipAll() }
        await count()
        await measure()
        lookedAt = Date()
    }

    /// How many files Spotlight holds in each folder, one folder at a time.
    private func count(only ids: Set<String>? = nil) async {
        for folder in spotlight ?? [] where ids?.contains(folder.id) ?? true {
            let paths = folder.paths
            let indexed = await Task.detached(priority: .utility) { paths.compactMap(SpotlightGuard.indexed).reduce(0, +) }.value
            if let index = spotlight?.firstIndex(where: { $0.id == folder.id }) { spotlight?[index].indexed = indexed }
        }
    }

    /// Sizes of the rebuildable folders; slow for a big `node_modules`, so one at a time and remembered.
    private func measure() async {
        for folder in backups ?? [] where folder.bytes == nil {
            let path = folder.path
            let bytes = await Task.detached(priority: .utility) { WorktreeScanner.size(of: path) }.value
            sizes[path] = bytes
            if let index = backups?.firstIndex(where: { $0.path == path }) { backups?[index].bytes = bytes }
        }
    }

    // MARK: What the person starts

    /// Opens Search Privacy with the folders shown in Finder, then counts them again a little later
    /// and once more after that, so a folder the person added shows as left out without a press.
    func leaveOut(_ folders: [SpotlightGuard.Folder]) {
        SpotlightGuard.openSearchPrivacy(showing: folders.flatMap(\.paths))
        DebugLog.shared.log("Speed: opened Search Privacy for \(folders.map(\.title).joined(separator: ", "))")
        let ids = Set(folders.map(\.id))
        Task { [weak self] in
            for wait in [30, 90, 240] {
                try? await Task.sleep(for: .seconds(wait))
                guard let self else { return }
                await self.count(only: ids)
            }
        }
    }

    /// Counts the folders again now.
    func recount() async {
        spotlightCPU = await Task.detached(priority: .utility) { SpotlightGuard.cpu() }.value
        await count()
    }

    func setBackup(_ group: BackupGuard.Group, skipped: Bool) async {
        await setBackup((backups ?? []).filter { $0.group == group && $0.skipped != skipped }, skipped: skipped)
    }

    func skipAll() async {
        await setBackup((backups ?? []).filter { !$0.skipped }, skipped: true)
    }

    private func setBackup(_ folders: [BackupGuard.Folder], skipped: Bool) async {
        guard !folders.isEmpty else { return }
        let paths = folders.map(\.path)
        changing.formUnion(paths)
        defer { changing.subtract(paths) }
        let done = await Task.detached(priority: .userInitiated) { () -> [String: Bool] in
            var done: [String: Bool] = [:]
            for path in paths {
                BackupGuard.set(path, skipped: skipped)
                done[path] = BackupGuard.isSkipped(path)
            }
            return done
        }.value
        let missed = done.filter { $0.value != skipped }.count
        problem = missed == 0 ? nil : "Time Machine did not take \(missed) of them. Try again, or check Time Machine in System Settings."
        DebugLog.shared.log("Speed: Time Machine \(skipped ? "skips" : "backs up") \(paths.count - missed) folders")
        for (path, now) in done {
            if let index = backups?.firstIndex(where: { $0.path == path }) { backups?[index].skipped = now }
        }
    }
}
