import Combine
import Foundation

/// Holds the latest worktree scan for the popover card and the Worktrees window. Scans off the main
/// thread, then measures sizes one worktree at a time, since walking a `node_modules` is slow.
@MainActor
final class WorktreeMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600
    /// The switch for removing merged worktrees without being asked each time. Off unless the person turns it on.
    nonisolated static let autoRemoveKey = "worktreesAutoRemove"
    /// A merged worktree goes by itself once it has been left alone this long.
    nonisolated static let autoRemoveAfter: TimeInterval = 7 * 24 * 3600

    /// The merged worktrees nobody has touched for a week.
    nonisolated static func dueForAutoRemoval(_ snapshot: WorktreeSnapshot, now: Date) -> [Worktree] {
        snapshot.merged.filter { tree in tree.lastUsed.map { now.timeIntervalSince($0) >= autoRemoveAfter } ?? false }
    }

    @Published private(set) var snapshot: WorktreeSnapshot?
    @Published private(set) var isRefreshing = false
    /// Worktrees being removed now, by path.
    @Published private(set) var removing: Set<String> = []
    /// Why worktrees from the last removal are still here, by name; cleared by the next one.
    @Published private(set) var kept: [String] = []

    private let claudeDirectory: URL
    private let git: WorktreeGit?
    private let now: () -> Date
    private let defaults: UserDefaults
    /// Sizes by path, good while the worktree's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]

    init(claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, git: WorktreeGit? = WorktreeGit.find(),
         defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.claudeDirectory = claudeDirectory
        self.git = git
        self.now = now
    }

    /// The popover came into view.
    func menuOpened() async {
        await refresh(ifOlderThan: Self.minimumInterval)
    }

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        await refresh(ifOlderThan: maxAge, tidying: true)
    }

    /// `tidying` lets the scan remove what the auto-remove switch covers; the scan after a removal does not, or it would never end.
    private func refresh(ifOlderThan maxAge: TimeInterval, tidying: Bool) async {
        guard !isRefreshing, removing.isEmpty else { return }
        let current = now()
        if let snapshot, current.timeIntervalSince(snapshot.scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, git, access) = (claudeDirectory, git, DiskAccess.standard(defaults: defaults))
        var fresh = await Task.detached(priority: .utility) {
            WorktreeScanner.scan(claudeDirectory: claudeDirectory, now: current, git: git, access: access)
        }.value
        for r in fresh.repositories.indices {
            for t in fresh.repositories[r].trees.indices {
                let tree = fresh.repositories[r].trees[t]
                if let known = sizes[tree.path], known.lastUsed == tree.lastUsed { fresh.repositories[r].trees[t].bytes = known.bytes }
            }
        }
        snapshot = fresh
        if tidying, defaults.bool(forKey: Self.autoRemoveKey) {
            let due = Self.dueForAutoRemoval(fresh, now: current)
            if !due.isEmpty {
                DebugLog.shared.log("Worktrees: removing \(due.count) merged and unused for a week")
                isRefreshing = false
                await remove(due)
                return
            }
        }
        for tree in fresh.trees where tree.bytes == nil {
            let path = tree.path
            let bytes = await Task.detached(priority: .utility) { WorktreeScanner.size(of: path) }.value
            sizes[path] = (tree.lastUsed, bytes)
            setBytes(bytes, for: path)
        }
    }

    private func setBytes(_ bytes: Int, for path: String) {
        guard var current = snapshot else { return }
        for r in current.repositories.indices {
            if let t = current.repositories[r].trees.firstIndex(where: { $0.path == path }) {
                current.repositories[r].trees[t].bytes = bytes
            }
        }
        snapshot = current
    }

    /// Removes each worktree that is still safe, one at a time, then scans again. Only ever started by the person.
    func remove(_ trees: [Worktree]) async {
        guard let git, removing.isEmpty, !trees.isEmpty else { return }
        let batch = Set(trees.map(\.path))
        removing = batch
        kept = []
        let (claudeDirectory, current) = (claudeDirectory, now())
        var problems: [String] = []
        for tree in trees {
            let problem = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    if tree.state == .orphaned {
                        try WorktreeRemover.trash(tree, claudeDirectory: claudeDirectory, now: current, git: git)
                    } else {
                        try WorktreeRemover.remove(tree, leaving: batch, claudeDirectory: claudeDirectory, now: current, git: git)
                    }
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let problem {
                problems.append("\(tree.name): \(problem)")
                DebugLog.shared.log("Worktrees: kept \(tree.name): \(problem)")
            } else {
                DebugLog.shared.log("Worktrees: removed \(tree.name) from \(URL(fileURLWithPath: tree.repository).lastPathComponent)")
                sizes[tree.path] = nil
            }
            removing.remove(tree.path)
        }
        for root in Set(trees.map(\.repository)) {
            await Task.detached(priority: .utility) { WorktreeRemover.prune(root, git: git) }.value
        }
        removing = []
        kept = problems
        await refresh(ifOlderThan: 0, tidying: false)
    }

    /// The person read why and pressed Continue: guarded folders may be looked at from now on.
    /// The scan that follows is what makes macOS ask.
    func allowAccess() async {
        defaults.set(true, forKey: DiskAccess.allowedKey)
        await refresh()
    }

    /// Has new worktrees in this repository link to the main checkout's dependency folders, or stops that.
    func setSharing(_ on: Bool, in repository: WorktreeSnapshot.Repository) async {
        let git = git
        let problem = await Task.detached(priority: .userInitiated) { () -> String? in
            do {
                if on { try WorktreeSharing.share(repository.shareable, in: repository.root, git: git) }
                else { try WorktreeSharing.stop(repository.shareable, in: repository.root) }
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        kept = problem.map { ["\(repository.name): \($0)"] } ?? []
        DebugLog.shared.log("Worktrees: \(on ? "sharing" : "stopped sharing") dependency folders in \(repository.name)\(problem.map { ": \($0)" } ?? "")")
        await refresh(ifOlderThan: 0, tidying: false)
    }
}
