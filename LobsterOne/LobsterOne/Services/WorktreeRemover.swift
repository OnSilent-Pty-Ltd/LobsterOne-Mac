import Foundation

/// Removes worktrees the scanner called safe. The one place the app deletes files it did not write.
///
/// What it will not do: remove a checkout with unsaved work (git refuses, and `--force` is never
/// passed), or with commits on no branch, or with an ignored file nothing brings back unless the person was shown it, delete a branch, or touch a folder git does not know as a worktree.
nonisolated enum WorktreeRemover {
    enum Failure: LocalizedError, Equatable {
        case notAWorktree
        case changed
        case detached
        case submodules
        case ignored([String])
        case shared(String)
        case git(String)

        var errorDescription: String? {
            switch self {
            case .notAWorktree: "It is not one of this repository's agent worktrees."
            case .changed: "It changed since it was checked: it is in use or has unsaved work."
            case .detached: "Its commits are on no branch, so they would be lost."
            case .submodules: "It has submodules, and git does not remove a worktree with those."
            case .ignored(let files): "It has files git ignores, which would be lost: \(WorktreeIgnored.list(files))."
            case .shared(let name): "\(name) uses its installed dependencies."
            case .git(let message): message.isEmpty ? "Git could not remove it." : message
            }
        }
    }

    /// Removes one worktree and keeps its branch. `leaving` are the paths going in the same batch:
    /// a sibling outside it that links to this one's dependencies keeps this one here.
    /// `agreed` are the ignored files the person was told would go; any other keeps it here too.
    static func remove(_ tree: Worktree, leaving batch: Set<String> = [], losing agreed: [String] = [], claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                       now: Date = Date(), git: WorktreeGit, tools: [String: String] = WorktreeScanner.toolFolders(),
                       fileManager: FileManager = .default) throws {
        let root = tree.repository
        let folder = try checkedFolder(of: tree, tools: tools)
        // Minutes may have passed since the scan the person is looking at.
        let sessions = WorktreeScanner.sessions(projects: claudeDirectory.appendingPathComponent("projects"), now: now)
        let fresh = WorktreeScanner.classify(tree.path, repository: root, sessions: sessions, now: now, git: git)
        guard fresh.state != .detached else { throw Failure.detached }
        guard fresh.canRemove else { throw Failure.changed }
        guard WorktreeIgnored.isCovered(fresh.ignored, by: agreed) else { throw Failure.ignored(fresh.ignored) }
        if let user = dependent(on: tree.path, in: folder, besides: batch.union([tree.path]), fileManager) {
            throw Failure.shared(user)
        }
        // Asked before anything is deleted: git would refuse only after the dependencies had gone.
        guard !WorktreeScanner.hasSubmodules(tree.path, repository: root, git: git, fileManager) else { throw Failure.submodules }
        // Git calls an untracked dependency folder unsaved work and would refuse.
        for relative in fresh.dependencies where !relative.split(separator: "/").contains("..") {
            try? fileManager.removeItem(atPath: tree.path + "/" + relative)
        }
        guard let removed = git.run(["worktree", "remove", tree.path], in: root, withErrors: true, timeout: 120) else {
            throw Failure.git("")
        }
        guard removed.ok else { throw Failure.git(removed.line) }
    }

    /// Moves a folder git does not know to the Trash. Git cannot say whether it holds unsaved work,
    /// so it is not deleted: it stays in the Trash until the person empties it. Never part of a batch.
    static func trash(_ tree: Worktree, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, now: Date = Date(),
                      git: WorktreeGit?, fileManager: FileManager = .default,
                      discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let folder = try checkedFolder(of: tree)
        let sessions = WorktreeScanner.sessions(projects: claudeDirectory.appendingPathComponent("projects"), now: now)
        let fresh = WorktreeScanner.classify(tree.path, repository: tree.repository, sessions: sessions, now: now, git: git)
        let busy = sessions.contains { ($0.key == tree.path || $0.key.hasPrefix(tree.path + "/")) && now.timeIntervalSince($0.value) < WorktreeScanner.inUseWindow }
        guard fresh.state == .orphaned, !busy else { throw Failure.changed }
        if let user = dependent(on: tree.path, in: folder, besides: [tree.path], fileManager) { throw Failure.shared(user) }
        try discard(URL(fileURLWithPath: tree.path))
    }

    /// The worktrees folder the path sits in. The path is the scanner's, but it is checked again
    /// here: a direct child of that folder, and the same place once links are followed. Another
    /// tool's worktree is instead one git lists for this repository, inside that tool's folder
    /// once links are followed; the folder is then the one it sits in.
    private static func checkedFolder(of tree: Worktree, tools: [String: String] = WorktreeScanner.toolFolders()) throws -> String {
        let parent = URL(fileURLWithPath: tree.path).deletingLastPathComponent().path
        let folder = tree.repository + "/" + WorktreeScanner.folder
        if parent == folder, WorktreeScanner.resolved(tree.path) == WorktreeScanner.resolved(folder) + "/" + tree.name { return folder }
        guard parent != folder, WorktreeScanner.tool(for: WorktreeScanner.resolved(tree.path), in: tools) != nil,
              WorktreeScanner.toolWorktrees(of: tree.repository, tools: tools)[tree.path] != nil else {
            throw Failure.notAWorktree
        }
        return parent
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
