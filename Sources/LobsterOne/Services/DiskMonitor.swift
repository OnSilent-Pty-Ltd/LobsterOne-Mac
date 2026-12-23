import Combine
import Foundation

/// Holds what the Disk window shows: the worktrees (through `WorktreeMonitor`), scratch folders, old
/// tool versions, orphaned build folders, stale npx tools, and how much the session history takes.
/// Scans off the main thread, sizes after. Everything the person starts from the window goes through
/// here, so one place knows what is in flight and what it came to.
@MainActor
final class DiskMonitor: ObservableObject {
    /// The popover opening does not start a scan more often than this.
    static let minimumInterval: TimeInterval = 600

    /// What the last thing the person started came to, said once at the top of the window.
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        /// "Freed 1.92 GB".
        let text: String
        /// What went to the Trash instead: not free until the Trash is emptied.
        var trashedBytes = 0

        static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
    }

    let worktrees: WorktreeMonitor
    /// Spotlight, Time Machine and iCloud, for the "Keep this Mac fast" pages.
    let speed: MacSpeedMonitor
    /// Everything but the worktrees; nil until the first scan.
    @Published private(set) var items: [DiskItem]?
    /// `~/.claude/projects`. Shown, never cleared: it is the person's record, and Claude Code expires it itself.
    @Published private(set) var historyBytes: Int?
    @Published private(set) var isRefreshing = false
    /// Items being cleared now, by path.
    @Published private(set) var clearing: Set<String> = []
    /// How far a clearing in flight has got.
    @Published private(set) var progress: (done: Int, total: Int)?
    /// Why items from the last clearing are still here; cleared by the next one.
    @Published private(set) var kept: [String] = []

    /// Hides the "left as it was" note once the person has read it.
    func dismissKept() { kept = [] }
    @Published var notice: Notice?
    /// When the last full look finished.
    @Published private(set) var scannedAt: Date?

    private let claudeDirectory: URL
    private let places: DiskScanner.Places
    private let now: () -> Date
    private var defaults: UserDefaults { worktrees.defaults }
    /// Sizes by path, good while the item's last use has not moved.
    private var sizes: [String: (lastUsed: Date?, bytes: Int)] = [:]
    private var forwarding: AnyCancellable?
    private var speedForwarding: AnyCancellable?

    init(worktrees: WorktreeMonitor? = nil, claudeDirectory: URL = TeamScanner.defaultClaudeDirectory,
         places: DiskScanner.Places = DiskScanner.Places(),
         now: @escaping () -> Date = Date.init) {
        let worktrees = worktrees ?? WorktreeMonitor()
        self.worktrees = worktrees
        self.speed = MacSpeedMonitor(claudeDirectory: claudeDirectory, defaults: worktrees.defaults)
        self.claudeDirectory = claudeDirectory
        self.places = places
        self.now = now
        // Views watch this one object; a change in the worktrees is a change here.
        forwarding = worktrees.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        speedForwarding = speed.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    #if DEBUG
    /// For the render test: the window as it stands before the first look has come back. A look
    /// asked for meanwhile is skipped, as it would be while a real one runs.
    func showAsLooking() {
        isRefreshing = true
        worktrees.showAsLooking()
    }
    #endif

    func items(_ kind: DiskItem.Kind) -> [DiskItem] { (items ?? []).filter { $0.kind == kind } }
    /// What "Clear it all" takes. Simulators are left to their own page: one can hold an app's data
    /// someone still wants, so they go only when the person asks for them there.
    var clearable: [DiskItem] { (items ?? []).filter { $0.state == .clearable && $0.kind != .simulator } }
    /// True once the worktrees, every item and the history have a size.
    var isMeasured: Bool {
        (worktrees.snapshot?.isMeasured ?? false) && items?.allSatisfy { $0.bytes != nil } == true && historyBytes != nil
    }

    /// Something the person started is still running: a look, a clearing, a removal.
    var isBusy: Bool { isRefreshing || worktrees.isRefreshing || isWorking }
    /// Files are being deleted right now.
    var isWorking: Bool { !clearing.isEmpty || !worktrees.removing.isEmpty }

    /// "Clearing 3 of 71", "Checking", or nil when idle.
    var activity: String? {
        if let progress = worktrees.progress { return "Removing \(min(progress.done + 1, progress.total)) of \(progress.total)" }
        if let progress { return "Clearing \(min(progress.done + 1, progress.total)) of \(progress.total)" }
        if isRefreshing || worktrees.isRefreshing { return items == nil || worktrees.snapshot == nil ? "Looking" : isMeasured ? "Checking" : "Measuring" }
        return nil
    }

    static func bytes(_ items: [DiskItem]) -> Int { items.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// What one press of "Clear everything safe" would free.
    var safeBytes: Int { WorktreeSnapshot.bytes(worktrees.snapshot?.clearable ?? []) + Self.bytes(clearable) }

    /// The popover came into view.
    func menuOpened() async {
        await refresh(ifOlderThan: Self.minimumInterval)
    }

    func refresh(ifOlderThan maxAge: TimeInterval = 0) async {
        async let trees: Void = worktrees.refresh(ifOlderThan: maxAge)
        async let fast: Void = speed.refresh(ifOlderThan: max(maxAge, 30))
        await refreshItems(ifOlderThan: maxAge, tidying: true)
        await trees
        await fast
        if isMeasured { DiskAlertNotifier.check(safeBytes: safeBytes) }
    }

    /// The person read why and pressed Continue: guarded folders may be looked at from now on.
    func allowAccess() async {
        await worktrees.allowAccess()
        await refreshItems(ifOlderThan: 0, tidying: false)
        await speed.refresh()
    }

    /// `tidying` lets the look clear what the auto-clean switches cover; the look after a clearing does not, or it would never end.
    private func refreshItems(ifOlderThan maxAge: TimeInterval, tidying: Bool) async {
        guard !isRefreshing, clearing.isEmpty else { return }
        let current = now()
        if let scannedAt, current.timeIntervalSince(scannedAt) < maxAge { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let (claudeDirectory, places, access) = (claudeDirectory, places, DiskAccess.standard(defaults: defaults))
        var fresh = await Task.detached(priority: .utility) {
            DiskScanner.scan(places: places, claudeDirectory: claudeDirectory, now: current, access: access)
        }.value
        for index in fresh.indices {
            if let known = sizes[fresh[index].path], known.lastUsed == fresh[index].lastUsed { fresh[index].bytes = known.bytes }
        }
        items = fresh
        for item in fresh where item.bytes == nil {
            let path = item.path
            let bytes = await Task.detached(priority: .utility) { DiskScanner.size(of: path) }.value
            sizes[path] = (item.lastUsed, bytes)
            if let index = items?.firstIndex(where: { $0.path == path }) { items?[index].bytes = bytes }
        }
        let projects = claudeDirectory.appendingPathComponent("projects").path
        historyBytes = await Task.detached(priority: .utility) { WorktreeScanner.size(of: projects) }.value
        scannedAt = current
        guard tidying else { return }
        isRefreshing = false
        for kind in [DiskItem.Kind.scratch, .version, .build, .npx, .simulator] {
            let target = DiskAutoClean.Target(kind)
            guard let days = DiskAutoClean.days(target, defaults: defaults) else { continue }
            let due = Self.dueForAutoClean(items(kind), days: days, now: current)
            guard !due.isEmpty else { continue }
            DebugLog.shared.log("Disk: clearing \(due.count) \(kind.rawValue) unused for \(days) days")
            let (count, freed) = await delete(due)
            if count > 0 { DiskAutoClean.record(.init(date: current, count: count, bytes: freed), for: target, defaults: defaults) }
        }
    }

    /// The clearable items nobody has touched for `days`.
    nonisolated static func dueForAutoClean(_ items: [DiskItem], days: Int, now: Date) -> [DiskItem] {
        items.filter { $0.state == .clearable && DiskAutoClean.isDue($0.lastUsed, days: days, now: now) }
    }

    // MARK: - What the person starts

    /// Deletes each item that is still clearable and says what it came to.
    func clear(_ chosen: [DiskItem]) async {
        let (count, freed) = await delete(chosen)
        say(freed: freed, count: count)
        await refreshItems(ifOlderThan: 0, tidying: false)
    }

    /// Removes worktrees, or moves a folder git does not know to the Trash, and says what it came to.
    /// `byHand` as in `WorktreeMonitor.remove`.
    func remove(_ trees: [Worktree], byHand: Bool = false) async {
        let outcome = await worktrees.remove(trees, byHand: byHand)
        say(freed: outcome.freed, count: outcome.removed, trashed: outcome.trashed, trashedBytes: outcome.trashedBytes)
    }

    /// Everything the window calls safe: merged worktrees with nothing to lose and every clearable item.
    func clearSafe() async {
        let chosen = clearable
        let outcome = await worktrees.remove(worktrees.snapshot?.clearable ?? [])
        let (count, freed) = await delete(chosen)
        say(freed: outcome.freed + freed, count: outcome.removed + count)
        await refreshItems(ifOlderThan: 0, tidying: false)
    }

    /// One at a time; each leaves the list as soon as it is gone.
    private func delete(_ chosen: [DiskItem]) async -> (count: Int, freed: Int) {
        guard clearing.isEmpty, !chosen.isEmpty else { return (0, 0) }
        clearing = Set(chosen.map(\.path))
        progress = (0, chosen.count)
        kept = []
        let (claudeDirectory, places, current, access) = (claudeDirectory, places, now(), DiskAccess.standard(defaults: defaults))
        var problems: [String] = []
        var (count, freed) = (0, 0)
        for (index, item) in chosen.enumerated() {
            let problem = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try DiskScanner.remove(item, places: places, claudeDirectory: claudeDirectory, now: current, access: access)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let problem {
                problems.append("\(item.title): \(problem)")
                DebugLog.shared.log("Disk: kept \(item.kind.rawValue) \(item.title): \(problem)")
            } else {
                DebugLog.shared.log("Disk: cleared \(item.kind.rawValue) \(item.title)")
                count += 1
                freed += item.bytes ?? 0
                sizes[item.path] = nil
                items?.removeAll { $0.path == item.path }
            }
            clearing.remove(item.path)
            progress = (index + 1, chosen.count)
        }
        clearing = []
        progress = nil
        kept = problems
        return (count, freed)
    }

    private func say(freed: Int, count: Int, trashed: Int = 0, trashedBytes: Int = 0) {
        if count > 0 {
            notice = Notice(text: "Freed \(ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .file))", trashedBytes: trashedBytes)
        } else if trashed > 0 {
            notice = Notice(text: trashed == 1 ? "Moved to the Trash" : "Moved \(trashed) to the Trash", trashedBytes: trashedBytes)
        }
    }
}
