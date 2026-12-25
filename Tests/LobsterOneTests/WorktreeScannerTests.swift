import Testing
import Foundation
@testable import LobsterOne

/// A throwaway repository with one commit on `main`, and worktrees under `.claude/worktrees`.
private final class FakeRepository {
    let root: String
    let git: WorktreeGit
    private let fm = FileManager.default

    init() throws {
        git = try #require(WorktreeGit.find())
        let url = fm.temporaryDirectory.appendingPathComponent("worktree-scanner-\(UUID().uuidString)/app")
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        root = WorktreeScanner.resolved(url.path)
        try run("init", "-q", "-b", "main")
        try run("config", "user.email", "test@example.com")
        try run("config", "user.name", "Test")
        try run("config", "commit.gpgsign", "false")
        // Git's own background upkeep after a commit would write to .git/objects while a test looks at it.
        try run("config", "gc.auto", "0")
        try run("config", "maintenance.auto", "false")
        try commit("README.md", "hello\n", in: root)
    }

    deinit { try? fm.removeItem(atPath: URL(fileURLWithPath: root).deletingLastPathComponent().path) }

    @discardableResult
    func run(_ arguments: String..., in folder: String? = nil) throws -> String {
        let output = try #require(git.run(arguments, in: folder ?? root, withErrors: true))
        #expect(output.ok, "git \(arguments.joined(separator: " ")): \(output.text)")
        return output.line
    }

    func write(_ text: String, to file: String, in folder: String) throws {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(file)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func commit(_ file: String, _ text: String, in folder: String) throws {
        try write(text, to: file, in: folder)
        try run("add", file, in: folder)
        try run("commit", "-q", "-m", "Change \(file)", in: folder)
    }

    /// A worktree on a new branch of the same name; returns its path.
    func worktree(_ name: String) throws -> String {
        let path = "\(root)/\(WorktreeScanner.folder)/\(name)"
        try run("worktree", "add", "-q", path, "-b", name)
        return path
    }

    /// The folder the repository sits in; it goes with the repository.
    var base: String { URL(fileURLWithPath: root).deletingLastPathComponent().path }

    /// A worktree on a new branch of the same name, in a folder outside the repository; returns its path.
    func worktree(_ name: String, in folder: String) throws -> String {
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try run("worktree", "add", "-q", "\(folder)/\(name)", "-b", name)
        return "\(folder)/\(name)"
    }

    func state(_ path: String, sessions: [String: Date] = [:], now: Date = Date()) -> Worktree {
        WorktreeScanner.classify(path, repository: root, sessions: sessions, now: now, git: git)
    }
}

@Suite struct WorktreeScannerTests {
    @Test func aBranchWithNothingNewIsMerged() throws {
        let repo = try FakeRepository()
        let tree = repo.state(try repo.worktree("idle"))
        #expect(tree.state == .merged)
        #expect(tree.branch == "idle")
        #expect(tree.canRemove)
    }

    @Test func aBranchWithItsOwnCommitsIsNotMerged() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("feature")
        try repo.commit("feature.txt", "new\n", in: path)
        let tree = repo.state(path)
        #expect(tree.state == .unmerged)
        #expect(tree.canRemove)
    }

