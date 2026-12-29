import Foundation
import Testing
@testable import LobsterOne

/// Real git in a throwaway folder: the parsing depends on what git prints.
private struct Repo {
    let root: URL
    let git = WorktreeGit.find()!
    static let claude = "\n\nCo-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>"

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("commit-lines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        run("init", "-q", "-b", "main")
        run("config", "user.email", "a@example.com")
        run("config", "user.name", "A B")
        run("config", "commit.gpgsign", "false")
    }

    @discardableResult func run(_ arguments: String..., in folder: String? = nil, at date: Int? = nil) -> WorktreeGit.Output? {
        let when = date.map { ["GIT_AUTHOR_DATE": "\($0) +0800", "GIT_COMMITTER_DATE": "\($0) +0800"] } ?? [:]
        return git.run(arguments, in: folder ?? root.path, environment: when)
    }

    func write(_ path: String, lines: Int, text: String = "line", in folder: URL? = nil) throws {
        let url = (folder ?? root).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (0..<lines).map { "\(text) \($0)\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
    }

    func commit(_ subject: String, byClaude: Bool = true, in folder: String? = nil, at date: Int? = nil) {
        run("add", "-A", in: folder)
        run("commit", "-q", "-m", subject + (byClaude ? Self.claude : ""), in: folder, at: date)
    }

    func scan(_ state: CommitLinesState = CommitLinesState(since: .distantPast)) -> (deltas: [CommitLinesDelta], state: CommitLinesState) {
        CommitLineCounter(git: git, access: .open).scan(folders: [root.path], state: state)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private func total(_ deltas: [CommitLinesDelta]) -> LineCount {
    deltas.reduce(into: LineCount()) { $0.added += $1.lines.added; $0.removed += $1.lines.removed }
}

@Suite struct CommitLinesTests {
    @Test func countsClaudesCommitsOnceAndNobodyElses() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 10)
        repo.commit("First")
        try repo.write("b.swift", lines: 99)
        repo.commit("By hand", byClaude: false)
        try repo.write("a.swift", lines: 4)
        repo.commit("Shorter")
        let first = repo.scan()
        #expect(total(first.deltas) == LineCount(added: 10, removed: 6))
        #expect(repo.scan(first.state).deltas.isEmpty)
    }

    @Test func anAmendedCommitAddsOnlyWhatItGrewBy() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 10)
        repo.commit("First")
        let first = repo.scan()
        try repo.write("a.swift", lines: 15)
        repo.run("commit", "-q", "-a", "--amend", "--no-edit")
        #expect(total(repo.scan(first.state).deltas) == LineCount(added: 5))
        #expect(total(repo.scan().deltas) == LineCount(added: 15))
    }

    @Test func countsADeletedBranchAndNotASquashOrAPull() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 1)
        repo.commit("Base", byClaude: false)
        repo.run("switch", "-q", "-c", "work")
        try repo.write("b.swift", lines: 20)
        repo.commit("Work")
        repo.run("switch", "-q", "main")
        repo.run("merge", "-q", "--no-ff", "-m", "Merge" + Repo.claude, "work")
        repo.run("branch", "-q", "-D", "work")
        #expect(total(repo.scan().deltas) == LineCount(added: 20))

        // A clone has the commits and did not make them.
        let copy = repo.root.appendingPathComponent("copy").path
        repo.run("clone", "-q", "--no-local", repo.root.path, copy)
        let elsewhere = CommitLineCounter(git: repo.git, access: .open).scan(folders: [copy], state: CommitLinesState(since: .distantPast))
        #expect(elsewhere.deltas.isEmpty)
    }

    /// Agents often commit in a worktree and remove it at once; its reflog goes with it.
    @Test func countsAWorktreeThatIsGone() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 1)
        repo.commit("Base", byClaude: false)
        let tree = repo.root.appendingPathComponent("tree")
        repo.run("worktree", "add", "-q", "-b", "one", tree.path)
        try repo.write("b.swift", lines: 7, in: tree)
        repo.commit("In a worktree", in: tree.path)
        repo.run("worktree", "remove", "--force", tree.path)
        #expect(total(repo.scan().deltas) == LineCount(added: 7))
    }

    @Test func twoCommitsInOneSecondAreBothCounted() throws {
        let repo = try Repo(); defer { repo.remove() }
        let now = Int(Date().timeIntervalSince1970)
        for name in ["a", "b", "c"] {
            try repo.write(name + ".swift", lines: 10)
            repo.commit(name, at: now)
        }
        #expect(total(repo.scan().deltas) == LineCount(added: 30))
    }

    @Test func aRebaseDoesNotCountAgain() throws {
        let repo = try Repo(); defer { repo.remove() }
        let now = Int(Date().timeIntervalSince1970)
        try repo.write("a.swift", lines: 1)
        repo.commit("Base", byClaude: false, at: now - 5)
        repo.run("switch", "-q", "-c", "work")
        try repo.write("b.swift", lines: 20)
        repo.commit("Work", at: now - 4)
        let first = repo.scan()
        repo.run("switch", "-q", "main")
        try repo.write("c.swift", lines: 1)
        repo.commit("Other", byClaude: false, at: now - 3)
        repo.run("rebase", "-q", "main", "work")
        #expect(total(first.deltas) == LineCount(added: 20))
        #expect(repo.scan(first.state).deltas.isEmpty)
        #expect(total(repo.scan().deltas) == LineCount(added: 20))
    }

    @Test func countsLinkedWorktrees() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 1)
        repo.commit("Base", byClaude: false)
        let tree = repo.root.appendingPathComponent(".claude/worktrees/one")
        repo.run("worktree", "add", "-q", "-b", "one", tree.path)
        try repo.write("b.swift", lines: 7, in: tree)
        repo.commit("In a worktree", in: tree.path)
        #expect(total(repo.scan().deltas) == LineCount(added: 7))
        #expect(CommitLineCounter.gitFolder(of: tree.path) == repo.root.path + "/.git")
    }

    @Test func leavesOutLockfilesDataMovesAndSecondCopies() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("old name.swift", lines: 50)
        repo.commit("Base", byClaude: false)
        repo.run("mv", "old name.swift", "new\u{e9}.swift")
        try repo.write("package-lock.json", lines: 5000)
        try repo.write("demo/family.gedcom.txt", lines: 3000)
        try repo.write("Sources/App.swift", lines: 12, text: "same")
        try repo.write("Xcode/App.swift", lines: 12, text: "same")
        try Data([0, 1, 2, 0]).write(to: repo.root.appendingPathComponent("icon.png"))
        repo.commit("Mixed")
        #expect(total(repo.scan().deltas) == LineCount(added: 12))
    }

    @Test func leavesOutCommitsFromBeforeItStarted() throws {
        let repo = try Repo(); defer { repo.remove() }
        let now = Int(Date().timeIntervalSince1970)
        try repo.write("a.swift", lines: 10)
        repo.commit("Before", at: now - 3600)
        try repo.write("b.swift", lines: 3)
        repo.commit("After", at: now)
        #expect(total(repo.scan(CommitLinesState(since: Date(timeIntervalSince1970: TimeInterval(now - 60)))).deltas) == LineCount(added: 3))
    }

    @Test func gitIsNotRunWhereTheRepositoryNamesAProgram() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 10)
        repo.commit("First")
        repo.run("config", "diff.external", "/usr/bin/false")
        #expect(repo.scan().deltas.isEmpty)
    }

    @Test func aGuardedFolderIsLeftAloneUntilAgreed() throws {
        let repo = try Repo(); defer { repo.remove() }
        try repo.write("a.swift", lines: 10)
        repo.commit("First")
        var state = CommitLinesState(since: .distantPast)
        state.repositories = [repo.root.path + "/.git"]
        let access = DiskAccess(roots: [repo.root.path], allowed: false)
        let found = CommitLineCounter(git: repo.git, access: access).scan(folders: [repo.root.path], state: state)
        #expect(found.deltas.isEmpty)
        #expect(found.state.repositories == state.repositories)
    }

    @Test func theCleanUpsYesIsNotAYesToCounting() throws {
        let name = "commit-folders-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: DiskAccess.allowedKey)
        #expect(!CommitFolders.access(defaults).allowed)
        defaults.set(Date(), forKey: CommitFolders.allowedKey)
        defaults.set(false, forKey: DiskAccess.allowedKey)
        #expect(CommitFolders.access(defaults).allowed)
        #expect(!DiskAccess.standard(defaults: defaults).allowed)
    }

    @Test func asksOnlyAboutGuardedFoldersUsedLately() {
        let now = Date()
        let sessions = ["/h/Desktop/app": now, "/h/Desktop/web": now, "/h/code/api": now, "/h/Documents/old": now.addingTimeInterval(-40 * 86_400)]
        var access = DiskAccess(roots: ["/h/Desktop", "/h/Documents"], allowed: false)
        var looked = false
        #expect(CommitFolders.find(sessions: sessions, access: access, now: now) { _ in looked = true; return true } == CommitFolders(waiting: ["Desktop"]))
        #expect(!looked)
        access.allowed = true
        #expect(CommitFolders.find(sessions: sessions, access: access, now: now) { _ in true } == CommitFolders(blocked: ["Desktop"]))
        #expect(CommitFolders.find(sessions: sessions, access: access, now: now) { _ in false } == CommitFolders())
    }

    @Test func theRaceGetsARowForYouOnlyWhenItHasNone() {
        let marta = DashboardRace.Row(rank: 1, name: "Marta K.", value: 730, isYou: false)
        let you = DashboardRace.Row(rank: 2, name: "You", value: 12, isYou: true)
        #expect(DashboardRace(yourRank: nil, rows: [marta]).withYou.rows == [marta, .init(rank: 0, name: "You", value: 0, isYou: true)])
        #expect(DashboardRace(yourRank: nil, rows: []).withYou.rows.count == 1)
        #expect(DashboardRace(yourRank: 2, rows: [marta, you]).withYou.rows == [marta, you])
        // Ranked past the rows sent: your figure is not zero, so no row says it is.
        #expect(DashboardRace(yourRank: 80, rows: [marta]).withYou.rows == [marta])
    }

    @Test func aGuardedFolderCountsFromTheDayItWasAgreed() throws {
        let repo = try Repo(); defer { repo.remove() }
        let now = Int(Date().timeIntervalSince1970)
        try repo.write("a.swift", lines: 10)
        repo.commit("Before", at: now - 3600)
        try repo.write("b.swift", lines: 3)
        repo.commit("After", at: now)
        let since = Date(timeIntervalSince1970: TimeInterval(now - 60))
        func lines(roots: [String]) -> LineCount {
            total(CommitLineCounter(git: repo.git, access: DiskAccess(roots: roots, allowed: true), guardedSince: since)
                .scan(folders: [repo.root.path], state: CommitLinesState(since: .distantPast)).deltas)
        }
        #expect(lines(roots: [repo.root.path]) == LineCount(added: 3))
        #expect(lines(roots: []).added >= 3)
    }

    @Test(arguments: [("Sources/App.swift", 9, true), ("yarn.lock", 9, false), ("web/dist/app.js", 9, false), ("app.min.js", 9, false),
                      ("tsconfig.json", 9, true), ("locales/en.json", 1001, false), ("build", 9, true), ("notes.md", 9, true)])
    func countedFiles(path: String, added: Int, counts: Bool) {
        #expect(CountedFiles.counts(path, added: added) == counts)
    }

    @Test func sendsOnlyTimesAndTotals() throws {
        let payload = CommitLinesPayload.build([CommitLinesDelta(date: Date(timeIntervalSince1970: 1_800_000_000), lines: LineCount(added: 5))])
        let text = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: .sortedKeys), as: UTF8.self)
        #expect(text.contains(#""name":"claude_code.commit_lines.count""#))
        #expect(text.contains(#""asInt":"5""#) && text.contains(#""timeUnixNano":"1800000000000000000""#))
        #expect(!text.contains("removed"))
    }
}
