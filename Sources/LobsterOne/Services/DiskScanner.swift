import Foundation

/// Something an agent tool left on disk, other than a worktree: a session's scratch folder, an
/// installed version of the tool, an Xcode build folder for a checkout that is gone, a tool npx fetched,
/// or a simulator (see `DiskSimulators.swift`).
nonisolated struct DiskItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case scratch, version, build, npx, simulator }

    enum State: Equatable, Sendable {
        /// Nothing is using it, and what it holds can be made again.
        case clearable
        /// Left alone; the word says why ("In use", "Current", "Unknown").
        case kept(String)

        /// Someone's repository, whose work may be nowhere else.
        static let checkout = State.kept("Git checkout")
    }

    let path: String
    var id: String { path }
    let kind: Kind
    /// A session's title, a tool and its version, a project's name, or the packages npx fetched.
    let title: String
    /// The project a session ran in, where a version is installed, or the checkout a build was for.
    let detail: String?
    let state: State
    let lastUsed: Date?
    /// On disk, once measured.
    var bytes: Int?
}

/// Finds scratch folders, old tool versions, orphaned build folders and stale npx tools, and clears the ones nothing is using. Worktrees are
/// `WorktreeScanner`'s. Reads names, dates and sizes only; nothing here is uploaded.
///
/// - Scratch: `/private/tmp/claude-<uid>/<project>/<session>/`, where Claude Code sessions keep
///   temporary files. macOS empties it at restart; a Mac that is rarely restarted keeps it all.
///   One with a git checkout anywhere in it is kept.
/// - Versions: `~/.local/share/claude/versions` (the command line tool) and
///   `~/Library/Application Support/Claude/claude-code` (the copy the desktop app runs).
/// - Builds: `~/Library/Developer/Xcode/DerivedData`. Xcode keeps one folder per checkout path, so
///   every worktree that was built leaves one. Only those whose checkout no longer exists are listed.
/// - npx: `~/.npm/_npx`, where `npx` keeps each tool it ran: MCP servers and command line tools, mostly.
nonisolated enum DiskScanner {
    /// A scratch folder counts as in use for this long after it or its session was last written to.
    static let scratchWindow: TimeInterval = 24 * 3600

    static var defaultScratchRoot: String { "/private/tmp/claude-\(getuid())" }

    // MARK: - Scratch

    /// `only` looks at that one session folder, for the check before it is cleared.
    static func scratch(root: String = defaultScratchRoot, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                        only: String? = nil, now: Date = Date(), fileManager: FileManager = .default) -> [DiskItem] {
        // Anyone on this Mac can make a folder in /private/tmp, or a link there to somewhere else.
        guard isOwnDirectory(root, fileManager) else { return [] }
        let transcripts = transcripts(projects: claudeDirectory.appendingPathComponent("projects"), fileManager)
        var items: [DiskItem] = []
        for project in children(of: root, fileManager) where isRealDirectory(root + "/" + project, fileManager) {
            let folder = root + "/" + project
            let sessions = children(of: folder, fileManager).filter { UUID(uuidString: $0) != nil && isRealDirectory(folder + "/" + $0, fileManager) }
            if sessions.isEmpty {
                // Not a session's folder: something a session or the person put here by hand.
                items.append(DiskItem(path: folder, kind: .scratch, title: project, detail: nil, state: .kept("Unknown"),
                                      lastUsed: modified(folder, fileManager)))
                continue
            }
            for session in sessions {
                let path = folder + "/" + session
                guard only == nil || only == path else { continue }
                let transcript = transcripts[session.lowercased()]
                let lastUsed = ([transcript.flatMap { modified($0.path, fileManager) }] + recentDates(in: path, fileManager)).compactMap { $0 }.max()
                let busy = lastUsed.map { now.timeIntervalSince($0) < scratchWindow } ?? true
                let state: DiskItem.State = busy ? .kept("In use") : hasCheckout(path, fileManager) ? .checkout : .clearable
                items.append(DiskItem(path: path, kind: .scratch,
                                      title: transcript.flatMap(sessionTitle) ?? "Untitled session",
                                      detail: transcript.flatMap(projectName),
                                      state: state, lastUsed: lastUsed))
            }
        }
        return items
    }

    /// Whether a repository or a worktree sits anywhere in the folder. Links are not followed.
    private static func hasCheckout(_ path: String, _ fileManager: FileManager) -> Bool {
        guard let files = fileManager.enumerator(atPath: path) else { return true }
        for case let file as String in files where file == ".git" || file.hasSuffix("/.git") { return true }
        return false
    }

    /// Every session transcript by its id.
    private static func transcripts(projects: URL, _ fileManager: FileManager) -> [String: URL] {
        var result: [String: URL] = [:]
        for folder in (try? fileManager.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "jsonl" {
                result[file.deletingPathExtension().lastPathComponent.lowercased()] = file
            }
        }
        return result
    }

    private static let titlePattern = try! NSRegularExpression(pattern: #""type":"custom-title","customTitle":("(?:[^"\\]|\\.)*")"#)

    /// The title Claude Code gave the session, from the last one written near the end of its
    /// transcript, else the first near the start.
    static func sessionTitle(_ transcript: URL) -> String? {
        for fromEnd in [true, false] {
            let text = WorktreeScanner.read(transcript, fromEnd: fromEnd)
            let matches = titlePattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            guard let match = fromEnd ? matches.last : matches.first, let range = Range(match.range(at: 1), in: text),
                  let title = try? JSONDecoder().decode(String.self, from: Data(text[range].utf8)), !title.isEmpty else { continue }
            return title
        }
        return nil
    }

    private static func projectName(_ transcript: URL) -> String? {
        WorktreeScanner.workingFolders(in: transcript, fromEnd: false).first.map { TeamScanner.projectName(cwd: $0) }
    }

    /// When the folder and what is one and two levels inside it were last changed. Deeper files are
    /// not walked: a write there also touches a folder above it often enough, and the session's own
    /// transcript is the better sign.
    private static func recentDates(in path: String, _ fileManager: FileManager) -> [Date?] {
        var dates = [modified(path, fileManager)]
        for child in children(of: path, fileManager) {
            dates.append(modified(path + "/" + child, fileManager))
            for grandchild in children(of: path + "/" + child, fileManager) {
                dates.append(modified(path + "/" + child + "/" + grandchild, fileManager))
            }
        }
        return dates
    }

    // MARK: - Versions

    struct VersionStore: Equatable, Sendable {
        let folder: String
        /// "Command line" or "Desktop app".
        let label: String
        /// The version a launcher points at, when there is one.
        let current: String?
    }

    static func defaultStores(home: String = NSHomeDirectory()) -> [VersionStore] {
        [
            VersionStore(folder: home + "/.local/share/claude/versions", label: "Command line",
                         current: WorktreeScanner.resolved(home + "/.local/bin/claude")),
            VersionStore(folder: home + "/Library/Application Support/Claude/claude-code", label: "Desktop app", current: nil),
        ]
    }

    /// Installed versions of Claude Code. Kept: the one the launcher points at, the newest in each
    /// store, and any a running process was started from. The rest are old.
    static func versions(stores: [VersionStore] = defaultStores(), running: [String] = runningPrograms(),
                         fileManager: FileManager = .default) -> [DiskItem] {
        stores.flatMap { store -> [DiskItem] in
            let names = children(of: store.folder, fileManager).filter(isVersion).sorted { isOlder($0, than: $1) }
            let current = store.current.map(WorktreeScanner.resolved)
            return names.map { name in
                let path = store.folder + "/" + name
                let resolved = WorktreeScanner.resolved(path)
                let state: DiskItem.State =
                    running.contains(where: { $0 == resolved || $0.hasPrefix(resolved + "/") }) ? .kept("In use")
                    : resolved == current || name == names.last ? .kept("Current")
                    : .clearable
                return DiskItem(path: path, kind: .version, title: "Claude Code \(name)", detail: store.label, state: state,
                                lastUsed: modified(path, fileManager))
            }
        }
    }

    static func isVersion(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    /// By number, part by part: 2.1.99 is older than 2.1.325.
    static func isOlder(_ a: String, than b: String) -> Bool {
        let (x, y) = (a.split(separator: ".").map { Int($0) ?? 0 }, b.split(separator: ".").map { Int($0) ?? 0 })
        for index in 0..<max(x.count, y.count) {
            let (p, q) = (index < x.count ? x[index] : 0, index < y.count ? y[index] : 0)
            if p != q { return p < q }
        }
        return false
    }

    /// The program file of every running process, with links followed.
    static func runningPrograms() -> [String] {
        Set(ps("comm=").filter { $0.hasPrefix("/") }.map(WorktreeScanner.resolved)).sorted()
    }

    // MARK: - Builds

    static var defaultDerivedData: String { NSHomeDirectory() + "/Library/Developer/Xcode/DerivedData" }

    /// Xcode build folders whose project is no longer on disk. Folders for projects that still exist
    /// are Xcode's working state and are not listed; neither is one with no record of its project.
    ///
    /// A project in a folder macOS guards is only judged gone once the person has agreed to have that
    /// folder looked at and macOS lets it be: a folder the app may not read looks empty, not absent.
    static func builds(derivedData: String = defaultDerivedData, now: Date = Date(), access: DiskAccess = .standard(),
                       fileManager: FileManager = .default) -> [DiskItem] {
        var readable: [String: Bool] = [:]
        func mayJudge(_ workspace: String) -> Bool {
            guard let root = access.root(of: workspace) else { return true }
            guard access.allowed else { return false }
            if let known = readable[root] { return known }
            let ok = !DiskAccess.isBlocked(root, fileManager: fileManager)
            readable[root] = ok
            return ok
        }
        return builds(derivedData: derivedData, now: now, mayJudge: mayJudge, fileManager: fileManager)
    }

    private static func builds(derivedData: String, now: Date, mayJudge: (String) -> Bool, fileManager: FileManager) -> [DiskItem] {
        children(of: derivedData, fileManager).compactMap { name -> DiskItem? in
            let path = derivedData + "/" + name
            guard isRealDirectory(path, fileManager),
                  let data = fileManager.contents(atPath: path + "/info.plist"),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let workspace = plist["WorkspacePath"] as? String, workspace.hasPrefix("/"), mayJudge(workspace),
                  !fileManager.fileExists(atPath: workspace), !isOnMissingVolume(workspace, fileManager) else { return nil }
            let lastUsed = modified(path, fileManager)
            // A build just made for a checkout that was then removed may still be linking.
            let fresh = lastUsed.map { now.timeIntervalSince($0) < scratchWindow } ?? true
            return DiskItem(path: path, kind: .build, title: projectTitle(name), detail: abbreviated(workspace),
                            state: fresh ? .kept("In use") : .clearable, lastUsed: lastUsed)
        }
    }

    /// A project on an external disk that is not plugged in is away, not gone.
    static func isOnMissingVolume(_ path: String, _ fileManager: FileManager = .default) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "Volumes" else { return false }
        return !fileManager.fileExists(atPath: "/Volumes/" + parts[1])
    }

    /// "LobsterOne-hggnsnmyhfyrypdqsbobuosemdph" reads as "LobsterOne".
    static func projectTitle(_ folder: String) -> String {
        guard let dash = folder.lastIndex(of: "-"), dash != folder.startIndex,
              folder[folder.index(after: dash)...].allSatisfy(\.isLetter) else { return folder }
        return String(folder[..<dash])
    }

    private static func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: - npx

    static var defaultNpxRoot: String { NSHomeDirectory() + "/.npm/_npx" }
    /// A tool npx fetched counts as stale once nothing in it has changed for this long. npx fetches it again when asked.
    static let npxWindow: TimeInterval = 30 * 24 * 3600

    /// The tools `npx` has kept. Kept: any used in the last 30 days, and any a running command names.
    static func npx(root: String = defaultNpxRoot, running: [String] = runningCommands(), now: Date = Date(),
                    fileManager: FileManager = .default) -> [DiskItem] {
        children(of: root, fileManager).compactMap { name -> DiskItem? in
            let path = root + "/" + name
            guard isRealDirectory(path, fileManager), fileManager.fileExists(atPath: path + "/package.json") else { return nil }
            let lastUsed = [path, path + "/package.json", path + "/node_modules", path + "/node_modules/.package-lock.json"]
                .compactMap { modified($0, fileManager) }.max()
            let state: DiskItem.State =
                running.contains(where: { $0.contains(path + "/") }) ? .kept("In use")
                : lastUsed.map({ now.timeIntervalSince($0) < npxWindow }) ?? true ? .kept("Recent")
                : .clearable
            return DiskItem(path: path, kind: .npx, title: npxTitle(path + "/package.json", fileManager) ?? name, detail: nil,
                            state: state, lastUsed: lastUsed)
        }
    }

    /// The packages the entry was made for, from its package.json: "tsx", or "@scope/a, b".
    private static func npxTitle(_ file: String, _ fileManager: FileManager) -> String? {
        guard let data = fileManager.contents(atPath: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let names = (json["dependencies"] as? [String: Any])?.keys.sorted(), !names.isEmpty else { return nil }
        return names.joined(separator: ", ")
    }

    /// The full command line of every running process.
    static func runningCommands() -> [String] {
        ps("command=")
    }

    private static func ps(_ column: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", column]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Where each kind is looked for. The defaults are the real places; tests pass their own.
    struct Places: Equatable, Sendable {
        var scratch = DiskScanner.defaultScratchRoot
        var stores = DiskScanner.defaultStores()
        var derivedData = DiskScanner.defaultDerivedData
        var npx = DiskScanner.defaultNpxRoot
        /// CoreSimulator's devices folder, and the `simctl` to read and delete them with; nil skips simulators.
        var simulators = DiskScanner.defaultSimulatorRoot
        var simctl: String? = DiskScanner.findSimctl()
    }

    /// Everything but worktrees, in one pass.
    static func scan(places: Places = Places(), claudeDirectory: URL = TeamScanner.defaultClaudeDirectory, now: Date = Date(),
                     access: DiskAccess = .standard()) -> [DiskItem] {
        scratch(root: places.scratch, claudeDirectory: claudeDirectory, now: now) + versions(stores: places.stores)
            + builds(derivedData: places.derivedData, now: now, access: access) + npx(root: places.npx, now: now)
            + simulators(root: places.simulators, simctl: places.simctl, now: now)
    }

    // MARK: - Clearing

    enum Failure: LocalizedError, Equatable {
        case notKnown
        case changed
        case simctlFailed

        var errorDescription: String? {
            switch self {
            case .notKnown: "It is not where the app looks for leftovers."
            case .changed: "It has come into use since it was checked."
            case .simctlFailed: "Xcode could not delete it. Is Simulator using it?"
            }
        }
    }

    /// Deletes one item for good, if a fresh look still calls it clearable. The look is the scanner's
    /// own, so only a path it would list itself can go.
    static func remove(_ item: DiskItem, places: Places = Places(), claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                       running: [String]? = nil, now: Date = Date(), access: DiskAccess = .standard(),
                       fileManager: FileManager = .default) throws {
        let fresh: [DiskItem] = switch item.kind {
        case .scratch: scratch(root: places.scratch, claudeDirectory: claudeDirectory, only: item.path, now: now, fileManager: fileManager)
        case .version: versions(stores: places.stores, running: running ?? runningPrograms(), fileManager: fileManager)
        case .build: builds(derivedData: places.derivedData, now: now, access: access, fileManager: fileManager)
        case .npx: npx(root: places.npx, running: running ?? runningCommands(), now: now, fileManager: fileManager)
        case .simulator: simulators(root: places.simulators, simctl: places.simctl, now: now, fileManager: fileManager)
        }
        guard let found = fresh.first(where: { $0.path == item.path }) else { throw Failure.notKnown }
        guard found.state == .clearable else { throw Failure.changed }
        if found.kind == .simulator, let simctl = places.simctl {
            try deleteSimulator(found, simctl: simctl)
            return
        }
        try fileManager.removeItem(atPath: found.path)
    }

    // MARK: - Size

    /// Bytes on disk for a folder or a single file.
    static func size(of path: String, fileManager: FileManager = .default) -> Int {
        if isRealDirectory(path, fileManager) { return WorktreeScanner.size(of: path, fileManager: fileManager) }
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        return values?.isRegularFile == true ? values?.totalFileAllocatedSize ?? 0 : 0
    }

    // MARK: - Files

    private static func children(of path: String, _ fileManager: FileManager) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: path)) ?? []).sorted()
    }

    /// A folder itself, not a link to one: nothing here follows a link out of where it was looking.
    private static func isRealDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
    }

    /// A real folder that belongs to the person running the app.
    private static func isOwnDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeDirectory && attributes[.ownerAccountID] as? UInt32 == getuid()
    }

    private static func modified(_ path: String, _ fileManager: FileManager) -> Date? {
        try? fileManager.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
}