    /// `git branch --merged` misses this one: the branch's commits are not in main, only their sum is.
    @Test func aSquashMergedBranchIsMerged() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("squashed")
        try repo.commit("one.txt", "1\n", in: path)
        try repo.commit("two.txt", "2\n", in: path)
        try repo.commit("one.txt", "1, again\n", in: path)
        try repo.run("merge", "-q", "--squash", "squashed")
        try repo.run("commit", "-q", "-m", "Squashed (#1)")
        try repo.commit("later.txt", "main moved on\n", in: repo.root)
        let objects = Set(try FileManager.default.subpathsOfDirectory(atPath: repo.root + "/.git/objects"))
        #expect(repo.state(path).state == .merged)
        // The trial merge left nothing behind in the repository.
        let after = Set(try FileManager.default.subpathsOfDirectory(atPath: repo.root + "/.git/objects"))
        #expect(after.symmetricDifference(objects).isEmpty)
    }

    @Test func aCherryPickedBranchIsMerged() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("picked")
        try repo.commit("fix.txt", "fixed\n", in: path)
        try repo.commit("other.txt", "main moved on\n", in: repo.root)
        try repo.run("cherry-pick", "picked")
        #expect(repo.state(path).state == .merged)
    }

    @Test func changedAndNewFilesAreUnsavedWork() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("busy")
        try repo.write("changed\n", to: "README.md", in: path)
        try repo.write("draft\n", to: "notes/draft.md", in: path)
        let tree = repo.state(path)
        #expect(tree.state == .unsaved(["README.md", "notes"]))
        #expect(!tree.canRemove)
    }

    /// A link to another checkout's node_modules is untracked, and `node_modules/` in .gitignore does not cover a link.
    @Test func anUntrackedDependencyFolderIsNotWork() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("linked")
        try FileManager.default.createSymbolicLink(atPath: path + "/node_modules", withDestinationPath: "../elsewhere/node_modules")
        try repo.write("x\n", to: "packages/a/.venv/pyvenv.cfg", in: path)
        try repo.commit("packages/a/setup.py", "\n", in: path)
        try repo.run("merge", "-q", "linked")
        let tree = repo.state(path)
        #expect(tree.state == .merged)
        #expect(tree.dependencies.sorted() == ["node_modules", "packages/a/.venv"])
    }

    /// Anyone can call a folder `venv`; only Python puts a `pyvenv.cfg` in it.
    @Test func aFolderOnlyNamedLikeAnEnvironmentIsWork() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("named")
        try repo.write("my notes\n", to: "venv/notes.txt", in: path)
        let tree = repo.state(path)
        #expect(tree.state == .unsaved(["venv"]))
        #expect(tree.dependencies.isEmpty)
        #expect(throws: WorktreeRemover.Failure.changed) {
            try WorktreeRemover.remove(tree, claudeDirectory: URL(fileURLWithPath: repo.root + "/no-claude"), git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: path + "/venv/notes.txt"))
    }

    @Test func aRecentSessionOrALockMeansInUse() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("live")
        let now = Date()
        #expect(repo.state(path, sessions: [path + "/src": now.addingTimeInterval(-120)], now: now).state == .inUse)
        #expect(repo.state(path, sessions: [path: now.addingTimeInterval(-7200)], now: now).state == .merged)
        try repo.run("worktree", "lock", path)
        #expect(repo.state(path).state == .inUse)
    }

    @Test func aFolderGitDoesNotKnowIsOrphaned() throws {
        let repo = try FakeRepository()
        _ = try repo.worktree("real")
        let stray = "\(repo.root)/\(WorktreeScanner.folder)/stray"
        try repo.write("x\n", to: "file.txt", in: stray)
        // A whole repository of its own is not this repository's worktree either.
        let nested = "\(repo.root)/\(WorktreeScanner.folder)/nested"
        try FileManager.default.createDirectory(atPath: nested, withIntermediateDirectories: true)
        try repo.run("init", "-q", in: nested)
        let trees = WorktreeScanner.worktrees(in: repo.root, sessions: [:], now: Date(), git: repo.git)
        #expect(trees.map(\.name) == ["nested", "real", "stray"])
        #expect(trees.map(\.state) == [.orphaned, .merged, .orphaned])
    }

    @Test func gitIsNotRunWhereTheRepositoryNamesAProgram() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("guarded")
        let marker = repo.root + "/ran"
        try repo.run("config", "filter.evil.clean", "touch '\(marker)'; cat")
        try repo.write("* filter=evil\n", to: ".gitattributes", in: path)
        guard case .unchecked = repo.state(path).state else {
            Issue.record("expected the worktree to be left unchecked")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: marker))
    }

    @Test func hooksAndFsmonitorDoNotRun() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("hooked")
        let marker = repo.root + "/ran"
        let hook = repo.root + "/.git/hooks/post-index-change"
        try repo.write("#!/bin/sh\ntouch '\(marker)'\n", to: ".git/hooks/post-index-change", in: repo.root)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
        try repo.run("config", "core.fsmonitor", hook)
        try repo.write("changed\n", to: "README.md", in: path)
        #expect(repo.state(path).state == .unsaved(["README.md"]))
        #expect(!FileManager.default.fileExists(atPath: marker))
    }

    @Test func statusPathsSplitIntoWorkAndDependencies() {
        let status = " M src/a.swift\0R  new.txt\0old.txt\0?? node_modules\0?? docs/\0?? app/venv/\0!! .env\0!! logs/\0"
        let (unsaved, dependencies, ignored) = WorktreeScanner.changes(in: status)
        #expect(unsaved == ["src/a.swift", "new.txt", "docs"])
        #expect(dependencies == ["node_modules", "app/venv"])
        #expect(ignored == [".env", "logs/"])
    }

    @Test func repositoriesAreFoundFromWhereSessionsRan() throws {
        let fm = FileManager.default
        let base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("worktree-roots-\(UUID().uuidString)").path)
        defer { try? fm.removeItem(atPath: base) }
        for repo in ["umbrella/one", "umbrella/two", "solo", "plain"] {
            try fm.createDirectory(atPath: "\(base)/\(repo)/src", withIntermediateDirectories: true)
            if repo != "plain" { try fm.createDirectory(atPath: "\(base)/\(repo)/.claude/worktrees/x", withIntermediateDirectories: true) }
        }
        // From inside a worktree, from a folder holding repositories, from a subfolder, and from nowhere useful.
        let found = WorktreeScanner.repositories(for: [
            "\(base)/umbrella/one/.claude/worktrees/x/src", "\(base)/umbrella", "\(base)/solo/src", "\(base)/plain",
        ])
        #expect(found == ["\(base)/solo", "\(base)/umbrella/one", "\(base)/umbrella/two"])
    }

    @Test func sessionsGiveEachFolderItsLatestWrite() throws {
        let fm = FileManager.default
        let projects = fm.temporaryDirectory.appendingPathComponent("worktree-sessions-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: projects) }
        let now = Date()
        func transcript(_ name: String, cwds: [String], modified: Date) throws {
            let url = projects.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let lines = [#"{"type":"summary"}"#] + cwds.map { #"{"type":"user","cwd":"\#($0)","message":"said \"cwd\":\"/fake\""}"# }
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        let old = now.addingTimeInterval(-86_400), recent = now.addingTimeInterval(-60)
        try transcript("-app/old.jsonl", cwds: ["/app", "/app/.claude/worktrees/gone"], modified: old)
        try transcript("-app/live.jsonl", cwds: ["/app", "/app/.claude/worktrees/x"], modified: recent)
        let sessions = WorktreeScanner.sessions(projects: projects, now: now)
        // A session still writing counts for every folder it has been in; an old one only for where it began.
        #expect(Set(sessions.keys) == ["/app", "/app/.claude/worktrees/x"])
        #expect(abs(sessions["/app/.claude/worktrees/x"]!.timeIntervalSince(recent)) < 1)
    }
}

@Suite struct WorktreeRemoverTests {
    @Test func removingKeepsTheBranchAndClearsALinkedInstall() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("done")
        try repo.commit("work.txt", "work\n", in: path)
        try FileManager.default.createSymbolicLink(atPath: path + "/node_modules", withDestinationPath: "../elsewhere/node_modules")
        let tree = repo.state(path)
        #expect(tree.state == .unmerged)
        try WorktreeRemover.remove(tree, claudeDirectory: URL(fileURLWithPath: repo.root + "/no-claude"), git: repo.git)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try repo.run("branch", "--list", "done").contains("done"))
        #expect(try repo.run("log", "--format=%s", "-1", "done") == "Change work.txt")
        #expect(!(try repo.run("worktree", "list")).contains("done"))
    }

    @Test func commitsOnNoBranchKeepTheWorktree() throws {
        let repo = try FakeRepository()
        let claude = URL(fileURLWithPath: repo.root + "/no-claude")
        let path = try repo.worktree("loose")
        try repo.run("checkout", "-q", "--detach", in: path)
        // Nothing of its own yet: main has it all.
        #expect(repo.state(path).state == .merged)
        #expect(WorktreeFormat.stays(repo.state(path)).contains("no branch"))
        try repo.commit("only-here.txt", "work\n", in: path)
        let tree = repo.state(path)
        #expect(tree.state == .detached)
        #expect(!tree.canRemove)
        #expect(throws: WorktreeRemover.Failure.detached) {
            try WorktreeRemover.remove(tree, claudeDirectory: claude, git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: path + "/only-here.txt"))
        // Once a branch has the commit, the checkout can go and the commit stays.
        let commit = try repo.run("rev-parse", "HEAD", in: path)
        try repo.run("branch", "rescued", commit)
        let held = repo.state(path)
        #expect(held.state == .unmerged)
        try WorktreeRemover.remove(held, claudeDirectory: claude, git: repo.git)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try repo.run("rev-parse", "rescued") == commit)
    }

    @Test func aWorktreeWithSubmodulesIsRefusedWhole() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("parent")
        let commit = try repo.run("rev-parse", "HEAD")
        try repo.run("update-index", "--add", "--cacheinfo", "160000,\(commit),lib", in: path)
        try repo.run("commit", "-q", "-m", "Add lib", in: path)
        try FileManager.default.createDirectory(atPath: path + "/lib", withIntermediateDirectories: true)
        try repo.write("x\n", to: "node_modules/pkg/index.js", in: path)
        let tree = repo.state(path)
        #expect(tree.canRemove)
        #expect(tree.dependencies == ["node_modules"])
        #expect(throws: WorktreeRemover.Failure.submodules) {
            try WorktreeRemover.remove(tree, claudeDirectory: URL(fileURLWithPath: repo.root + "/no-claude"), git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: path + "/node_modules/pkg/index.js"))
    }

    /// A worktree on a disk that is not plugged in looks gone; git's record of it must stay.
    @MainActor @Test func removingOneLeavesTheRecordOfAnotherThatIsAway() async throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("done")
        let away = try repo.worktree("away", in: repo.base + "/disk")
        try FileManager.default.moveItem(atPath: repo.base + "/disk", toPath: repo.base + "/unplugged")
        let monitor = WorktreeMonitor(claudeDirectory: URL(fileURLWithPath: repo.base + "/no-claude"), git: repo.git,
                                      defaults: try #require(UserDefaults(suiteName: "worktree-away-\(UUID().uuidString)")))
        #expect(await monitor.remove([repo.state(path)]).removed == 1)
        #expect(try repo.run("worktree", "list").contains(away))
    }

    @Test func workThatAppearedSinceTheScanStopsRemoval() throws {
        let repo = try FakeRepository()
        let path = try repo.worktree("late")
        let tree = repo.state(path)
        #expect(tree.state == .merged)
        try repo.write("unsaved\n", to: "late.txt", in: path)
        #expect(throws: WorktreeRemover.Failure.changed) {
            try WorktreeRemover.remove(tree, claudeDirectory: URL(fileURLWithPath: repo.root + "/no-claude"), git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: path + "/late.txt"))
    }

    @Test func aWorktreeASiblingLinksIntoStaysUnlessBothGo() throws {
        let repo = try FakeRepository()
        let host = try repo.worktree("host"), guest = try repo.worktree("guest")
        try FileManager.default.createDirectory(atPath: host + "/node_modules/pkg", withIntermediateDirectories: true)
        try repo.write("node_modules/\n", to: ".git/info/exclude", in: repo.root)
        try FileManager.default.createSymbolicLink(atPath: guest + "/node_modules", withDestinationPath: "../host/node_modules")
        let claude = URL(fileURLWithPath: repo.root + "/no-claude")
        #expect(throws: WorktreeRemover.Failure.shared("guest")) {
            try WorktreeRemover.remove(repo.state(host), claudeDirectory: claude, git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: host + "/node_modules/pkg"))
        let batch: Set<String> = [host, guest]
        try WorktreeRemover.remove(repo.state(host), leaving: batch, claudeDirectory: claude, git: repo.git)
        try WorktreeRemover.remove(repo.state(guest), leaving: batch, claudeDirectory: claude, git: repo.git)
        #expect(!FileManager.default.fileExists(atPath: host))
        #expect(!FileManager.default.fileExists(atPath: guest))
    }

    @Test func aPathOutsideTheWorktreesFolderIsRefused() throws {
        let repo = try FakeRepository()
        let outside = Worktree(path: repo.root, repository: repo.root, branch: "main", state: .merged, lastUsed: nil)
        #expect(throws: WorktreeRemover.Failure.notAWorktree) {
            try WorktreeRemover.remove(outside, git: repo.git)
        }
        // A link in the worktrees folder that leads elsewhere is not followed.
        let elsewhere = repo.root + "/src"
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        let link = "\(repo.root)/\(WorktreeScanner.folder)/link"
        try FileManager.default.createDirectory(atPath: "\(repo.root)/\(WorktreeScanner.folder)", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: elsewhere)
        let linked = Worktree(path: link, repository: repo.root, branch: nil, state: .merged, lastUsed: nil)
        #expect(throws: WorktreeRemover.Failure.notAWorktree) {
            try WorktreeRemover.remove(linked, git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: elsewhere))
    }

    @Test func aFolderGitDoesNotKnowGoesToTheTrashNotAway() throws {
        let repo = try FakeRepository()
        let stray = "\(repo.root)/\(WorktreeScanner.folder)/stray"
        try repo.write("maybe work\n", to: "notes.txt", in: stray)
        let real = try repo.worktree("real")
        let claude = URL(fileURLWithPath: repo.root + "/no-claude")
        var trashed: [String] = []
        let discard: (URL) throws -> Void = { trashed.append($0.path) }

        // A real worktree is not trashed, and a stray one is not removed with git.
        #expect(throws: WorktreeRemover.Failure.changed) {
            try WorktreeRemover.trash(repo.state(real), claudeDirectory: claude, git: repo.git, discard: discard)
        }
        #expect(throws: WorktreeRemover.Failure.changed) {
            try WorktreeRemover.remove(repo.state(stray), claudeDirectory: claude, git: repo.git)
        }
        #expect(trashed.isEmpty)
        try WorktreeRemover.trash(repo.state(stray), claudeDirectory: claude, git: repo.git, discard: discard)
        #expect(trashed == [stray])
    }

    @Test func onlyMergedWorktreesLeftLongEnoughGoByThemselves() {
        let now = Date()
        func tree(_ name: String, _ state: Worktree.State, days: Double?) -> Worktree {
            Worktree(path: "/repo/.claude/worktrees/\(name)", repository: "/repo", branch: name, state: state,
                     lastUsed: days.map { now.addingTimeInterval(-$0 * 86_400) })
        }
        let trees = [tree("old-merged", .merged, days: 8), tree("new-merged", .merged, days: 2), tree("undated", .merged, days: nil),
                     tree("old-unmerged", .unmerged, days: 30), tree("old-unsaved", .unsaved(["a"]), days: 30), tree("old-stray", .orphaned, days: 30)]
        let snapshot = WorktreeSnapshot(scannedAt: now, repositories: [.init(root: "/repo", trees: trees)])
        #expect(WorktreeMonitor.dueForAutoRemoval(snapshot, days: 7, now: now).map(\.name) == ["old-merged"])
        #expect(WorktreeMonitor.dueForAutoRemoval(snapshot, days: 30, now: now).isEmpty)
    }
}

