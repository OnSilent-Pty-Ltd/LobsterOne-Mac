import Foundation

/// What was counted so far, kept across launches.
nonisolated struct CommitLinesState: Codable, Equatable, Sendable {
    struct Counted: Codable, Equatable, Sendable {
        var lines: LineCount
        var date: Date
        /// Every hash the work has had.
        var hashes: Set<String> = []
    }

    /// Commits made before this are not counted.
    var since: Date
    /// Folders whose git records are read: each repository Claude Code worked in, once seen.
    var repositories: Set<String> = []
    /// Commits already looked at, by hash.
    var seen: [String: Date] = [:]
    /// Lines counted for each commit by repository, author and time, which amending and rebasing do not change.
    var counted: [String: Counted] = [:]
}

/// Counts the lines in commits Claude Code made on this Mac.
///
/// Claude Code's own counter covers only its edit tools and misses files written through the shell.
/// A commit has every line, however it was written. Reads only.
///
/// Commits that were fetched are someone else's, or another Mac's, and are left out. One made here is
/// known by either of two marks, since each can go missing: git writes it as a file of its own at that
/// moment (until it packs its files), and the checkout's reflog names it (until the worktree is removed).
nonisolated struct CommitLineCounter: Sendable {
    /// How long a commit is remembered, and how far back a first look at a repository goes.
    static let memory: TimeInterval = 8 * 86_400
    /// The end of a reflog that is read; about 1,500 entries.
    private static let reflogBytes = 262_144

    let git: WorktreeGit
    /// `CommitFolders.access`, not the clean-up's: this one covers sending the totals.
    let access: DiskAccess
    /// Commits in guarded folders count from here: the start of the day the person agreed.
    var guardedSince = Date.distantPast

    /// New lines since `state`, and the state to keep once they are sent.
    func scan(folders: some Sequence<String>, state: CommitLinesState, now: Date = Date()) -> (deltas: [CommitLinesDelta], state: CommitLinesState) {
        var state = state
        let oldest = now.addingTimeInterval(-Self.memory)
        state.seen = state.seen.filter { $0.value >= oldest }
        state.counted = state.counted.filter { $0.value.date >= oldest }
        for folder in folders { state.repositories.formUnion(gitFolders(for: folder)) }
        state.repositories = state.repositories.filter { !access.mayRead($0) || FileManager.default.fileExists(atPath: $0) }

        var deltas: [CommitLinesDelta] = []
        for repository in state.repositories.sorted() where access.mayRead(repository) {
            let start = access.root(of: repository) == nil ? state.since : max(state.since, guardedSince)
            guard git.refusal(in: repository) == nil,
                  let listed = git.run(ListedCommit.arguments(since: max(start, oldest)), in: repository), listed.ok else { continue }
            let new = ListedCommit.parse(listed.text).filter { state.seen[$0.hash] == nil }
            guard !new.isEmpty else { continue }
            let logged = loggedCommits(in: repository)
            for commit in new {
                guard logged.contains(commit.hash) || Self.wasWrittenHere(commit, in: repository) else {
                    state.seen[commit.hash] = commit.date
                    continue
                }
                // nil when git failed or ran out of time: tried again next time.
                guard let shown = git.run(CommitChangeParser.arguments(hash: commit.hash), in: repository) else { continue }
                state.seen[commit.hash] = commit.date
                guard shown.ok, let change = CommitChangeParser.parse(shown.text), change.byClaude else { continue }
                let key = repository + " " + change.author
                var work = state.counted[key] ?? .init(lines: LineCount(), date: commit.date)
                // Amended or rebased, it adds only what it grew by. One that follows a commit of the
                // same second is a new one.
                let isNext = change.parents.contains(where: work.hashes.contains)
                let before = isNext ? LineCount() : work.lines
                let grown = LineCount(added: max(0, change.lines.added - before.added), removed: max(0, change.lines.removed - before.removed))
                work.lines.added += grown.added
                work.lines.removed += grown.removed
                work.date = commit.date
                work.hashes.insert(commit.hash)
                state.counted[key] = work
                if grown != LineCount() { deltas.append(CommitLinesDelta(date: commit.date, lines: grown)) }
            }
        }
        return (deltas, state)
    }

    // MARK: - Repositories

    /// The git folder of the repository a session ran in, or of those directly inside its folder.
    func gitFolders(for folder: String) -> [String] {
        guard access.mayRead(folder) else { return [] }
        var url = URL(fileURLWithPath: folder)
        while url.path != "/" {
            if let found = Self.gitFolder(of: url.path) { return [found] }
            url.deleteLastPathComponent()
        }
        let children = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return children.filter { !$0.hasPrefix(".") }.map { folder + "/" + $0 }.filter(access.mayRead).compactMap(Self.gitFolder)
    }

    /// `.git`, or for a linked worktree the `.git` of the repository it belongs to.
    static func gitFolder(of checkout: String) -> String? {
        let path = checkout + "/.git"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue { return URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), text.hasPrefix("gitdir: ") else { return nil }
        let link = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        let own = link.hasPrefix("/") ? URL(fileURLWithPath: link) : URL(fileURLWithPath: checkout).appendingPathComponent(link)
        let target = own.standardizedFileURL.resolvingSymlinksInPath().path
        guard let range = target.range(of: "/worktrees/", options: .backwards) else { return target }
        return String(target[..<range.lowerBound])
    }

    // MARK: - Made here

    /// Whether the commit is still a file of its own, written when it was made. A fetched one is dated by the fetch.
    static func wasWrittenHere(_ commit: ListedCommit, in repository: String) -> Bool {
        let path = "\(repository)/objects/\(commit.hash.prefix(2))/\(commit.hash.dropFirst(2))"
        let written = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return written.map { abs($0.timeIntervalSince(commit.date)) <= 10 } ?? false
    }

    /// Commits the reflogs of the main checkout and of each linked worktree say were made there.
    private func loggedCommits(in repository: String) -> Set<String> {
        let worktrees = (try? FileManager.default.contentsOfDirectory(atPath: repository + "/worktrees")) ?? []
        let logs = [repository + "/logs/HEAD"] + worktrees.map { "\(repository)/worktrees/\($0)/logs/HEAD" }
        return logs.reduce(into: []) { found, path in
            guard let handle = FileHandle(forReadingAtPath: path) else { return }
            defer { try? handle.close() }
            if let end = try? handle.seekToEnd() { try? handle.seek(toOffset: end > UInt64(Self.reflogBytes) ? end - UInt64(Self.reflogBytes) : 0) }
            found.formUnion(ReflogParser.commits(in: String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)))
        }
    }
}
