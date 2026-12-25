import CoreServices
import Foundation

/// The sessions a scan looks at: all of them, or only those with something new.
nonisolated struct ClaudeScanScope: Equatable, Sendable {
    private(set) var isEverything = false
    private var projects: Set<String> = []
    /// Sessions by project folder.
    private var sessions: [String: Set<String>] = [:]

    static let nothing = ClaudeScanScope()
    static let everything = ClaudeScanScope(isEverything: true)

    private init(isEverything: Bool = false) { self.isEverything = isEverything }

    /// Adds what a changed path belongs to: a session, for its log and for anything in its own
    /// folder (`<project>/<session>/subagents/…`), or a whole project, for the project's folder.
    /// A path that is not inside `root` could be about anything, so it adds everything.
    mutating func add(path: String, under root: String) {
        guard let parts = Self.parts(of: path, under: root), let project = parts.first else {
            isEverything = true
            return
        }
        if parts.count > 1 { sessions[project, default: []].insert(parts[1]) } else { projects.insert(project) }
    }

    func includes(project: String) -> Bool {
        isEverything || projects.contains(project) || sessions[project] != nil
    }

    func includes(project: String, session: String) -> Bool {
        isEverything || projects.contains(project) || sessions[project]?.contains(session) == true
    }

    func includes(path: String, under root: String) -> Bool {
        guard let parts = Self.parts(of: path, under: root), parts.count > 1 else { return isEverything }
        return includes(project: parts[0], session: parts[1])
    }

    /// The project folder and the session a path is in; nil outside `root`.
    private static func parts(of path: String, under root: String) -> [String]? {
        guard path.hasPrefix(root + "/") else { return nil }
        var parts = path.dropFirst(root.count + 1).split(separator: "/", maxSplits: 2).prefix(2).map(String.init)
        if parts.count > 1, parts[1].hasSuffix(".jsonl") { parts[1].removeLast(".jsonl".count) }
        return parts
    }
}

/// Notes which logs change, as the file system reports it, so a scan can look at those alone.
/// Used from one queue at a time; the reports arrive on another.
nonisolated final class ClaudeLogChanges: @unchecked Sendable {
    /// What was reported since the last `take`. Apart from the watcher, since the file system holds on to it.
    private final class Inbox: @unchecked Sendable {
        private let root: String
        private let lock = NSLock()
        private var scope = ClaudeScanScope.nothing
        private var rootMoved = false

        init(root: String) { self.root = root }

        /// The reports that say "look for yourself": some were dropped, or the folder itself moved.
        private static let incomplete = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
            | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount

        func add(_ paths: [String], _ flags: UnsafePointer<FSEventStreamEventFlags>) {
            lock.withLock {
                for (index, path) in paths.enumerated() {
                    let flags = Int(flags[index])
                    if flags & kFSEventStreamEventFlagRootChanged != 0 { rootMoved = true }
                    if flags & Self.incomplete != 0 { scope = .everything } else { scope.add(path: path, under: root) }
                }
            }
        }

        func take() -> (scope: ClaudeScanScope, rootMoved: Bool) {
            lock.withLock {
                defer { scope = .nothing }
                return (scope, rootMoved)
            }
        }
    }

    private let folder: URL
    private let queue = DispatchQueue(label: "ai.lobsterone.claude-log-changes", qos: .utility)
    private var stream: FSEventStreamRef?
    private var inbox: Inbox?

    init(folder: URL) { self.folder = folder }

    deinit { stop() }

    /// What changed since the last call; everything when that is not known, as at the first call.
    /// Reports can trail the change by a moment, and then come with the next call.
    func take() -> ClaudeScanScope {
        guard let stream, let inbox else {
            start()
            return .everything
        }
        FSEventStreamFlushSync(stream)
        let (scope, rootMoved) = inbox.take()
        // The stream follows the folder it was given, not the path: a new one is started next time.
        if rootMoved { stop() }
        return scope
    }

    private func start() {
        // Changes are reported by the path with links resolved.
        guard let resolved = realpath(folder.path, nil) else { return }
        defer { free(resolved) }
        let root = String(cString: resolved)
        let inbox = Inbox(root: root)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passRetained(inbox).toOpaque(), retain: nil,
            release: { info in info.map { Unmanaged<Inbox>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []).prefix(count)
            Unmanaged<Inbox>.fromOpaque(info).takeUnretainedValue().add(Array(changed), flags)
        }
        // A scan asks for what is waiting, so the reports themselves need not come more than once a minute.
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 60,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes))
        else {
            Unmanaged.passUnretained(inbox).release()
            return
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
        self.inbox = inbox
    }

    private func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        inbox = nil
    }
}
