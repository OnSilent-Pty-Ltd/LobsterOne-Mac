import Foundation

/// The folders macOS guards where Claude Code worked lately, by name, and whether its commits
/// there are counted.
///
/// A permission of its own, apart from `DiskAccess.allowedKey`: the clean-up says that nothing is
/// uploaded, and counting sends each commit's time and line totals.
nonisolated struct CommitFolders: Equatable, Sendable {
    /// Not agreed to yet.
    var waiting: [String] = []
    /// Agreed to, and macOS refuses.
    var blocked: [String] = []
    /// Commits in these are missing from the Lines board, whatever the reason.
    var uncounted: [String] { waiting + blocked }

    /// When the person agreed. Commits in guarded folders count from the start of that day.
    static let allowedKey = "commitLinesFoldersAllowedAt"
    /// "Not now": the popover and the Dashboard do not ask again, and the Leaderboard keeps one
    /// quiet line and the note on your row.
    static let declinedKey = "commitLinesPromptDeclined"
    /// A folder Claude Code has not worked in for this long is not worth asking about.
    static let recent: TimeInterval = 30 * 86_400

    static func allowedAt(_ defaults: UserDefaults) -> Date? { defaults.object(forKey: allowedKey) as? Date }

    static func access(_ defaults: UserDefaults, home: String = NSHomeDirectory()) -> DiskAccess {
        var access = DiskAccess.standard(home: home, defaults: defaults)
        access.allowed = allowedAt(defaults) != nil
        return access
    }

    /// Sorts the guarded folders sessions ran in. Session folders are only compared as text until
    /// the person agrees; checking for a refusal is what makes macOS ask, so it waits for that too.
    static func find(sessions: [String: Date], access: DiskAccess, now: Date,
                     isBlocked: (String) -> Bool = { DiskAccess.isBlocked($0) }) -> CommitFolders {
        var roots: [String] = []
        for (folder, last) in sessions.sorted(by: { $0.key < $1.key }) where now.timeIntervalSince(last) < recent {
            if let root = access.root(of: folder), !roots.contains(root) { roots.append(root) }
        }
        return access.allowed ? CommitFolders(blocked: roots.filter(isBlocked).map(DiskAccess.name))
                              : CommitFolders(waiting: roots.map(DiskAccess.name))
    }
}