/// Files git ignores go with a worktree and git does not say so.
@Suite struct WorktreeIgnoredTests {
    /// A merged worktree in a repository that ignores what real ones do.
    private func merged(_ repo: FakeRepository, _ name: String = "done") throws -> String {
        try repo.commit(".gitignore", ".env\n*.sqlite\nnode_modules/\n.venv/\ndist/\nbuild/\ntarget/\nlogs/\nconf/\n.DS_Store\n__pycache__/\n*.link\n", in: repo.root)
        try repo.commit("package.json", "{}\n", in: repo.root)
        return try repo.worktree(name)
    }

    private func claude(_ repo: FakeRepository) -> URL { URL(fileURLWithPath: repo.root + "/no-claude") }

    /// Why any of this is needed: git takes the file and reports success.
    @Test func gitItselfRemovesAnIgnoredFileWithoutAWord() throws {
        let repo = try FakeRepository()
        let path = try merged(repo)
        try repo.write("KEY=1\n", to: ".env", in: path)
        let output = try #require(repo.git.run(["worktree", "remove", path], in: repo.root, withErrors: true))
        #expect(output == WorktreeGit.Output(status: 0, text: ""))
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func ignoredFilesNothingBringsBackAreNamed() throws {
        let repo = try FakeRepository()
        let path = try merged(repo)
        try repo.write("KEY=1\n", to: ".env", in: path)
        try repo.write("KEY=2\n", to: "api/.env", in: path)
        try repo.write("rows\n", to: "local.sqlite", in: path)
        try repo.write("KEY=3\n", to: "conf/deep/secret.txt", in: path)
        for index in 0...WorktreeIgnored.folderLimit { try repo.write("x\n", to: "logs/\(index).txt", in: path) }
        let tree = repo.state(path)
        #expect(tree.state == .merged)
        #expect(tree.ignored == [".env", "api/.env", "conf/deep/secret.txt", "local.sqlite", "logs/"])
        #expect(tree.canRemove)
        #expect(!tree.isClearable)
    }

    @Test func installsBuildOutputAndLinksAreNotNamed() throws {
        let repo = try FakeRepository()
        let path = try merged(repo)
        for file in ["node_modules/pkg/index.js", "node_modules/pkg/.env", ".venv/pyvenv.cfg", "dist/app.js", "build/app.js",
                     "tool/__pycache__/a.pyc", ".DS_Store"] {
            try repo.write("x\n", to: file, in: path)
        }
        try FileManager.default.createSymbolicLink(atPath: path + "/env.link", withDestinationPath: "../../../README.md")
        let tree = repo.state(path)
        #expect(tree.ignored.isEmpty)
        #expect(tree.isClearable)
        try WorktreeRemover.remove(tree, claudeDirectory: claude(repo), git: repo.git)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(FileManager.default.fileExists(atPath: repo.root + "/README.md"))
    }

    /// `build` is output beside a manifest; elsewhere, or with tracked files in it, it can be anyone's.
    @Test func aFolderOnlyNamedLikeBuildOutputIsKept() throws {
        let repo = try FakeRepository()
        try repo.commit("app/dist/keep.txt", "tracked\n", in: repo.root)
        let path = try merged(repo)
        try repo.write("mine\n", to: "notes/build/plan.txt", in: path)
        try repo.write("KEY=1\n", to: "app/dist/.env", in: path)
        #expect(repo.state(path).ignored == ["app/dist/.env", "notes/build/plan.txt"])
    }

    @Test func aBatchLeavesItAndAPersonWhoWasToldDoesNot() throws {
        let repo = try FakeRepository()
        let path = try merged(repo)
        try repo.write("KEY=1\n", to: ".env", in: path)
        let tree = repo.state(path)
        #expect(throws: WorktreeRemover.Failure.ignored([".env"])) {
            try WorktreeRemover.remove(tree, claudeDirectory: claude(repo), git: repo.git)
        }
        // A file that came after the question was not agreed to.
        try repo.write("rows\n", to: "late.sqlite", in: path)
        #expect(throws: WorktreeRemover.Failure.ignored([".env", "late.sqlite"])) {
            try WorktreeRemover.remove(tree, losing: tree.ignored, claudeDirectory: claude(repo), git: repo.git)
        }
        #expect(FileManager.default.fileExists(atPath: path + "/.env"))
        try FileManager.default.removeItem(atPath: path + "/late.sqlite")
        try WorktreeRemover.remove(tree, losing: tree.ignored, claudeDirectory: claude(repo), git: repo.git)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    /// The scan the person sees can be older than the file: the monitor's batch must still leave it.
    @MainActor @Test func theMonitorOnlyTakesItByHand() async throws {
        let repo = try FakeRepository()
        let path = try merged(repo)
        let before = repo.state(path)
        #expect(before.isClearable)
        try repo.write("KEY=1\n", to: ".env", in: path)
        let defaults = try #require(UserDefaults(suiteName: "worktree-ignored-\(UUID().uuidString)"))
        let monitor = WorktreeMonitor(claudeDirectory: claude(repo), git: repo.git, defaults: defaults)
        let batch = await monitor.remove([before])
        #expect(batch.removed == 0)
        #expect(batch.problems.count == 1)
        #expect(FileManager.default.fileExists(atPath: path + "/.env"))
        let byHand = await monitor.remove([repo.state(path)], byHand: true)
        #expect(byHand.removed == 1)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func itIsNeitherSafeNorDueAndTheQuestionNamesTheFiles() {
        let now = Date()
        let tree = Worktree(path: "/repo/.claude/worktrees/a", repository: "/repo", branch: "a", state: .merged,
                            lastUsed: now.addingTimeInterval(-30 * 86_400), ignored: [".env", "logs/"])
        let snapshot = WorktreeSnapshot(scannedAt: now, repositories: [.init(root: "/repo", trees: [tree])])
        #expect(snapshot.clearable.isEmpty)
        #expect(snapshot.other == [tree])
        #expect(WorktreeMonitor.dueForAutoRemoval(snapshot, days: 7, now: now).isEmpty)
        #expect(WorktreeFormat.loss(tree)?.contains(".env, logs/") == true)
        #expect(WorktreeFormat.note(tree) == ".env, logs/")
    }

