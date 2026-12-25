import Foundation

/// A checkout an agent worked in: under a repository's `.claude/worktrees`, or where another tool
/// that runs agents keeps the ones it makes.
nonisolated struct Worktree: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Clean, and everything on its branch is already in the main branch.
        case merged
        /// Clean, with commits the main branch does not have. They stay on the branch if the checkout goes.
        case unmerged
        /// Clean, with commits the main branch does not have and no branch or tag holds: they would go with the checkout.
        case detached
        /// Changed or new files that are in no commit, by path.
        case unsaved([String])
        /// A session wrote here lately, or git holds a lock on it.
        case inUse
        /// A folder git does not know as a worktree of this repository.
        case orphaned
        /// Git was not run here; the reason is for the person.
        case unchecked(String)
    }

    let path: String
    var id: String { path }
    /// The repository folder it belongs to.
    let repository: String
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    /// nil when HEAD is detached or could not be read.
    let branch: String?
    let state: State
    /// The latest of: the folder, its index, its HEAD, and any session that ran in it.
    let lastUsed: Date?
    /// Untracked dependency folders (or links to one) inside it, by relative path. They make git call
    /// the checkout dirty, hold nothing that an install does not bring back, and go before it does.
    var dependencies: [String] = []
    /// Files git ignores that nothing brings back (`WorktreeIgnored`), by relative path; a folder ends
    /// in a slash. Git deletes them with the checkout and does not say so.
    var ignored: [String] = []
    /// On disk, once measured.
    var bytes: Int?
    /// The tool that made it and keeps its own record of it ("Paseo", "Orca", "T3 Code"); nil for Claude Code's.
    var tool: String?

    /// The person may remove it: git sees no unsaved work, and a branch or tag keeps the commits. Its `ignored` files
    /// would go, so they are named first.
    var canRemove: Bool { state == .merged || state == .unmerged }
    /// Removing it loses nothing, so it may go in a batch or by itself.
    var isClearable: Bool { state == .merged && ignored.isEmpty }
}

