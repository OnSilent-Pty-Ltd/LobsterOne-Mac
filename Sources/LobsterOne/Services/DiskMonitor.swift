import Combine
import Foundation

/// Holds what the Disk window shows: the worktrees (through `WorktreeMonitor`), scratch folders, old
/// tool versions, orphaned build folders, stale npx tools, and how much the session history takes. Scans off the main thread, sizes after.
@MainActor
final class DiskMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600

    let worktrees: WorktreeMonitor
    /// Everything but the worktrees; nil until the first scan.
    @Published private(set) var items: [DiskItem]?
    /// `~/.claude/projects`. Shown, never cleared: it is the person's record, and Claude Code expires it itself.
    @Published private(set) var historyBytes: Int?
    @Published private(set) var isRefreshing = false
    /// Items being cleared now, by path.
    @Published private(set) var clearing: Set<String> = []
    /// Why items from the last clearing are still here; cleared by the next one.
    @Published private(set) var kept: [String] = []

    private let claudeDirectory: URL
    private let places: DiskScanner.Places
    private let now: () -> Date
    private var scannedAt: Date?
    /// Sizes by path, good while the item's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]
    private var forwarding: AnyCancellable?

    init(worktrees: WorktreeMonitor? = nil, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
         places: DiskScanner.Places = DiskScanner.Places(),
         now: @escaping () -> Date = Date.init) {
        let worktrees = worktrees ?? WorktreeMonitor()
        self.worktrees = worktrees
        self.claudeDirectory = claudeDirectory
        self.places = places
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
        if isMeasured { DiskAlertNotifier.check(safeBytes: safeBytes) }
    }

    /// The person read why and pressed Continue: guarded folders may be looked at from now on.
    func allowAccess() async {
        await worktrees.allowAccess()
        await refreshItems(ifOlderThan: 0)
    }

    /// What one press of "Clear everything safe" would free.
    var safeBytes: Int { WorktreeSnapshot.bytes(worktrees.snapshot?.merged ?? []) + Self.bytes(clearable) }

    private func refreshItems(ifOlderThan maxAge: TimeInterval) async {
        guard !isRefreshing, clearing.isEmpty else { return }
        let current = now()
        if let scannedAt, current.timeIntervalSince(scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, places) = (claudeDirectory, places)
        var fresh = await Task.detached(priority: .utility) {
            DiskScanner.scan(places: places, claudeDirectory: claudeDirectory, now: current)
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
        let (claudeDirectory, places, current) = (claudeDirectory, places, now())
        var problems: [String] = []
        for item in chosen {
            let problem = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try DiskScanner.remove(item, places: places, claudeDirectory: claudeDirectory, now: current)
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

    /// Everything the window calls safe: merged worktrees and every clearable item.
    func clearSafe() async {
        let items = clearable
        await worktrees.remove(worktrees.snapshot?.merged ?? [])
        await clear(items)
    }
}