    @Test func agreeingToAFolderCoversWhatIsInIt() {
        #expect(WorktreeIgnored.isCovered(["logs/a.txt"], by: ["logs/"]))
        #expect(!WorktreeIgnored.isCovered(["logs/"], by: ["logs/a.txt"]))
        #expect(!WorktreeIgnored.isCovered([".env"], by: []))
    }
}

/// Worktrees another tool made, kept in that tool's folder outside the repository.
@Suite struct ToolWorktreeTests {
    @Test func t3CodesWorktreeFolderIsOneOfTheToolFolders() {
        let tools = WorktreeScanner.toolFolders(home: "/Users/sam")
        #expect(tools["/Users/sam/.t3/worktrees"] == "T3 Code")
        #expect(WorktreeScanner.tool(for: "/Users/sam/.t3/worktrees/app/t3-fix-login", in: tools) == "T3 Code")
        #expect(WorktreeScanner.tool(for: "/Users/sam/.t3/userdata", in: tools) == nil)
    }

    @Test func aWorktreeInAToolsFolderIsListedUnderItsRepository() throws {
        let repo = try FakeRepository()
        let tools = [repo.base + "/paseo": "Paseo"]
        let made = try repo.worktree("task", in: repo.base + "/paseo/x1")
        let own = try repo.worktree("by-hand", in: repo.base + "/elsewhere")
        #expect(WorktreeScanner.repository(ofWorktree: made + "/src") == repo.root)
        #expect(WorktreeScanner.repository(ofWorktree: repo.root) == nil)
        // A session that ran only in the tool's worktree still leads to the repository; the person's own does not.
        #expect(WorktreeScanner.repositories(for: [made], tools: tools) == [repo.root])
        #expect(WorktreeScanner.repositories(for: [own], tools: tools).isEmpty)
        #expect(WorktreeScanner.repositories(for: [made]).isEmpty)

        let trees = WorktreeScanner.worktrees(in: repo.root, sessions: [:], now: Date(), git: repo.git, tools: tools)
        #expect(trees.map(\.path) == [made])
        #expect(trees.first?.tool == "Paseo")
        #expect(trees.first?.repository == repo.root)
        #expect(trees.first?.state == .merged)
        #expect(repo.state(try repo.worktree("claude")).tool == nil)
    }

