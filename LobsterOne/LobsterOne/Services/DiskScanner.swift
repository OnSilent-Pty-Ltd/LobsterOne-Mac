import Foundation

/// Something an agent tool left on disk, other than a worktree: a session's scratch folder, or an
/// installed version of the tool.
nonisolated struct DiskItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case scratch, version }

    enum State: Equatable, Sendable {
        /// Nothing is using it, and what it holds can be made again.
        case clearable
        /// Left alone; the word says why ("In use", "Current", "Unknown").
        case kept(String)
    }

    let path: String
    var id: String { path }
    let kind: Kind
    /// A session's title, or a tool and its version.
    let title: String
    /// The project a session ran in, or where a version is installed.
    let detail: String?
    let state: State
    let lastUsed: Date?
    /// On disk, once measured.
    var bytes: Int?
}

/// Finds scratch folders and old tool versions, and clears the ones nothing is using. Worktrees are
/// `WorktreeScanner`'s. Reads names, dates and sizes only; nothing here is uploaded.
///
/// - Scratch: `/private/tmp/claude-<uid>/<project>/<session>/`, where Claude Code sessions keep
///   temporary files. macOS empties it at restart; a Mac that is rarely restarted keeps it all.
/// - Versions: `~/.local/share/claude/versions` (the command line tool) and
///   `~/Library/Application Support/Claude/claude-code` (the copy the desktop app runs).
nonisolated enum DiskScanner {
    /// A scratch folder counts as in use for this long after it or its session was last written to.
    static let scratchWindow: TimeInterval = 24 * 3600

    static var defaultScratchRoot: String { "/private/tmp/claude-\(getuid())" }

    // MARK: - Scratch

    static func scratch(root: String = defaultScratchRoot, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                        now: Date = Date(), fileManager: FileManager = .default) -> [DiskItem] {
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
                let transcript = transcripts[session.lowercased()]
                let lastUsed = ([transcript.flatMap { modified($0.path, fileManager) }] + recentDates(in: path, fileManager)).compactMap { $0 }.max()
                let busy = lastUsed.map { now.timeIntervalSince($0) < scratchWindow } ?? true
                items.append(DiskItem(path: path, kind: .scratch,
                                      title: transcript.flatMap(sessionTitle) ?? "Untitled session",
                                      detail: transcript.flatMap(projectName),
                                      state: busy ? .kept("In use") : .clearable, lastUsed: lastUsed))
            }
        }
        return items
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
        WorktreeScanner.workingFolders(in: transcript, fromEnd: false).first.map(TeamScanner.projectName(cwd:))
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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Set(String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("/") }.map(WorktreeScanner.resolved)).sorted()
    }

    // MARK: - Clearing

    enum Failure: LocalizedError, Equatable {
        case notKnown
        case changed

        var errorDescription: String? {
            switch self {
            case .notKnown: "It is not where scratch folders or tool versions are kept."
            case .changed: "It has come into use since it was checked."
            }
        }
    }

    /// Deletes one item for good, if a fresh look still calls it clearable. The look is the scanner's
    /// own, so only a path it would list itself can go: a session's folder in the scratch root, or a
    /// version in a store.
    static func remove(_ item: DiskItem, scratchRoot: String = defaultScratchRoot, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
                       stores: [VersionStore] = defaultStores(), running: [String] = runningPrograms(), now: Date = Date(),
                       fileManager: FileManager = .default) throws {
        let fresh: [DiskItem] = switch item.kind {
        case .scratch: scratch(root: scratchRoot, claudeDirectory: claudeDirectory, now: now, fileManager: fileManager)
        case .version: versions(stores: stores, running: running, fileManager: fileManager)
        }
        guard let found = fresh.first(where: { $0.path == item.path }) else { throw Failure.notKnown }
        guard found.state == .clearable else { throw Failure.changed }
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

    private static func modified(_ path: String, _ fileManager: FileManager) -> Date? {
        try? fileManager.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
}
