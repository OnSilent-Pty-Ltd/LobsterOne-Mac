import Combine
import Foundation

/// Holds the latest worktree scan for the popover card and the Disk window. Scans off the main
/// thread, then measures sizes one worktree at a time, since walking a `node_modules` is slow.
@MainActor
final class WorktreeMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600

    /// The merged worktrees nobody has touched for `days`. Another tool's are left to the person:
    /// that tool keeps its own record of them, and would find one gone.
    nonisolated static func dueForAutoRemoval(_ snapshot: WorktreeSnapshot, days: Int, now: Date) -> [Worktree] {
        snapshot.merged.filter { $0.tool == nil && DiskAutoClean.isDue($0.lastUsed, days: days, now: now) }
    }

    /// What a removal came to.
    struct Outcome: Equatable, Sendable {
        /// Bytes given back to the disk by worktrees removed for good.
        var freed = 0
        var removed = 0
        /// Bytes that went to the Trash and are not free until it is emptied.
        var trashedBytes = 0
        var trashed = 0
        /// Why each worktree that is still here was kept, by name.
        var problems: [String] = []
    }

    @Published private(set) var snapshot: WorktreeSnapshot?
    @Published private(set) var isRefreshing = false
    /// Worktrees being removed now, by path.
    @Published private(set) var removing: Set<String> = []
    /// How far a removal in flight has got.
    @Published private(set) var progress: (done: Int, total: Int)?
    /// Repositories whose sharing setting is being written, by root.
    @Published private(set) var sharing: Set<String> = []
    /// Why worktrees from the last removal are still here, by name; cleared by the next one.
    @Published private(set) var kept: [String] = []

    private let claudeDirectory: URL
    private let git: WorktreeGit?
    private let now: () -> Date
    let defaults: UserDefaults
    /// Sizes by path, good while the worktree's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]
    /// The main checkouts' dependency folders, by repository root: measured once, they change little.
    private var shareableSizes: [String: Int] = [:]

    init(claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, git: WorktreeGit? = WorktreeGit.find(),
         defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.claudeDirectory = claudeDirectory
        self.git = git
        self.now = now
        DiskAutoClean.migrate(defaults: defaults)
    }

    #if DEBUG
    /// For the render test: a look under way that has not come back yet.
    func showAsLooking() { isRefreshing = true }

    /// Sample mode: made-up worktrees, and no look at the disk.
    func showSample(_ snapshot: WorktreeSnapshot) { self.snapshot = snapshot }
    #endif

    /// The popover came into view.
    func menuOpened() async {
        await refresh(ifOlderThan: Self.minimumInterval)
    }

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        await refresh(ifOlderThan: maxAge, tidying: true)
    }

    /// `tidying` lets the scan remove what the auto-clean switch covers; the scan after a removal does not, or it would never end.
    private func refresh(ifOlderThan maxAge: TimeInterval, tidying: Bool) async {
        guard !isRefreshing, removing.isEmpty, !SampleData.isOn else { return }
        let current = now()
        if let snapshot, current.timeIntervalSince(snapshot.scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, git, access) = (claudeDirectory, git, DiskAccess.standard(defaults: defaults))
        var fresh = await Task.detached(priority: .utility) {
            WorktreeScanner.scan(claudeDirectory: claudeDirectory, now: current, git: git, access: access)
        }.value
        for r in fresh.repositories.indices {
            fresh.repositories[r].shareableBytes = shareableSizes[fresh.repositories[r].root]
            for t in fresh.repositories[r].trees.indices {
                let tree = fresh.repositories[r].trees[t]
                if let known = sizes[tree.path], known.lastUsed == tree.lastUsed { fresh.repositories[r].trees[t].bytes = known.bytes }
            }
        }
        snapshot = fresh
        if tidying, let days = DiskAutoClean.days(.worktrees, defaults: defaults) {
            let due = Self.dueForAutoRemoval(fresh, days: days, now: current)
            if !due.isEmpty {
                DebugLog.shared.log("Worktrees: removing \(due.count) merged and unused for \(days) days")
                isRefreshing = false
                let outcome = await remove(due)
                if outcome.removed > 0 {
                    DiskAutoClean.record(.init(date: current, count: outcome.removed, bytes: outcome.freed), for: .worktrees, defaults: defaults)
                }
                return
            }
        }
        for tree in fresh.trees where tree.bytes == nil {
            let path = tree.path
            let bytes = await Task.detached(priority: .utility) { WorktreeScanner.size(of: path) }.value
            sizes[path] = (tree.lastUsed, bytes)
            update(path) { $0.bytes = bytes }
        }
        for repository in fresh.repositories where !repository.shareable.isEmpty && shareableSizes[repository.root] == nil {
            let folders = repository.shareable.map { repository.root + "/" + $0 }
            let bytes = await Task.detached(priority: .utility) { folders.reduce(0) { $0 + WorktreeScanner.size(of: $1) } }.value
            shareableSizes[repository.root] = bytes
            if let index = snapshot?.repositories.firstIndex(where: { $0.root == repository.root }) {
                snapshot?.repositories[index].shareableBytes = bytes
            }
        }
    }

    private func update(_ path: String, _ change: (inout Worktree) -> Void) {
        guard var current = snapshot else { return }
        for r in current.repositories.indices {
            if let t = current.repositories[r].trees.firstIndex(where: { $0.path == path }) {
                change(&current.repositories[r].trees[t])
            }
        }
        snapshot = current
    }

    /// Removes each worktree that is still safe, one at a time, then scans again. A folder git does
    /// not know goes to the Trash instead. Each one leaves the list as soon as it is gone.
    @discardableResult
    func remove(_ trees: [Worktree]) async -> Outcome {
        guard let git, removing.isEmpty, !trees.isEmpty else { return Outcome() }
        let batch = Set(trees.map(\.path))
        removing = batch
        progress = (0, trees.count)
        kept = []
        let (claudeDirectory, current) = (claudeDirectory, now())
        var outcome = Outcome()
        for (index, tree) in trees.enumerated() {
            let problem = await Task.detached(priority: .userInitiated) { () -> String? in
                // Sample mode's worktrees are made up: removing one only takes it off the list.
                if SampleData.isOn { return nil }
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
                outcome.problems.append("\(tree.name): \(problem)")
                DebugLog.shared.log("Worktrees: kept \(tree.name): \(problem)")
            } else {
                if tree.state == .orphaned {
                    outcome.trashed += 1
                    outcome.trashedBytes += tree.bytes ?? 0
                } else {
                    outcome.removed += 1
                    outcome.freed += tree.bytes ?? 0
                }
                DebugLog.shared.log("Worktrees: removed \(tree.name) from \(URL(fileURLWithPath: tree.repository).lastPathComponent)")
                sizes[tree.path] = nil
                drop(tree.path)
            }
            removing.remove(tree.path)
            progress = (index + 1, trees.count)
        }
        for root in Set(trees.map(\.repository)) where !SampleData.isOn {
            await Task.detached(priority: .utility) { WorktreeRemover.prune(root, git: git) }.value
        }
        removing = []
        progress = nil
        kept = outcome.problems
        await refresh(ifOlderThan: 0, tidying: false)
        return outcome
    }

    private func drop(_ path: String) {
        guard var current = snapshot else { return }
        for r in current.repositories.indices { current.repositories[r].trees.removeAll { $0.path == path } }
        current.repositories.removeAll { $0.trees.isEmpty }
        snapshot = current
    }

    /// The person read why and pressed Continue: guarded folders may be looked at from now on.
    /// The scan that follows is what makes macOS ask.
    func allowAccess() async {
        defaults.set(true, forKey: DiskAccess.allowedKey)
        await refresh()
    }

    /// Has new worktrees in this repository link to the main checkout's dependency folders, or stops that.
    /// The switch shows the new answer at once; the scan that follows confirms it from the file.
    func setSharing(_ on: Bool, in repository: WorktreeSnapshot.Repository) async {
        guard !sharing.contains(repository.root) else { return }
        if SampleData.isOn {
            if let index = snapshot?.repositories.firstIndex(where: { $0.root == repository.root }) {
                snapshot?.repositories[index].shared = on ? repository.shareable : []
            }
            return
        }
        sharing.insert(repository.root)
        defer { sharing.remove(repository.root) }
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
        if problem == nil, let index = snapshot?.repositories.firstIndex(where: { $0.root == repository.root }) {
            snapshot?.repositories[index].shared = WorktreeSharing.shared(in: repository.root)
        }
    }
}