    @Test func aToolsWorktreeGoesWhenAskedAndNeverByItself() throws {
        let repo = try FakeRepository()
        let tools = [repo.base + "/orca": "Orca"]
        let claude = URL(fileURLWithPath: repo.root + "/no-claude")
        let made = try repo.worktree("task", in: repo.base + "/orca/app")
        let own = try repo.worktree("by-hand", in: repo.base + "/elsewhere")
        let tree = try #require(WorktreeScanner.worktrees(in: repo.root, sessions: [:], now: Date(), git: repo.git, tools: tools).first)

        let now = Date()
        let old = Worktree(path: made, repository: repo.root, branch: "task", state: .merged, lastUsed: now.addingTimeInterval(-30 * 86_400), tool: "Orca")
        let snapshot = WorktreeSnapshot(scannedAt: now, repositories: [.init(root: repo.root, trees: [old])])
        #expect(WorktreeMonitor.dueForAutoRemoval(snapshot, days: 7, now: now).isEmpty)

        // A worktree outside every tool's folder is the person's, whatever the caller says about it.
        var claimed = repo.state(own)
        claimed.tool = "Orca"
        #expect(throws: WorktreeRemover.Failure.notAWorktree) {
            try WorktreeRemover.remove(claimed, claudeDirectory: claude, git: repo.git, tools: tools)
        }
        #expect(FileManager.default.fileExists(atPath: own))

