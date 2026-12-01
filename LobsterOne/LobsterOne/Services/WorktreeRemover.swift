import Foundation

/// Removes worktrees the scanner called safe. The one place the app deletes files it did not write.
///
/// What it will not do: remove a checkout with a file outside a commit (git refuses, and `--force`
/// is never passed), delete a branch, or touch a folder git does not know as a worktree.
nonisolated enum WorktreeRemover {
    enum Failure: LocalizedError, Equatable {
        case notAWorktree
        case changed
        case shared(String)
        case git(String)

        var errorDescription: String? {
            switch self {
            case .notAWorktree: "It is not a worktree in this repository's .claude/worktrees."
            case .changed: "It changed since it was checked: it is in use or has unsaved work."
            case .shared(let name): "\(name) uses its installed dependencies."
            case .git(let message): message.isEmpty ? "Git could not remove it." : message
            }
        }
    }

    /// Removes one worktree and keeps its branch. `leaving` are the paths going in the same batch:
    /// a sibling outside it that links to this one's dependencies keeps this one here.
    static func remove(_ tree: Worktree, leaving batch: Set<String> = [], claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                       now: Date = Date(), git: WorktreeGit, fileManager: FileManager = .default) throws {
        let root = tree.repository
        let folder = root + "/" + WorktreeScanner.folder
        // The path is the scanner's, but it is checked again here: a direct child of the worktrees
        // folder, and the same place once links are followed.
        guard URL(fileURLWithPath: tree.path).deletingLastPathComponent().path == folder,
              WorktreeScanner.resolved(tree.path) == WorktreeScanner.resolved(folder) + "/" + tree.name else {
            throw Failure.notAWorktree
        }
        // Minutes may have passed since the scan the person is looking at.
        let sessions = WorktreeScanner.sessions(projects: claudeDirectory.appendingPathComponent("projects"), now: now)
        let fresh = WorktreeScanner.classify(tree.path, repository: root, sessions: sessions, now: now, git: git)
        guard fresh.canRemove else { throw Failure.changed }
        if let user = dependent(on: tree.path, in: folder, besides: batch.union([tree.path]), fileManager) {
            throw Failure.shared(user)
        }
        // Git calls an untracked dependency folder unsaved work and would refuse.
        for relative in fresh.dependencies where !relative.split(separator: "/").contains("..") {
            try? fileManager.removeItem(atPath: tree.path + "/" + relative)
        }
        guard let removed = git.run(["worktree", "remove", tree.path], in: root, withErrors: true, timeout: 120) else {
            throw Failure.git("")
        }
        guard removed.ok else { throw Failure.git(removed.line) }
    }

    /// Drops git's records of worktrees whose folders are gone.
    static func prune(_ root: String, git: WorktreeGit) {
        guard git.refusal(in: root) == nil else { return }
        _ = git.run(["worktree", "prune"], in: root)
    }

    /// A sibling worktree whose dependency folder is a link into `path`, by name.
    static func dependent(on path: String, in folder: String, besides: Set<String>, _ fileManager: FileManager = .default) -> String? {
        let target = WorktreeScanner.resolved(path) + "/"
        for name in ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).sorted() {
            let sibling = folder + "/" + name
            guard !besides.contains(sibling) else { continue }
            for dependency in WorktreeScanner.dependencyFolders {
                let link = sibling + "/" + dependency
                guard (try? fileManager.attributesOfItem(atPath: link)[.type] as? FileAttributeType) == .typeSymbolicLink else { continue }
                if (WorktreeScanner.resolved(link) + "/").hasPrefix(target) { return name }
            }
        }
        return nil
    }
}
