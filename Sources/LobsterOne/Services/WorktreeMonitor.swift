import Combine
import Foundation

/// Holds the latest worktree scan for the popover card and the Worktrees window. Scans off the main
/// thread, then measures sizes one worktree at a time, since walking a `node_modules` is slow.
@MainActor
final class WorktreeMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600

    @Published private(set) var snapshot: WorktreeSnapshot?
    @Published private(set) var isRefreshing = false
    /// Worktrees being removed now, by path.
    @Published private(set) var removing: Set<String> = []
    /// Why worktrees from the last removal are still here, by name; cleared by the next one.
    @Published private(set) var kept: [String] = []

    private let claudeDirectory: URL
    private let git: WorktreeGit?
    private let now: () -> Date
    /// Sizes by path, good while the worktree's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]

    init(claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, git: WorktreeGit? = WorktreeGit.find(),
         now: @escaping () -> Date = Date.init) {
        self.claudeDirectory = claudeDirectory
        self.git = git
        self.now = now
    }

    /// The popover came into view.
    func menuOpened() async {
        await refresh(ifOlderThan: Self.minimumInterval)
    }

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        guard !isRefreshing, removing.isEmpty else { return }
        let current = now()
        if let snapshot, current.timeIntervalSince(snapshot.scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, git) = (claudeDirectory, git)
        var fresh = await Task.detached(priority: .utility) {
            WorktreeScanner.scan(claudeDirectory: claudeDirectory, now: current, git: git)
        }.value
        for r in fresh.repositories.indices {
            for t in fresh.repositories[r].trees.indices {
                let tree = fresh.repositories[r].trees[t]
                if let known = sizes[tree.path], known.lastUsed == tree.lastUsed { fresh.repositories[r].trees[t].bytes = known.bytes }
            }
        }
        snapshot = fresh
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
                    try WorktreeRemover.remove(tree, leaving: batch, claudeDirectory: claudeDirectory, now: current, git: git)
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
        await refresh()
    }
}