nonisolated struct WorktreeSnapshot: Equatable, Sendable {
    struct Repository: Identifiable, Equatable, Sendable {
        let root: String
        var id: String { root }
        var name: String { URL(fileURLWithPath: root).lastPathComponent }
        var trees: [Worktree]
        /// Dependency folders in the main checkout that new worktrees could link to, and the ones they already do.
        var shareable: [String] = []
        var shared: [String] = []
        /// What the shareable folders take in the main checkout: about what each new worktree's own copy costs.
        var shareableBytes: Int?
    }

    let scannedAt: Date
    /// Those with at least one worktree, by name.
    var repositories: [Repository]
    /// Guarded folders sessions ran in that were not looked at, since the person has not agreed yet; by name.
    var unchecked: [String] = []
    /// Guarded folders the person agreed to and macOS refuses; by name.
    var blocked: [String] = []

    var trees: [Worktree] { repositories.flatMap(\.trees) }
    /// Merged, with no ignored files of their own: what a batch and the auto-clean may take.
    var clearable: [Worktree] { trees.filter(\.isClearable) }
    /// True once every worktree has a size.
    var isMeasured: Bool { trees.allSatisfy { $0.bytes != nil } }

    static func bytes(_ trees: [Worktree]) -> Int { trees.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// Finds the worktrees agents left behind and says which are safe to remove. Reads only; removal is
/// `WorktreeRemover`. Nothing here is uploaded.
///
/// - Repositories: the folders Claude Code sessions ran in, from the `cwd` in `projects/*/*.jsonl`.
///   The disk is not searched.
/// - Worktrees: the folders in each repository's `.claude/worktrees`, matched to git by their `.git` file,
///   and the worktrees git lists for it that sit in another tool's folder (`toolFolders`). A worktree
///   anywhere else is the person's own and is not listed.
/// - State: `git status`, with the files git ignores, then whether the branch adds anything to the main branch as last fetched.
nonisolated enum WorktreeScanner {
    static let folder = ".claude/worktrees"

    /// Where other tools keep the worktrees they make, to the tool's name. These are their defaults;
    /// a tool set up to keep them elsewhere is not followed.
    static func toolFolders(home: String = NSHomeDirectory()) -> [String: String] {
        [home + "/.paseo/worktrees": "Paseo", home + "/orca/workspaces": "Orca", home + "/.t3/worktrees": "T3 Code"]
    }
    /// Untracked folders by these names are installs, not work, when `isInstall` agrees.
    static let dependencyFolders: Set<String> = ["node_modules", ".venv", "venv"]
    /// A worktree counts as in use for this long after a session last wrote from it.
    static let inUseWindow: TimeInterval = 3600

    static func scan(claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, now: Date = Date(),
                     git: WorktreeGit? = WorktreeGit.find(), access: DiskAccess = .standard(),
                     tools: [String: String] = toolFolders()) -> WorktreeSnapshot {
        let sessions = sessions(projects: claudeDirectory.appendingPathComponent("projects"), now: now)
        // Session folders are only compared as text here; a guarded one is not touched before the person agrees.
        var guarded: [String] = []
        for folder in sessions.keys.sorted() {
            if let root = access.root(of: folder), !guarded.contains(root) { guarded.append(root) }
        }
        let blocked = access.allowed ? guarded.filter { DiskAccess.isBlocked($0) } : []
        let repositories = repositories(for: sessions.keys, access: access, tools: tools).compactMap { root -> WorktreeSnapshot.Repository? in
            let trees = worktrees(in: root, sessions: sessions, now: now, git: git, tools: tools)
            return trees.isEmpty ? nil : WorktreeSnapshot.Repository(root: root, trees: trees, shareable: WorktreeSharing.candidates(in: root),
                                                                     shared: WorktreeSharing.shared(in: root))
        }
        return WorktreeSnapshot(scannedAt: now, repositories: repositories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                                unchecked: access.allowed ? [] : guarded.map(DiskAccess.name), blocked: blocked.map(DiskAccess.name))
    }

    // MARK: - Sessions

    /// Where sessions ran, and when each folder last had one writing. A project folder is named for
    /// where its sessions started, so the newest transcript's opening gives that; a session can move
    /// into a worktree later, so transcripts still being written are also read at their end.
    static func sessions(projects: URL, now: Date, fileManager: FileManager = .default) -> [String: Date] {
        var result: [String: Date] = [:]
        func note(_ cwd: String, _ date: Date) {
            let path = URL(fileURLWithPath: cwd).standardizedFileURL.path
            if result[path].map({ $0 < date }) ?? true { result[path] = date }
        }
        let folders = (try? fileManager.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let transcripts = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.pathExtension == "jsonl" }
                .compactMap { url in (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) } }
            guard let newest = transcripts.max(by: { $0.1 < $1.1 }) else { continue }
            if let cwd = workingFolders(in: newest.0, fromEnd: false).first { note(cwd, newest.1) }
            for (url, modified) in transcripts where now.timeIntervalSince(modified) < inUseWindow {
                for cwd in workingFolders(in: url, fromEnd: true) { note(cwd, modified) }
            }
        }
        return result
    }

    private static let cwdPattern = try! NSRegularExpression(pattern: #""cwd":("(?:[^"\\]|\\.)*")"#)

    /// The `cwd` values in the first or last 64 KB of a transcript, in order, each once. Matched in
    /// the text, since a line can be longer than what is read; a quoted `"cwd"` inside another
    /// string is escaped there and does not match.
    static func workingFolders(in transcript: URL, fromEnd: Bool) -> [String] {
        let text = read(transcript, fromEnd: fromEnd)
        var found: [String] = []
        for match in cwdPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text),
                  let cwd = try? JSONDecoder().decode(String.self, from: Data(text[range].utf8)),
                  cwd.hasPrefix("/"), !found.contains(cwd) else { continue }
            found.append(cwd)
        }
        return found
    }

    /// The first or last 64 KB of a transcript, as text.
    static func read(_ transcript: URL, fromEnd: Bool) -> String {
        guard let handle = try? FileHandle(forReadingFrom: transcript) else { return "" }
        defer { try? handle.close() }
        let length = 65_536
        if fromEnd, let end = try? handle.seekToEnd(), end > UInt64(length) { try? handle.seek(toOffset: end - UInt64(length)) }
        else { try? handle.seek(toOffset: 0) }
        return String(decoding: handle.readData(ofLength: length), as: UTF8.self)
    }

    // MARK: - Repositories

    /// The folders with a `.claude/worktrees`, or with a worktree in another tool's folder, among:
    /// each session folder, the folders above it, the ones directly inside it (for a folder that
    /// holds several repositories), and the repository of a session that ran in another tool's
    /// worktree. A folder `access` does not let through is neither listed nor asked about.
    static func repositories(for folders: some Sequence<String>, access: DiskAccess = .open, tools: [String: String] = [:],
                             fileManager: FileManager = .default) -> [String] {
        var candidates: Set<String> = []
        for folder in folders {
            if tool(for: folder, in: tools) != nil {
                if let root = repository(ofWorktree: folder, fileManager: fileManager) { candidates.insert(root) }
                continue
            }
            if let range = folder.range(of: "/\(Self.folder)/") {
                candidates.insert(String(folder[..<range.lowerBound]))
                continue
            }
            var url = URL(fileURLWithPath: folder)
            while url.path != "/" {
                candidates.insert(url.path)
                url.deleteLastPathComponent()
            }
            guard access.mayRead(folder) else { continue }
            for child in (try? fileManager.contentsOfDirectory(atPath: folder)) ?? [] where !child.hasPrefix(".") {
                candidates.insert(folder + "/" + child)
            }
        }
        return candidates.filter {
            access.mayRead($0) && (isDirectory($0 + "/" + Self.folder, fileManager) || !toolWorktrees(of: $0, tools: tools, fileManager).isEmpty)
        }.sorted()
    }

    /// The tool whose folder the path is inside, if any. Compared as text: the path itself is not
    /// touched, since it can be in a folder the person has not agreed to yet.
    static func tool(for path: String, in tools: [String: String] = toolFolders()) -> String? {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        return tools.first { path.hasPrefix($0.key + "/") || path.hasPrefix(resolved($0.key) + "/") }?.value
    }

    /// The repository a folder is a linked worktree of, from the `.git` file in it or above it.
    /// nil in a main checkout, in a submodule, and outside git.
    static func repository(ofWorktree path: String, fileManager: FileManager = .default) -> String? {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if fileManager.fileExists(atPath: url.path + "/.git") {
                guard let link = gitdir(in: url.path, fileManager),
                      let range = link.range(of: "/.git/worktrees/", options: .backwards) else { return nil }
                return URL(fileURLWithPath: String(link[..<range.lowerBound])).standardizedFileURL.path
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    /// The repository a session folder belongs to when that folder is a worktree: by Claude Code's
    /// layout, or from git for a worktree in another tool's folder. nil when it is not one, and
    /// for another tool's worktree that is gone.
    static func repository(ofSession folder: String, tools: [String: String] = toolFolders()) -> String? {
        if let range = folder.range(of: "/\(Self.folder)/") { return String(folder[..<range.lowerBound]) }
        return tool(for: folder, in: tools) == nil ? nil : repository(ofWorktree: folder)
    }

    /// The worktrees git lists for the repository that sit in another tool's folder, to the tool's name.
    static func toolWorktrees(of root: String, tools: [String: String], _ fileManager: FileManager = .default) -> [String: String] {
        guard !tools.isEmpty else { return [:] }
        let records = root + "/.git/worktrees"
        var found: [String: String] = [:]
        for name in (try? fileManager.contentsOfDirectory(atPath: records)) ?? [] {
            // Each record names the worktree's `.git` file.
            guard let text = try? String(contentsOfFile: records + "/" + name + "/gitdir", encoding: .utf8),
                  let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("/") else { continue }
            let path = URL(fileURLWithPath: String(line)).deletingLastPathComponent().standardizedFileURL.path
            if let tool = tool(for: path, in: tools), isDirectory(path, fileManager) { found[path] = tool }
        }
        return found
    }

    // MARK: - Worktrees

    static func worktrees(in root: String, sessions: [String: Date], now: Date, git: WorktreeGit?,
                          tools: [String: String] = [:], fileManager: FileManager = .default) -> [Worktree] {
        let folder = root + "/" + Self.folder
        let names = ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        let made = toolWorktrees(of: root, tools: tools, fileManager)
        let paths = names.map { folder + "/" + $0 }.filter { isDirectory($0, fileManager) } + made.keys.sorted()
        guard !paths.isEmpty else { return [] }
        // One answer for the repository: its worktrees share its config and its main branch.
        let refusal = git.map { $0.refusal(in: root) } ?? "Git was not found on this Mac."
        let base = refusal == nil ? git.flatMap { mainBranch(in: root, git: $0) } : nil
        return paths.map { classify($0, repository: root, base: base, refusal: refusal, sessions: sessions, now: now, git: git, tool: made[$0]) }
    }

    /// One worktree's state now. Also run again just before a removal.
    static func classify(_ path: String, repository root: String, sessions: [String: Date], now: Date,
                         git: WorktreeGit?) -> Worktree {
        let refusal = git.map { $0.refusal(in: root) } ?? "Git was not found on this Mac."
        let base = refusal == nil ? git.flatMap { mainBranch(in: root, git: $0) } : nil
        return classify(path, repository: root, base: base, refusal: refusal, sessions: sessions, now: now, git: git)
    }

    private static func classify(_ path: String, repository root: String, base: String?, refusal: String?,
                                 sessions: [String: Date], now: Date, git: WorktreeGit?, tool: String? = nil,
                                 fileManager: FileManager = .default) -> Worktree {
        let lastSession = sessions.filter { $0.key == path || $0.key.hasPrefix(path + "/") }.values.max()
        guard let link = gitFolder(of: path, repository: root, fileManager) else {
            return Worktree(path: path, repository: root, branch: nil, state: .orphaned,
                            lastUsed: [modified(path, fileManager), lastSession].compactMap { $0 }.max(), tool: tool)
        }
        let head = (try? String(contentsOfFile: link + "/HEAD", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = head.flatMap { $0.hasPrefix("ref: refs/heads/") ? String($0.dropFirst("ref: refs/heads/".count)) : nil }
        let lastUsed = [modified(path, fileManager), modified(link + "/index", fileManager), modified(link + "/HEAD", fileManager), lastSession]
            .compactMap { $0 }.max()
        func tree(_ state: Worktree.State, dependencies: [String] = [], ignored: [String] = []) -> Worktree {
            Worktree(path: path, repository: root, branch: branch, state: state, lastUsed: lastUsed, dependencies: dependencies,
                     ignored: ignored, tool: tool)
        }

        let busy = lastSession.map { now.timeIntervalSince($0) < inUseWindow } ?? false
        if busy || fileManager.fileExists(atPath: link + "/locked") { return tree(.inUse) }
        guard let git else { return tree(.unchecked("Git was not found on this Mac.")) }
        if let refusal { return tree(.unchecked(refusal)) }
        // A worktree can carry config of its own.
        if let refusal = git.refusal(in: path) { return tree(.unchecked(refusal)) }

        // Untracked files are asked for by name: the person's own config may hide them. Ignored ones
        // are asked for too, since a removal deletes them and git does not object.
        guard let status = git.run(["status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignored=traditional"], in: path), status.ok else {
            return tree(.unchecked("Git could not read it."))
        }
        let (work, installs, entries) = changes(in: status.text)
        let dependencies = installs.filter { isInstall(path + "/" + $0, fileManager) }
        let unsaved = work + installs.filter { !dependencies.contains($0) }
        if !unsaved.isEmpty { return tree(.unsaved(unsaved), dependencies: dependencies) }
        let ignored = WorktreeIgnored.irreplaceable(entries, in: path, fileManager: fileManager)
        let commit = git.run(["rev-parse", "--verify", "-q", "HEAD^{commit}"], in: path).flatMap { $0.ok ? $0.line : nil }
        if let base, let commit, isMerged(commit, into: base, in: path, objects: link + "/../../objects", git: git) {
            return tree(.merged, dependencies: dependencies, ignored: ignored)
        }
        let held = branch != nil || commit.map { isHeld($0, in: path, git: git) } ?? false
        return tree(held ? .unmerged : .detached, dependencies: dependencies, ignored: ignored)
    }

    /// Whether a branch, a remote's branch or a tag leads to `commit`, so it outlives a checkout that is on no branch.
    private static func isHeld(_ commit: String, in folder: String, git: WorktreeGit) -> Bool {
        let refs = git.run(["for-each-ref", "--count=1", "--format=%(refname)", "--contains", commit, "refs/heads", "refs/remotes", "refs/tags"], in: folder)
        guard let refs, refs.ok else { return false }
        return !refs.line.isEmpty
    }

    /// Whether a folder with one of the `dependencyFolders` names is an install. Anyone can call a
    /// folder `venv`, so that one must also hold the file Python puts in each; a link holds nothing of its own.
    static func isInstall(_ path: String, _ fileManager: FileManager = .default) -> Bool {
        if URL(fileURLWithPath: path).lastPathComponent == "node_modules" { return true }
        if (try? fileManager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeSymbolicLink { return true }
        return fileManager.fileExists(atPath: path + "/pyvenv.cfg")
    }

    /// Whether the checkout has submodules. Git refuses to remove one that does.
    static func hasSubmodules(_ path: String, repository root: String, git: WorktreeGit, _ fileManager: FileManager = .default) -> Bool {
        guard let link = gitFolder(of: path, repository: root, fileManager),
              let index = git.run(["ls-files", "--stage"], in: path), index.ok else { return true }
        let modules = (try? fileManager.contentsOfDirectory(atPath: link + "/modules")) ?? []
        // 160000 is the mode git gives a submodule's entry.
        return !modules.isEmpty || index.text.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("160000 ") }
    }

    /// The paths in `git status --porcelain=v1 -z`, split into work, untracked folders named like
    /// dependencies, and what git ignores (a folder keeps its slash).
    static func changes(in status: String) -> (unsaved: [String], dependencies: [String], ignored: [String]) {
        var unsaved: [String] = []
        var dependencies: [String] = []
        var ignored: [String] = []
        var entries = status.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let entry = entries.next() {
            guard entry.count > 3 else { continue }
            let code = entry.prefix(2)
            var path = String(entry.dropFirst(3))
            // A rename or copy is followed by the path it came from.
            if code.contains("R") || code.contains("C") { _ = entries.next() }
            if code == "!!" {
                ignored.append(path)
                continue
            }
            if path.hasSuffix("/") { path.removeLast() }
            if code == "??", dependencyFolders.contains(URL(fileURLWithPath: path).lastPathComponent) {
                dependencies.append(path)
            } else {
                unsaved.append(path)
            }
        }
        return (unsaved, dependencies, ignored)
    }

    // MARK: - Git

    /// The worktree's own folder inside the repository's `.git/worktrees`, read from its `.git` file.
    /// nil unless that file is a plain file pointing into this repository.
    static func gitFolder(of path: String, repository root: String, _ fileManager: FileManager = .default) -> String? {
        guard let link = gitdir(in: path, fileManager).map(resolved),
              link.hasPrefix(resolved(root + "/.git/worktrees") + "/"), isDirectory(link, fileManager),
              fileManager.fileExists(atPath: link + "/HEAD") else { return nil }
        return link
    }

    /// Where a folder's `.git` file points, as a full path. nil unless `.git` is a plain file that says.
    private static func gitdir(in path: String, _ fileManager: FileManager) -> String? {
        let file = path + "/.git"
        guard (try? fileManager.attributesOfItem(atPath: file)[.type] as? FileAttributeType) == .typeRegular,
              let text = try? String(contentsOfFile: file, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("gitdir: ") else { return nil }
        let target = String(line.dropFirst("gitdir: ".count)).trimmingCharacters(in: .whitespaces)
        return target.hasPrefix("/") ? target : path + "/" + target
    }

    /// The commit the remote's default branch was at when last fetched; a local `main` or `master`
    /// when there is no remote. Nothing is fetched, so a stale checkout reads fewer worktrees as merged, never more.
    static func mainBranch(in root: String, git: WorktreeGit) -> String? {
        var refs: [String] = []
        if let head = git.run(["symbolic-ref", "-q", "refs/remotes/origin/HEAD"], in: root), head.ok { refs.append(head.line) }
        refs += ["refs/remotes/origin/main", "refs/remotes/origin/master", "refs/heads/main", "refs/heads/master"]
        for ref in refs {
            if let commit = git.run(["rev-parse", "--verify", "-q", ref + "^{commit}"], in: root), commit.ok { return commit.line }
        }
        return nil
    }

    /// Whether `commit` adds nothing to `base`. Three ways a branch gets there: merged as it is; one
    /// commit at a time (rebase, cherry-pick, a one-commit squash); or squashed into one commit, which
    /// only shows by merging the two and finding `base` unchanged. That trial merge writes its
    /// objects to a scratch folder, so the repository itself is not touched.
    static func isMerged(_ commit: String, into base: String, in folder: String, objects: String, git: WorktreeGit,
                         fileManager: FileManager = .default) -> Bool {
        if git.run(["merge-base", "--is-ancestor", commit, base], in: folder)?.ok == true { return true }
        if let cherry = git.run(["cherry", base, commit], in: folder), cherry.ok {
            let lines = cherry.text.split(whereSeparator: \.isNewline)
            if !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix("-") }) { return true }
        }
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("lobsterone-merge-\(UUID().uuidString)")
        guard (try? fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)) != nil else { return false }
        defer { try? fileManager.removeItem(at: scratch) }
        let environment = ["GIT_OBJECT_DIRECTORY": scratch.path, "GIT_ALTERNATE_OBJECT_DIRECTORIES": resolved(objects)]
        guard let trial = git.run(["merge-tree", "--write-tree", base, commit], in: folder, environment: environment), trial.ok,
              let tree = git.run(["rev-parse", "--verify", "-q", base + "^{tree}"], in: folder), tree.ok else { return false }
        return trial.text.split(whereSeparator: \.isNewline).first.map(String.init) == tree.line
    }

    // MARK: - Size

    /// Bytes on disk, counting what each file occupies. Links are not followed, so a shared
    /// `node_modules` counts once, where it really is.
    static func size(of path: String, fileManager: FileManager = .default) -> Int {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = fileManager.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys) else { return 0 }
        var total = 0
        for case let url as URL in files {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += values.totalFileAllocatedSize ?? 0
        }
        return total
    }

    // MARK: - Files

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        var directory: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }

    private static func modified(_ path: String, _ fileManager: FileManager) -> Date? {
        try? fileManager.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
}
