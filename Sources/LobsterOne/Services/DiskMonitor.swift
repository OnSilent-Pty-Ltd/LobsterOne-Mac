import Combine
import Foundation

/// Holds what the Disk window shows: the worktrees (through `WorktreeMonitor`), scratch folders, old
/// tool versions, and how much the session history takes. Scans off the main thread, sizes after.
@MainActor
final class DiskMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600

    let worktrees: WorktreeMonitor
    /// Scratch folders and tool versions; nil until the first scan.
    @Published private(set) var items: [DiskItem]?
    /// `~/.claude/projects`. Shown, never cleared: it is the person's record, and Claude Code expires it itself.
    @Published private(set) var historyBytes: Int?
    @Published private(set) var isRefreshing = false
    /// Items being cleared now, by path.
    @Published private(set) var clearing: Set<String> = []
    /// Why items from the last clearing are still here; cleared by the next one.
    @Published private(set) var kept: [String] = []

    private let claudeDirectory: URL
    private let scratchRoot: String
    private let stores: [DiskScanner.VersionStore]
    private let now: () -> Date
    private var scannedAt: Date?
    /// Sizes by path, good while the item's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]
    private var forwarding: AnyCancellable?

    init(worktrees: WorktreeMonitor? = nil, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
         scratchRoot: String = DiskScanner.defaultScratchRoot, stores: [DiskScanner.VersionStore] = DiskScanner.defaultStores(),
         now: @escaping () -> Date = Date.init) {
        let worktrees = worktrees ?? WorktreeMonitor()
        self.worktrees = worktrees
        self.claudeDirectory = claudeDirectory
        self.scratchRoot = scratchRoot
        self.stores = stores
        self.now = now
        // Views watch this one object; a change in the worktrees is a change here.
        forwarding = worktrees.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func items(_ kind: DiskItem.Kind) -> [DiskItem] { (items ?? []).filter { $0.kind == kind } }
    var clearable: [DiskItem] { (items ?? []).filter { $0.state == .clearable } }
    /// True once the worktrees, every item and the history have a size.
    var isMeasured: Bool {
        (worktrees.snapshot?.isMeasured ?? false) && items?.allSatisfy { $0.bytes != nil } == true && historyBytes != nil
    }

    static func bytes(_ items: [DiskItem]) -> Int { items.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// The popover came into view.
    func menuOpened() async {
        await refresh(ifOlderThan: Self.minimumInterval)
    }

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        async let trees: Void = worktrees.refresh(ifOlderThan: maxAge)
        await refreshItems(ifOlderThan: maxAge)
        await trees
    }

    private func refreshItems(ifOlderThan maxAge: TimeInterval) async {
        guard !isRefreshing, clearing.isEmpty else { return }
        let current = now()
        if let scannedAt, current.timeIntervalSince(scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, scratchRoot, stores) = (claudeDirectory, scratchRoot, stores)
        var fresh = await Task.detached(priority: .utility) {
            DiskScanner.scratch(root: scratchRoot, claudeDirectory: claudeDirectory, now: current) + DiskScanner.versions(stores: stores)
        }.value
        for index in fresh.indices {
            if let known = sizes[fresh[index].path], known.lastUsed == fresh[index].lastUsed { fresh[index].bytes = known.bytes }
        }
        items = fresh
        scannedAt = current
        for item in fresh where item.bytes == nil {
            let path = item.path
            let bytes = await Task.detached(priority: .utility) { DiskScanner.size(of: path) }.value
            sizes[path] = (item.lastUsed, bytes)
            if let index = items?.firstIndex(where: { $0.path == path }) { items?[index].bytes = bytes }
        }
        let projects = claudeDirectory.appendingPathComponent("projects").path
        historyBytes = await Task.detached(priority: .utility) { WorktreeScanner.size(of: projects) }.value
    }

    /// Deletes each item that is still clearable, then scans again. Only ever started by the person.
    func clear(_ chosen: [DiskItem]) async {
        guard clearing.isEmpty, !chosen.isEmpty else { return }
        clearing = Set(chosen.map(\.path))
        kept = []
        let (claudeDirectory, scratchRoot, stores, current) = (claudeDirectory, scratchRoot, stores, now())
        var problems: [String] = []
        for item in chosen {
            let problem = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try DiskScanner.remove(item, scratchRoot: scratchRoot, claudeDirectory: claudeDirectory, stores: stores, now: current)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let problem {
                problems.append("\(item.title): \(problem)")
                DebugLog.shared.log("Disk: kept \(item.kind.rawValue) \(item.title): \(problem)")
            } else {
                DebugLog.shared.log("Disk: cleared \(item.kind.rawValue) \(item.title)")
                sizes[item.path] = nil
            }
            clearing.remove(item.path)
        }
        clearing = []
        kept = problems
        await refreshItems(ifOlderThan: 0)
    }

    /// Everything the window calls safe: merged worktrees, idle scratch folders, old versions.
    func clearSafe() async {
        let items = clearable
        await worktrees.remove(worktrees.snapshot?.merged ?? [])
        await clear(items)
    }
}
