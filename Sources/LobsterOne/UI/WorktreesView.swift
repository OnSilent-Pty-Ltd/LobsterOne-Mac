import AppKit
import SwiftUI

nonisolated enum WorktreeFormat {
    /// "10.6 GB", as Finder counts.
    static func size(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // "0 KB", not "Zero KB".
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytes))
    }

    static func count(_ count: Int) -> String { count == 1 ? "1 worktree" : "\(count) worktrees" }

    static func label(_ state: Worktree.State) -> String {
        switch state {
        case .merged: "Merged"
        case .unmerged: "Not merged"
        case .unsaved(let files): files.count == 1 ? "1 unsaved file" : "\(files.count) unsaved files"
        case .inUse: "In use"
        case .orphaned: "Unknown to git"
        case .unchecked: "Not checked"
        }
    }

    /// The line under a row that needs explaining; nil for the plain cases.
    static func note(_ state: Worktree.State) -> String? {
        switch state {
        case .unsaved(let files):
            let shown = files.prefix(3).joined(separator: ", ")
            return files.count > 3 ? "\(shown) and \(files.count - 3) more" : shown
        case .orphaned: return "A folder git does not list as a worktree, so the app cannot check it for unsaved work."
        case .unchecked(let reason): return reason
        case .merged, .unmerged, .inUse: return nil
        }
    }

    static func help(_ state: Worktree.State) -> String {
        switch state {
        case .merged: "Everything on its branch is already in the main branch."
        case .unmerged: "Its commits are not in the main branch as last fetched, or main has since changed the same lines. They stay on the branch."
        case .unsaved: "Files that are in no commit. Removing the worktree would lose them, so it is left alone."
        case .inUse: "A session wrote here in the last hour, or git holds a lock on it."
        case .orphaned: "A folder git does not list as a worktree of this repository."
        case .unchecked: "Git was not run in this checkout."
        }
    }

    /// In use and unsaved first, merged last: what needs a look sits at the top.
    static func rank(_ state: Worktree.State) -> Int {
        switch state {
        case .inUse: 0
        case .unsaved: 1
        case .unmerged: 2
        case .unchecked: 3
        case .orphaned: 4
        case .merged: 5
        }
    }

    static func sorted(_ trees: [Worktree]) -> [Worktree] {
        trees.sorted { a, b in
            let (ra, rb) = (rank(a.state), rank(b.state))
            if ra != rb { return ra < rb }
            if (a.bytes ?? 0) != (b.bytes ?? 0) { return (a.bytes ?? 0) > (b.bytes ?? 0) }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

/// Merged, the rest, and in use, as shares of the space the worktrees take.
struct WorktreeBar: View {
    let merged: Int
    let other: Int
    let inUse: Int

    var body: some View {
        GeometryReader { geo in
            let total = max(merged + other + inUse, 1)
            HStack(spacing: 2) {
                ForEach(Array([(merged, PopoverPalette.brand), (other, PopoverPalette.bar), (inUse, PopoverPalette.track)].enumerated()), id: \.offset) { _, part in
                    if part.0 > 0 {
                        RoundedRectangle(cornerRadius: 3).fill(part.1)
                            .frame(width: max(3, (geo.size.width - 4) * CGFloat(part.0) / CGFloat(total)))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

extension WorktreeSnapshot {
    var inUse: [Worktree] { trees.filter { $0.state == .inUse } }
    var other: [Worktree] { trees.filter { $0.state != .merged && $0.state != .inUse } }
}

/// The Disk window's worktrees page: every checkout agents left behind, by repository, with what
/// removing each would cost, and the setting that stops new ones growing as large.
struct WorktreesPane: View {
    @ObservedObject var disk: DiskMonitor
    @ObservedObject var monitor: WorktreeMonitor
    let ask: (DiskQuestion) -> Void
    @State private var collapsed: Set<String> = []
    /// Repositories showing every row, not only the first few.
    @State private var showingAll: Set<String> = []

    private static let rowLimit = 6

    var body: some View {
        let snapshot = monitor.snapshot
        let merged = snapshot?.merged ?? []
        return VStack(alignment: .leading, spacing: 14) {
            DiskPaneHeader(title: "Worktrees", about: "Checkouts your agents worked in and left behind. Removing one keeps its branch.") {
                if !merged.isEmpty {
                    let measured = merged.allSatisfy { $0.bytes != nil }
                    DiskPill(title: disk.isWorking ? "Removing" : "Remove \(merged.count) merged" + (measured ? " \u{00B7} \(WorktreeFormat.size(WorktreeSnapshot.bytes(merged)))" : ""),
                             filled: true, busy: disk.isWorking) {
                        ask(DiskQuestion(title: "Remove \(merged.count == 1 ? "1 merged worktree" : "\(merged.count) merged worktrees")?",
                                         message: (measured ? "Frees \(WorktreeFormat.size(WorktreeSnapshot.bytes(merged))). " : "")
                                             + "Every branch stays, and nothing with unsaved work is touched.",
                                         confirm: "Remove") { await disk.remove(merged) })
                    }
                    .disabled(disk.isWorking)
                }
            }
            if let snapshot {
                if !snapshot.unchecked.isEmpty { access(snapshot.unchecked) }
                if !snapshot.blocked.isEmpty { blocked(snapshot.blocked) }
                if !snapshot.trees.isEmpty {
                    DiskAutoCleanRow(target: .worktrees, label: "Remove merged worktrees automatically",
                                     due: { days in
                                         let due = WorktreeMonitor.dueForAutoRemoval(snapshot, days: days, now: Date())
                                         return (due.count, WorktreeSnapshot.bytes(due))
                                     }, ask: ask, changed: { Task { await disk.refresh() } })
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(snapshot.repositories) { repository($0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else if snapshot.unchecked.isEmpty, snapshot.blocked.isEmpty {
                    HStack(spacing: 10) {
                        LineGlyph(data: HorizonGlyphs.check, size: 14, lineWidth: 2.4).foregroundStyle(PopoverPalette.successText)
                        Text("No worktrees left behind.").font(BrandFonts.sans(13.5)).foregroundStyle(PopoverPalette.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
                }
            } else {
                HStack(spacing: 8) { DiskSpinner(); Text("Looking for worktrees\u{2026}") }
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Folders macOS guards

    /// Said before macOS asks: why the app wants to look in the folders macOS guards, what it reads
    /// there, and what follows. Continue starts the looking, so the system's own dialog comes
    /// straight after this and not out of nowhere.
    private func access(_ folders: [String]) -> some View {
        let list = DiskAccess.list(folders)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: 34, height: 34)
                    .background(PopoverPalette.background, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your repositories in \(list) have not been checked")
                        .font(BrandFonts.sans(14.5, weight: .semibold))
                    Text("Your coding agents worked there, and the worktrees they left are inside those repositories.")
                        .font(BrandFonts.sans(13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                point("LobsterOne looks only at the repositories your sessions ran in: worktree names, sizes, and what git says about each.")
                point("Nothing is uploaded, and nothing is removed until you press a button.")
                point("macOS will ask you to confirm, once for each folder. Say no there and that folder is left alone.")
            }
            HStack {
                Spacer()
                DiskPill(title: monitor.isRefreshing ? "Checking" : "Check \(list)", filled: true, busy: monitor.isRefreshing) {
                    Task { await disk.allowAccess() }
                }
            }
        }
        .foregroundStyle(PopoverPalette.text)
        .padding(16)
        .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 14))
    }

    private func point(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(PopoverPalette.brandText).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
            Text(text).font(BrandFonts.sans(13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func blocked(_ folders: [String]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("macOS is not letting LobsterOne look in \(DiskAccess.list(folders))")
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                Text("Repositories there are left out. Allow it in System Settings, under Privacy & Security, Files and Folders.")
                    .font(BrandFonts.sans(12.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            DiskPill(title: "Open Settings") { NSWorkspace.shared.open(DiskAccess.settingsURL) }
        }
        .foregroundStyle(PopoverPalette.warningText)
        .padding(14)
        .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Repositories

    private func repository(_ repository: WorktreeSnapshot.Repository) -> some View {
        let open = !collapsed.contains(repository.id)
        let trees = WorktreeFormat.sorted(repository.trees)
        let all = showingAll.contains(repository.id) || trees.count <= Self.rowLimit + 1
        let shown = all ? trees : Array(trees.prefix(Self.rowLimit))
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { collapsed.insert(repository.id) } else { collapsed.remove(repository.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(PopoverPalette.secondary)
                        .frame(width: 12)
                    Text(repository.name).font(BrandFonts.sans(14, weight: .semibold))
                    Spacer()
                    Text(summary(repository))
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(repository.root)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                ForEach(shown) { tree in
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    row(tree)
                }
                if !all {
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    Button { showingAll.insert(repository.id) } label: {
                        Text(moreLabel(trees.dropFirst(Self.rowLimit)))
                            .font(BrandFonts.sans(13, weight: .medium))
                            .foregroundStyle(PopoverPalette.brandText)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if !repository.shareable.isEmpty {
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    sharing(repository)
                }
            }
        }
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func summary(_ repository: WorktreeSnapshot.Repository) -> String {
        let count = WorktreeFormat.count(repository.trees.count)
        guard repository.trees.allSatisfy({ $0.bytes != nil }) else { return count }
        return "\(count) \u{00B7} \(WorktreeFormat.size(WorktreeSnapshot.bytes(repository.trees)))"
    }

    private func moreLabel(_ rest: ArraySlice<Worktree>) -> String {
        rest.allSatisfy { $0.state == .merged } ? "\(rest.count) more, all merged" : "\(rest.count) more"
    }

    private func row(_ tree: Worktree) -> some View {
        let going = monitor.removing.contains(tree.path)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(tree.name).font(BrandFonts.sans(13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(WorktreeFormat.note(tree.state) ?? tree.branch ?? "No branch")
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            chip(tree.state)
                .frame(width: 118, alignment: .leading)
            Text(tree.lastUsed.map { TeamFormat.when($0, now: Date()) } ?? "")
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 66, alignment: .trailing)
            Group {
                if let bytes = tree.bytes { Text(WorktreeFormat.size(bytes)) } else { DiskSpinner() }
            }
            .frame(width: 68, alignment: .trailing)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 10) { action(tree, going: going) }
                .frame(width: 88, alignment: .trailing)
        }
        .font(BrandFonts.sans(13))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .opacity(going ? 0.55 : 1)
        .help(tree.path)
    }

    private func chip(_ state: Worktree.State) -> some View {
        let tone: DiskChip.Tone = switch state {
        case .merged: .good
        case .unsaved: .warn
        case .inUse: .busy
        case .unmerged, .orphaned, .unchecked: .plain
        }
        return DiskChip(text: WorktreeFormat.label(state), tone: tone, tick: state == .merged)
            .help(WorktreeFormat.help(state))
    }

    @ViewBuilder
    private func action(_ tree: Worktree, going: Bool) -> some View {
        if going {
            DiskSpinner()
        } else if tree.canRemove {
            DiskLink(title: "Remove") {
                let frees = tree.bytes.map { "Frees \(WorktreeFormat.size($0)). " } ?? ""
                let stays = tree.state == .unmerged ? (tree.branch.map { "Its commits stay on \($0)." } ?? "Its commits stay in the repository.")
                    : "Its branch stays."
                ask(DiskQuestion(title: "Remove worktree \u{201C}\(tree.name)\u{201D}?", message: frees + stays, confirm: "Remove") {
                    await disk.remove([tree])
                })
            }
            .disabled(disk.isWorking)
        } else if tree.state != .inUse {
            DiskLink(title: "Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tree.path)]) }
                .help("Show the folder in Finder")
            if tree.state == .orphaned {
                DiskLink(title: "Trash") {
                    let takes = tree.bytes.map { " It takes \(WorktreeFormat.size($0)); that space comes back when you empty the Trash." } ?? ""
                    ask(DiskQuestion(title: "Move \u{201C}\(tree.name)\u{201D} to the Trash?",
                                     message: "Git has no record of this folder, so it was not checked for unsaved work. It is moved to the Trash, not deleted." + takes,
                                     confirm: "Move to Trash") { await disk.remove([tree]) })
                }
                .disabled(disk.isWorking)
                .help("Move the folder to the Trash")
            }
        }
    }

    // MARK: - Sharing dependencies

    /// The one setting here that stops the pile growing: have Claude Code link each new worktree to
    /// the main checkout's installed dependencies, so a worktree stops costing a full install.
    private func sharing(_ repository: WorktreeSnapshot.Repository) -> some View {
        let on = repository.shareable.allSatisfy(repository.shared.contains)
        let busy = monitor.sharing.contains(repository.root)
        let folders = repository.shareable
        let what = folders.count == 1 ? folders[0] : "dependency folders"
        let cost = repository.shareableBytes.map { $0 > 0 ? ", about \(WorktreeFormat.size($0))" : "" } ?? ""
        return HStack(alignment: .top, spacing: 12) {
            SharingGlyph(on: on)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Share \(what) with new worktrees")
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                Text(on ? "On. New worktrees in this repository link to the main checkout's copy and do not install their own."
                     : "Off. Every new worktree in this repository installs its own copy\(cost). Turn this on and Claude Code links new worktrees to the main checkout's copy instead.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text((folders.count > 1 ? "Covers \(folders.joined(separator: ", ")). " : "")
                     + "Worktrees you already have are not changed. One on a branch with different dependencies should run its own install.")
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if busy {
                DiskSpinner().padding(.top, 2)
            } else {
                Toggle("Share \(what) with new worktrees", isOn: Binding(get: { on }, set: { value in
                    Task { await monitor.setSharing(value, in: repository) }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(PopoverPalette.brand)
            }
        }
        .padding(12)
        .help("Sets Claude Code's worktree.symlinkDirectories in this repository's .claude/settings.local.json.")
    }
}

/// The sharing setting as a picture: the main checkout and three worktrees. Off, each holds its own
/// copy; on, the worktrees are outlines that lean on the first.
private struct SharingGlyph: View {
    let on: Bool

    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 3).fill(PopoverPalette.brand).frame(width: 11, height: 11)
            ForEach(0..<3, id: \.self) { _ in
                if on {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(PopoverPalette.brand, lineWidth: 1.2).frame(width: 11, height: 11)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(PopoverPalette.bar).frame(width: 11, height: 11)
                }
            }
        }
        .frame(width: 54, alignment: .leading)
        .accessibilityHidden(true)
    }
}