        try WorktreeRemover.remove(tree, claudeDirectory: claude, git: repo.git, tools: tools)
        #expect(!FileManager.default.fileExists(atPath: made))
        #expect(try repo.run("rev-parse", "--verify", "-q", "task").isEmpty == false)
    }

    @Test func aSessionInAWorktreeCountsTowardItsRepository() throws {
        #expect(ClaudeSessionScanner.dirName(for: "/Users/me/.paseo/worktrees/a1/fix") == "-Users-me--paseo-worktrees-a1-fix")
        #expect(ClaudeSessionScanner.repositoryDirName(from: "-Users-me-code-app--claude-worktrees-fix") == "-Users-me-code-app")
        #expect(ClaudeSessionScanner.repositoryDirName(from: "-Users-me-code-app") == "-Users-me-code-app")

        let repo = try FakeRepository()
        let tools = [repo.base + "/paseo": "Paseo"]
        let made = try repo.worktree("task", in: repo.base + "/paseo/x1")
        let transcript = URL(fileURLWithPath: repo.base + "/s.jsonl")
        try #"{"type":"user","cwd":"\#(made)"}"#.write(to: transcript, atomically: true, encoding: .utf8)
        let folder = ClaudeSessionScanner.dirName(for: made)
        #expect(ClaudeSessionScanner.toolWorktreeRepository(dirName: folder, transcripts: [transcript], tools: tools)
                == ClaudeSessionScanner.dirName(for: repo.root))
        // A folder that is not in a tool's folder is not looked into.
        #expect(ClaudeSessionScanner.toolWorktreeRepository(dirName: ClaudeSessionScanner.dirName(for: repo.root), transcripts: [transcript], tools: tools) == nil)
        #expect(TeamScanner.projectName(cwd: made, tools: tools) == "app")

        // Once the checkout is gone git cannot say, and the name stays the worktree's.
        try repo.run("worktree", "remove", made)
        #expect(ClaudeSessionScanner.toolWorktreeRepository(dirName: folder, transcripts: [transcript], tools: tools) == nil)
        #expect(TeamScanner.projectName(cwd: made, tools: tools) == "task")
    }
}

