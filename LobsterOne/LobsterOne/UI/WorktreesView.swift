import AppKit
import SwiftUI

nonisolated enum WorktreeFormat {
    /// "10.6 GB", as Finder counts.
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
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
        case .orphaned: return "A folder git does not list as a worktree. Open it to decide."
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
private struct WorktreeBar: View {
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

private extension WorktreeSnapshot {
    var inUse: [Worktree] { trees.filter { $0.state == .inUse } }
    var other: [Worktree] { trees.filter { $0.state != .merged && $0.state != .inUse } }
}

/// The popover's card: how much disk the worktrees take, and the way into the window. Hidden until there is one.
struct WorktreesCard: View {
    @ObservedObject var monitor: WorktreeMonitor
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        if let snapshot = monitor.snapshot, !snapshot.trees.isEmpty {
            Button(action: open) { card(snapshot) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("See the checkouts your agents left behind, and remove the ones already merged")
        }
    }

    private func card(_ snapshot: WorktreeSnapshot) -> some View {
        let merged = snapshot.merged
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Worktrees")
                    .font(BrandFonts.sans(14))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 0)
                Text(snapshot.isMeasured ? WorktreeFormat.size(WorktreeSnapshot.bytes(snapshot.trees)) : "Measuring\u{2026}")
                    .font(BrandFonts.sans(snapshot.isMeasured ? 25 : 14, weight: snapshot.isMeasured ? .semibold : .regular))
                    .foregroundStyle(snapshot.isMeasured ? PopoverPalette.text : PopoverPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            WorktreeBar(merged: WorktreeSnapshot.bytes(merged), other: WorktreeSnapshot.bytes(snapshot.other),
                        inUse: WorktreeSnapshot.bytes(snapshot.inUse))
                .padding(.top, 10)
            HStack(spacing: 8) {
                Text(summary(snapshot, merged: merged.count))
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Text(merged.isEmpty ? "Review" : snapshot.isMeasured ? "Free \(WorktreeFormat.size(WorktreeSnapshot.bytes(merged)))" : "Review")
                    .font(BrandFonts.sans(12.5, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.top, 8)
        }
        .padding(14)
        .background(hovering ? PopoverPalette.cardHover : PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func summary(_ snapshot: WorktreeSnapshot, merged: Int) -> String {
        let repos = snapshot.repositories.count
        let place = repos == 1 ? "1 repo" : "\(repos) repos"
        return "\(snapshot.trees.count) in \(place) \u{00B7} \(merged) merged"
    }
}

/// The Worktrees window: every checkout agents left behind, by repository, with what removing each would cost.
@MainActor
final class WorktreesWindow {
    static let shared = WorktreesWindow()
    private var window: NSWindow?

    func show(monitor: WorktreeMonitor) {
        window?.close()
        let host = NSHostingController(rootView: WorktreesView(monitor: monitor))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "Worktrees"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = PopoverPalette.backgroundNS
        window.isReleasedWhenClosed = false
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Task { await monitor.refresh(ifOlderThan: 60) }
    }
}

struct WorktreesView: View {
    @ObservedObject var monitor: WorktreeMonitor
    /// What the person has asked to remove and not yet confirmed.
    @State private var pending: [Worktree] = []
    @State private var collapsed: Set<String> = []
    /// Repositories showing every row, not only the first few.
    @State private var showingAll: Set<String> = []

    private static let rowLimit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let snapshot = monitor.snapshot, !snapshot.trees.isEmpty {
                    totals(snapshot)
                    if !monitor.kept.isEmpty { keptNotice }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(snapshot.repositories) { repository($0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: .infinity)
                } else {
                    Text(monitor.snapshot == nil ? "Looking for worktrees\u{2026}"
                         : "No worktrees. When an agent leaves a checkout in a repository's .claude/worktrees, it is listed here.")
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            footer
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Worktrees")
                .font(BrandFonts.sans(20, weight: .bold))
                .tracking(-0.03 * 20)
            Text("Checkouts your agents left behind. Removing one keeps its branch.")
                .font(BrandFonts.sans(13))
                .foregroundStyle(PopoverPalette.secondary)
        }
    }

    // MARK: - Totals

    private func totals(_ snapshot: WorktreeSnapshot) -> some View {
        let (merged, other, inUse) = (snapshot.merged, snapshot.other, snapshot.inUse)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(snapshot.isMeasured ? WorktreeFormat.size(WorktreeSnapshot.bytes(snapshot.trees)) : "Measuring\u{2026}")
                    .font(BrandFonts.sans(25, weight: .semibold))
                Text("\(WorktreeFormat.count(snapshot.trees.count)) in \(snapshot.repositories.count == 1 ? "1 repository" : "\(snapshot.repositories.count) repositories")")
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            WorktreeBar(merged: WorktreeSnapshot.bytes(merged), other: WorktreeSnapshot.bytes(other), inUse: WorktreeSnapshot.bytes(inUse))
            HStack(spacing: 18) {
                legend("Merged", merged, PopoverPalette.brand)
                legend("Needs a look", other, PopoverPalette.bar)
                legend("In use", inUse, PopoverPalette.track)
            }
        }
        .padding(14)
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func legend(_ title: String, _ trees: [Worktree], _ color: Color) -> some View {
        if !trees.isEmpty {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text("\(title) \(trees.count) \u{00B7} \(WorktreeFormat.size(WorktreeSnapshot.bytes(trees)))")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
        }
    }

    private var keptNotice: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(monitor.kept.count == 1 ? "1 worktree was kept" : "\(monitor.kept.count) worktrees were kept")
                .font(BrandFonts.sans(13, weight: .semibold))
            ForEach(monitor.kept, id: \.self) { line in
                Text(line).font(BrandFonts.sans(12.5)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(PopoverPalette.warningText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    Text(repositorySummary(repository))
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
            }
        }
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func repositorySummary(_ repository: WorktreeSnapshot.Repository) -> String {
        let count = WorktreeFormat.count(repository.trees.count)
        guard repository.trees.allSatisfy({ $0.bytes != nil }) else { return count }
        return "\(count) \u{00B7} \(WorktreeFormat.size(WorktreeSnapshot.bytes(repository.trees)))"
    }

    private func moreLabel(_ rest: ArraySlice<Worktree>) -> String {
        rest.allSatisfy { $0.state == .merged } ? "\(rest.count) more, all merged" : "\(rest.count) more"
    }

    private func row(_ tree: Worktree) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                (Text(tree.name).fontWeight(.medium)
                 + Text(tree.branch.map { "  \($0)" } ?? "").foregroundColor(PopoverPalette.secondary))
                    .font(BrandFonts.sans(13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                chip(tree.state)
                    .frame(width: 132, alignment: .leading)
                Text(tree.lastUsed.map { TeamFormat.when($0, now: Date()) } ?? "")
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(width: 76, alignment: .trailing)
                Text(tree.bytes.map(WorktreeFormat.size) ?? "\u{2026}")
                    .frame(width: 72, alignment: .trailing)
                action(tree)
                    .frame(width: 76, alignment: .trailing)
            }
            .font(BrandFonts.sans(13))
            if let note = WorktreeFormat.note(tree.state) {
                Text(note)
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .help(tree.path)
    }

    private func chip(_ state: Worktree.State) -> some View {
        let (text, background): (Color, Color) = switch state {
        case .merged: (PopoverPalette.successText, PopoverPalette.successBackground)
        case .unsaved: (PopoverPalette.warningText, PopoverPalette.warningBackground)
        case .inUse: (PopoverPalette.brandText, PopoverPalette.blush)
        case .unmerged, .orphaned, .unchecked: (PopoverPalette.secondary, PopoverPalette.cardHover)
        }
        return HStack(spacing: 4) {
            if state == .merged { LineGlyph(data: HorizonGlyphs.check, size: 10, lineWidth: 2.6) }
            Text(WorktreeFormat.label(state)).font(BrandFonts.sans(11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(text)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(background, in: Capsule())
        .help(WorktreeFormat.help(state))
    }

    @ViewBuilder
    private func action(_ tree: Worktree) -> some View {
        if monitor.removing.contains(tree.path) {
            Text("Removing\u{2026}").foregroundStyle(PopoverPalette.secondary)
        } else if tree.canRemove {
            link("Remove") { pending = [tree] }
                .disabled(!monitor.removing.isEmpty)
        } else if tree.state != .inUse {
            link("Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tree.path)]) }
                .help("Show the folder in Finder")
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13, weight: .semibold))
                .foregroundStyle(PopoverPalette.brandText)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    @ViewBuilder
    private var footer: some View {
        if !pending.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(question).font(BrandFonts.sans(13.5, weight: .semibold))
                    Text(reassurance)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                Spacer()
                pill("Cancel", filled: false) { pending = [] }
                    .keyboardShortcut(.cancelAction)
                pill("Remove", filled: true) {
                    let trees = pending
                    pending = []
                    Task { await monitor.remove(trees) }
                }
            }
        } else {
            HStack(spacing: 12) {
                pill("Refresh", filled: false) { Task { await monitor.refresh() } }
                    .disabled(monitor.isRefreshing || !monitor.removing.isEmpty)
                Text(status)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
                if let merged = monitor.snapshot?.merged, !merged.isEmpty {
                    pill(bulkTitle(merged), filled: true) { pending = merged }
                        .disabled(!monitor.removing.isEmpty)
                }
            }
        }
    }

    private var status: String {
        if !monitor.removing.isEmpty { return "Removing \(WorktreeFormat.count(monitor.removing.count))\u{2026}" }
        if monitor.isRefreshing { return monitor.snapshot.map { $0.isMeasured ? "Checking\u{2026}" : "Measuring\u{2026}" } ?? "Checking\u{2026}" }
        return monitor.snapshot.map { "Checked \(TeamFormat.when($0.scannedAt, now: Date()))" } ?? ""
    }

    private func bulkTitle(_ merged: [Worktree]) -> String {
        let measured = merged.allSatisfy { $0.bytes != nil }
        return "Remove \(merged.count) merged" + (measured ? " \u{00B7} \(WorktreeFormat.size(WorktreeSnapshot.bytes(merged)))" : "")
    }

    private var question: String {
        let measured = pending.allSatisfy { $0.bytes != nil }
        let freeing = measured ? " and free \(WorktreeFormat.size(WorktreeSnapshot.bytes(pending)))" : ""
        if pending.count == 1, let tree = pending.first { return "Remove \(tree.name)\(freeing)?" }
        return "Remove \(WorktreeFormat.count(pending.count))\(freeing)?"
    }

    private var reassurance: String {
        if pending.count == 1, let tree = pending.first, tree.state == .unmerged {
            return tree.branch.map { "Its commits stay on \($0)." } ?? "Its commits stay in the repository."
        }
        return "Every branch stays. Nothing with unsaved work is touched."
    }

    private func pill(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13, weight: .semibold))
                .foregroundStyle(filled ? PopoverPalette.onBrand : PopoverPalette.text)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(filled ? PopoverPalette.brand : PopoverPalette.card, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
