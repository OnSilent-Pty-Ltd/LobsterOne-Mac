import Foundation

/// Has Claude Code link a repository's dependency folders into each new worktree instead of every
/// worktree installing its own. This is Claude Code's `worktree.symlinkDirectories` setting; the app
/// only writes it, to the repository's `.claude/settings.local.json`, which is the person's own and
/// is kept out of commits.
///
/// The price, said where it is offered: a worktree on a branch with other dependencies sees the main
/// checkout's install until it runs its own.
nonisolated enum WorktreeSharing {
    enum Failure: LocalizedError {
        case unreadableSettings

        var errorDescription: String? { "This repository's .claude/settings.local.json is not valid JSON, so it was left alone." }
    }

    static let file = ".claude/settings.local.json"

    /// Dependency folders the main checkout has, at its root and one folder down (a monorepo's
    /// `api/node_modules`), as paths from the root. Links are skipped: there is nothing of its own to share.
    static func candidates(in root: String, fileManager: FileManager = .default) -> [String] {
        var found: [String] = []
        for name in WorktreeScanner.dependencyFolders.sorted() where isInstall(root + "/" + name, fileManager) {
            found.append(name)
        }
        for child in ((try? fileManager.contentsOfDirectory(atPath: root)) ?? []).sorted()
        where !child.hasPrefix(".") && !WorktreeScanner.dependencyFolders.contains(child) && isRealDirectory(root + "/" + child, fileManager) {
            for name in WorktreeScanner.dependencyFolders.sorted() where isInstall(root + "/" + child + "/" + name, fileManager) {
                found.append(child + "/" + name)
            }
        }
        return found
    }

    private static func isInstall(_ path: String, _ fileManager: FileManager) -> Bool {
        isRealDirectory(path, fileManager) && WorktreeScanner.isInstall(path, fileManager)
    }

    /// What the repository's own settings files already ask Claude Code to link.
    static func shared(in root: String, fileManager: FileManager = .default) -> [String] {
        var all: [String] = []
        for file in [file, ".claude/settings.json"] {
            let list = ((try? read(root + "/" + file, fileManager))?["worktree"] as? [String: Any])?["symlinkDirectories"] as? [String] ?? []
            for folder in list where !all.contains(folder) { all.append(folder) }
        }
        return all
    }

    /// Adds the folders to `worktree.symlinkDirectories`, keeping everything else in the file. A file
    /// the app creates is also added to the repository's own `.git/info/exclude` when git would
    /// otherwise show it as new, as Claude Code does when it writes the file itself.
    static func share(_ folders: [String], in root: String, git: WorktreeGit?, fileManager: FileManager = .default) throws {
        let path = root + "/" + file
        let existed = fileManager.fileExists(atPath: path)
        var json = try read(path, fileManager) ?? [:]
        var worktree = json["worktree"] as? [String: Any] ?? [:]
        var list = worktree["symlinkDirectories"] as? [String] ?? []
        for folder in folders where !list.contains(folder) { list.append(folder) }
        worktree["symlinkDirectories"] = list
        json["worktree"] = worktree
        try write(json, to: path, fileManager)
        if !existed { exclude(in: root, git: git, fileManager) }
    }

    /// Takes the folders out again. An emptied list, and then an emptied `worktree`, are removed.
    static func stop(_ folders: [String], in root: String, fileManager: FileManager = .default) throws {
        let path = root + "/" + file
        guard var json = try read(path, fileManager), var worktree = json["worktree"] as? [String: Any],
              let list = worktree["symlinkDirectories"] as? [String] else { return }
        let rest = list.filter { !folders.contains($0) }
        worktree["symlinkDirectories"] = rest.isEmpty ? nil : rest
        json["worktree"] = worktree.isEmpty ? nil : worktree
        try write(json, to: path, fileManager)
    }

    // MARK: - Files

    /// nil when there is no file or it is empty. Throws when it is there but is not a JSON object,
    /// so a write cannot replace the person's settings with ours alone.
    private static func read(_ path: String, _ fileManager: FileManager) throws -> [String: Any]? {
        guard let data = fileManager.contents(atPath: path) else { return nil }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }) { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadableSettings }
        return json
    }

    private static func write(_ json: [String: Any], to path: String, _ fileManager: FileManager) throws {
        let url = URL(fileURLWithPath: path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    private static func exclude(in root: String, git: WorktreeGit?, _ fileManager: FileManager) {
        guard let git, isRealDirectory(root + "/.git", fileManager), git.refusal(in: root) == nil,
              let ignored = git.run(["check-ignore", "-q", file], in: root), ignored.status == 1 else { return }
        let path = root + "/.git/info/exclude"
        let current = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        try? fileManager.createDirectory(atPath: root + "/.git/info", withIntermediateDirectories: true)
        try? (current + (current.isEmpty || current.hasSuffix("\n") ? "" : "\n") + file + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static func isRealDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
    }
}