@Suite struct DiskAccessTests {
    @Test func guardedFoldersAreNotTouchedUntilAgreed() throws {
        let fm = FileManager.default
        let base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("disk-access-\(UUID().uuidString)").path)
        defer { try? fm.removeItem(atPath: base) }
        for repo in ["Desktop/app", "Desktop/umbrella/one", "code/tool"] {
            try fm.createDirectory(atPath: "\(base)/\(repo)/.claude/worktrees/x", withIntermediateDirectories: true)
        }
        let sessions = ["\(base)/Desktop/app/src", "\(base)/Desktop/umbrella", "\(base)/code/tool", base]
        var access = DiskAccess(roots: ["\(base)/Desktop", "\(base)/Documents"], allowed: false)
        #expect(access.root(of: "\(base)/Desktop") == "\(base)/Desktop")
        #expect(access.root(of: "\(base)/Desktop/app/src") == "\(base)/Desktop")
        #expect(access.root(of: "\(base)/Desktop-old/app") == nil)
        #expect(!access.mayRead("\(base)/Desktop/app"))
        #expect(access.mayRead("\(base)/code/tool"))
        // A session in the home folder lists its children; the guarded one among them is still left alone.
        #expect(WorktreeScanner.repositories(for: sessions, access: access) == ["\(base)/code/tool"])
        access.allowed = true
        #expect(WorktreeScanner.repositories(for: sessions, access: access)
                == ["\(base)/Desktop/app", "\(base)/Desktop/umbrella/one", "\(base)/code/tool"])
    }

    @Test func theScanSaysWhichGuardedFoldersItLeftOut() throws {
        let fm = FileManager.default
        let base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("disk-access-\(UUID().uuidString)").path)
        defer { try? fm.removeItem(atPath: base) }
        let claude = URL(fileURLWithPath: base + "/claude")
        for (project, cwd) in [("a", "\(base)/Desktop/app"), ("b", "\(base)/Documents/site/src"), ("c", "\(base)/code/tool")] {
            try fm.createDirectory(atPath: cwd + "/.claude/worktrees/stray", withIntermediateDirectories: true)
            let file = claude.appendingPathComponent("projects/\(project)/s.jsonl")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"type":"user","cwd":"\#(cwd)"}"#.write(to: file, atomically: true, encoding: .utf8)
        }
        var access = DiskAccess(roots: ["\(base)/Desktop", "\(base)/Documents", "\(base)/Downloads"], allowed: false)
        let before = WorktreeScanner.scan(claudeDirectory: claude, git: nil, access: access)
        #expect(before.repositories.map(\.name) == ["tool"])
        #expect(before.unchecked == ["Desktop", "Documents"])
        #expect(before.blocked.isEmpty)
        access.allowed = true
        let after = WorktreeScanner.scan(claudeDirectory: claude, git: nil, access: access)
        #expect(after.repositories.map(\.name) == ["app", "src", "tool"])
        #expect(after.unchecked.isEmpty)
        #expect(after.blocked.isEmpty)
    }

    @Test func aBuildIsNotCalledOrphanedWhileItsFolderCannotBeRead() throws {
        let fm = FileManager.default
        let base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("disk-access-\(UUID().uuidString)").path)
        defer { try? fm.removeItem(atPath: base) }
        let derived = base + "/DerivedData", old = Date().addingTimeInterval(-3 * 86_400)
        try fm.createDirectory(atPath: base + "/Desktop", withIntermediateDirectories: true)
        for (name, workspace) in [("Gone-aaaaaaaa", "\(base)/Desktop/gone/Gone.xcodeproj"), ("Away-bbbbbbbb", "\(base)/code/away/Away.xcodeproj")] {
            try fm.createDirectory(atPath: "\(derived)/\(name)", withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: "\(derived)/\(name)/info.plist"))
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: "\(derived)/\(name)")
        }
        var access = DiskAccess(roots: ["\(base)/Desktop"], allowed: false)
        #expect(DiskScanner.builds(derivedData: derived, access: access).map(\.title) == ["Away"])
        access.allowed = true
        #expect(DiskScanner.builds(derivedData: derived, access: access).map(\.title) == ["Away", "Gone"])
    }

    @Test func foldersReadAsAPhrase() {
        #expect(DiskAccess.list(["Desktop"]) == "Desktop")
        #expect(DiskAccess.list(["Desktop", "Documents"]) == "Desktop and Documents")
        #expect(DiskAccess.list(["Desktop", "Documents", "Downloads"]) == "Desktop, Documents and Downloads")
        #expect(DiskAccess.name("/Users/me/Library/Mobile Documents") == "iCloud Drive")
        #expect(DiskAccess.name("/Volumes") == "external disks")
        #expect(!DiskAccess.isBlocked("/no/such/folder/\(UUID().uuidString)"))
    }
}

@Suite struct WorktreeSharingTests {
    @Test func sharingWritesTheSettingAndKeepsTheRestOfTheFile() throws {
        let repo = try FakeRepository()
        let fm = FileManager.default
        for folder in ["node_modules/pkg", "api/node_modules/pkg", "api/src", ".venv/bin", "api/venv", "docs"] {
            try fm.createDirectory(atPath: repo.root + "/" + folder, withIntermediateDirectories: true)
        }
        try repo.write("home = /usr/bin\n", to: ".venv/pyvenv.cfg", in: repo.root)
        try fm.createSymbolicLink(atPath: repo.root + "/web", withDestinationPath: repo.root + "/api")
        #expect(WorktreeSharing.candidates(in: repo.root) == [".venv", "node_modules", "api/node_modules"])

        try repo.write(#"{"permissions": {"allow": ["Bash(ls)"]}, "worktree": {"baseRef": "head", "symlinkDirectories": ["vendor"]}}"#,
                       to: WorktreeSharing.file, in: repo.root)
        try WorktreeSharing.share(["node_modules", "api/node_modules"], in: repo.root, git: repo.git)
        try WorktreeSharing.share(["node_modules"], in: repo.root, git: repo.git)
        #expect(WorktreeSharing.shared(in: repo.root) == ["vendor", "node_modules", "api/node_modules"])
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: repo.root + "/" + WorktreeSharing.file))) as? [String: Any])
        #expect((json["permissions"] as? [String: [String]])?["allow"] == ["Bash(ls)"])
        #expect((json["worktree"] as? [String: Any])?["baseRef"] as? String == "head")

        try WorktreeSharing.stop(["node_modules", "api/node_modules"], in: repo.root)
        #expect(WorktreeSharing.shared(in: repo.root) == ["vendor"])
    }

    @Test func aNewSettingsFileIsKeptOutOfGitAndABrokenOneIsLeftAlone() throws {
        let repo = try FakeRepository()
        try WorktreeSharing.share(["node_modules"], in: repo.root, git: repo.git)
        #expect(WorktreeSharing.shared(in: repo.root) == ["node_modules"])
        #expect(try repo.run("status", "--porcelain") == "")
        try WorktreeSharing.stop(["node_modules"], in: repo.root)
        #expect(try String(contentsOfFile: repo.root + "/" + WorktreeSharing.file, encoding: .utf8).filter { !$0.isWhitespace } == "{}")

        let broken = "{ not json"
        try repo.write(broken, to: WorktreeSharing.file, in: repo.root)
        #expect(throws: WorktreeSharing.Failure.self) { try WorktreeSharing.share(["node_modules"], in: repo.root, git: repo.git) }
        #expect(try String(contentsOfFile: repo.root + "/" + WorktreeSharing.file, encoding: .utf8) == broken)
    }
}
