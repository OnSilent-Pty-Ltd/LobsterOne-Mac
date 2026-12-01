import AppKit
import SwiftUI

nonisolated enum DiskFormat {
    static func title(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Scratch folders"
        case .version: "Old tool versions"
        case .build: "Xcode build folders"
        case .npx: "Tools run with npx"
        }
    }

    static func about(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Temporary files a session made while working: test builds, screenshots, downloads. macOS clears them at restart."
        case .version: "Copies of Claude Code that an update left behind. The current one, and any that is running, stay."
        case .build: "Xcode keeps a build folder for every checkout it has built, worktrees included. These are for checkouts that no longer exist."
        case .npx: "MCP servers and command line tools that npx fetched and kept. One not used for 30 days is fetched again when it is next asked for."
        }
    }

    static func label(_ item: DiskItem) -> String {
        switch item.state {
        case .clearable:
            switch item.kind {
            case .scratch: "Not in use"
            case .version: "Old"
            case .build: "Project gone"
            case .npx: "Not used lately"
            }
        case .kept(let why): why
        }
    }

    static func count(_ count: Int, _ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: count == 1 ? "1 scratch folder" : "\(count) scratch folders"
        case .version: count == 1 ? "1 old version" : "\(count) old versions"
        case .build: count == 1 ? "1 build folder" : "\(count) build folders"
        case .npx: count == 1 ? "1 tool" : "\(count) tools"
        }
    }

    /// Said under the question before clearing.
    static func reassurance(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Temporary files only. The sessions and their history stay."
        case .version: "The current version, and any that is running, stay."
        case .build: "Xcode builds again from the source if the project ever comes back."
        case .npx: "npx fetches a tool again the next time it is asked for."
        }
    }

    /// Clearable first, biggest first.
    static func sorted(_ items: [DiskItem]) -> [DiskItem] {
        items.sorted { a, b in
            if (a.state == .clearable) != (b.state == .clearable) { return a.state == .clearable }
            if (a.bytes ?? 0) != (b.bytes ?? 0) { return (a.bytes ?? 0) > (b.bytes ?? 0) }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}

/// What the Disk window adds up: safe to clear, worth a look, and in use or kept.
@MainActor
private struct DiskTotals {
    let safe: Int
    let look: Int
    let kept: Int
    let measured: Bool
    var total: Int { safe + look + kept }

    init(_ monitor: DiskMonitor) {
        let snapshot = monitor.worktrees.snapshot
        let items = monitor.items ?? []
        safe = WorktreeSnapshot.bytes(snapshot?.merged ?? []) + DiskMonitor.bytes(monitor.clearable)
        look = WorktreeSnapshot.bytes(snapshot?.other ?? [])
        kept = WorktreeSnapshot.bytes(snapshot?.inUse ?? []) + DiskMonitor.bytes(items.filter { $0.state != .clearable })
            + (monitor.historyBytes ?? 0)
        measured = monitor.isMeasured
    }
}

struct DiskBackLink: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Text("Disk").font(BrandFonts.sans(13, weight: .semibold))
            }
            .foregroundStyle(PopoverPalette.brandText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to Disk")
    }
}

private struct DiskPill: View {
    let title: String
    let filled: Bool
    let action: () -> Void

    var body: some View {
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

/// The popover's card: how much disk the agents' leftovers take, and the way into the window.
/// Hidden until something is found.
struct DiskCard: View {
    @ObservedObject var monitor: DiskMonitor
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let totals = DiskTotals(monitor)
        if let snapshot = monitor.worktrees.snapshot, monitor.items != nil, totals.total > 0 || !totals.measured || !snapshot.unchecked.isEmpty {
            Button(action: open) { card(totals) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("See what your coding agents have left on this Mac, and clear what is safe")
        }
    }

    private func card(_ totals: DiskTotals) -> some View {
        let unchecked = monitor.worktrees.snapshot?.unchecked ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Agent leftovers")
                    .font(BrandFonts.sans(14))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 0)
                Text(totals.measured ? WorktreeFormat.size(totals.total) : "Measuring\u{2026}")
                    .font(BrandFonts.sans(totals.measured ? 25 : 14, weight: totals.measured ? .semibold : .regular))
                    .foregroundStyle(totals.measured ? PopoverPalette.text : PopoverPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            WorktreeBar(merged: totals.safe, other: totals.look, inUse: totals.kept)
                .padding(.top, 10)
            HStack(spacing: 8) {
                Text(unchecked.isEmpty ? "Worktrees, builds, scratch, old tools" : "\(DiskAccess.list(unchecked)) not checked yet")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Text(!unchecked.isEmpty ? "Check" : totals.measured && totals.safe > 0 ? "Free \(WorktreeFormat.size(totals.safe))" : "Review")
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
}

/// The Disk window: what coding agents have left on this Mac, one row per kind, each opening its own list.
@MainActor
final class DiskWindow {
    static let shared = DiskWindow()
    private var window: NSWindow?

    func show(monitor: DiskMonitor) {
        window?.close()
        let host = NSHostingController(rootView: DiskView(monitor: monitor))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "Disk"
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

struct DiskView: View {
    enum Page: Equatable { case overview, worktrees, items(DiskItem.Kind), access }

    @ObservedObject var monitor: DiskMonitor
    @State var page: Page = .overview
    @State private var confirming = false
    @AppStorage(DiskAlert.enabledKey) private var alertEnabled = false

    var body: some View {
        switch page {
        case .overview: overview
        case .worktrees: WorktreesView(monitor: monitor.worktrees, back: { page = .overview })
        case .items(let kind): DiskItemsView(monitor: monitor, kind: kind, back: { page = .overview })
        case .access:
            DiskAccessView(folders: monitor.worktrees.snapshot?.unchecked ?? [], back: { page = .overview }) {
                page = .overview
                Task { await monitor.allowAccess() }
            }
        }
    }

    private var busy: Bool { !monitor.clearing.isEmpty || !monitor.worktrees.removing.isEmpty }

    private var overview: some View {
        let totals = DiskTotals(monitor)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Disk")
                        .font(BrandFonts.sans(20, weight: .bold))
                        .tracking(-0.03 * 20)
                    Text("What your coding agents have left on this Mac, and what is safe to clear.")
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                summary(totals)
                VStack(alignment: .leading, spacing: 0) {
                    worktreesRow
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    itemsRow(.scratch, symbol: "folder")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    itemsRow(.version, symbol: "square.stack.3d.up")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    itemsRow(.build, symbol: "hammer")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    itemsRow(.npx, symbol: "shippingbox")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    historyRow
                }
                .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
                Toggle("Tell me when more than \(WorktreeFormat.size(DiskAlert.threshold)) is safe to clear", isOn: $alertEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(BrandFonts.sans(13))
                    .padding(.horizontal, 4)
                    .onChange(of: alertEnabled) { _, on in
                        if on { DiskAlertNotifier.requestPermission() }
                    }
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            footer(totals)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    private func summary(_ totals: DiskTotals) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(totals.measured ? WorktreeFormat.size(totals.total) : "Measuring\u{2026}")
                .font(BrandFonts.sans(25, weight: .semibold))
            WorktreeBar(merged: totals.safe, other: totals.look, inUse: totals.kept)
            HStack(spacing: 18) {
                legend("Safe to clear", totals.safe, PopoverPalette.brand)
                legend("Needs a look", totals.look, PopoverPalette.bar)
                legend("In use or kept", totals.kept, PopoverPalette.track)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func legend(_ title: String, _ bytes: Int, _ color: Color) -> some View {
        if bytes > 0 {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text("\(title) \(WorktreeFormat.size(bytes))")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
        }
    }

    // MARK: - Rows

    private var worktreesRow: some View {
        let snapshot = monitor.worktrees.snapshot
        let trees = snapshot?.trees ?? []
        let merged = snapshot?.merged ?? []
        let repos = snapshot?.repositories.count ?? 0
        let found = "\(trees.count) in \(repos == 1 ? "1 repo" : "\(repos) repos") \u{00B7} \(merged.count) already merged"
        let bytes = snapshot?.isMeasured == true ? WorktreeSnapshot.bytes(trees) : nil
        // Folders macOS guards come first: until they are looked at, the count below is not the whole story.
        if let unchecked = snapshot?.unchecked, !unchecked.isEmpty {
            let folders = DiskAccess.list(unchecked)
            return row(symbol: "arrow.triangle.branch", title: "Worktrees",
                       detail: trees.isEmpty ? "Your repositories in \(folders) have not been checked" : "\(found) \u{00B7} \(folders) not checked",
                       bytes: bytes, free: 0, open: { page = .access }, action: "Check \(folders)")
        }
        if let blocked = snapshot?.blocked, !blocked.isEmpty {
            return row(symbol: "arrow.triangle.branch", title: "Worktrees",
                       detail: "macOS is not letting LobsterOne look in \(DiskAccess.list(blocked))",
                       bytes: bytes, free: 0, open: { NSWorkspace.shared.open(DiskAccess.settingsURL) }, action: "Open Settings")
        }
        let detail = snapshot == nil ? "Looking\u{2026}" : trees.isEmpty ? "None left behind" : found
        return row(symbol: "arrow.triangle.branch", title: "Worktrees", detail: detail, bytes: bytes,
                   free: WorktreeSnapshot.bytes(merged), open: trees.isEmpty ? nil : { page = .worktrees })
    }

    private func itemsRow(_ kind: DiskItem.Kind, symbol: String) -> some View {
        let items = monitor.items(kind)
        let clearable = items.filter { $0.state == .clearable }
        let unchecked = monitor.worktrees.snapshot?.unchecked ?? []
        let detail: String = if monitor.items == nil { "Looking\u{2026}" } else if items.isEmpty {
            // A project in a folder not yet looked at cannot be called gone.
            kind == .build && !unchecked.isEmpty ? "Looked for once \(DiskAccess.list(unchecked)) \(unchecked.count == 1 ? "is" : "are") checked" : "None found"
        } else {
            switch kind {
            case .scratch: "\(items.count) from sessions \u{00B7} \(clearable.count) not in use"
            case .version: "Claude Code keeps \(items.count) \u{00B7} \(clearable.count) not current"
            case .build: items.count == 1 ? "1 for a checkout that is gone" : "\(items.count) for checkouts that are gone"
            case .npx: "\(items.count) kept \u{00B7} \(clearable.count) not used for 30 days"
            }
        }
        return row(symbol: symbol, title: DiskFormat.title(kind), detail: detail,
                   bytes: items.allSatisfy { $0.bytes != nil } && monitor.items != nil ? DiskMonitor.bytes(items) : nil,
                   free: DiskMonitor.bytes(clearable), open: items.isEmpty ? nil : { page = .items(kind) })
    }

    private var historyRow: some View {
        row(symbol: "text.bubble", title: "Session history", detail: "Your sessions' record. Claude Code clears old ones itself.",
            bytes: monitor.historyBytes, free: 0, open: nil, trailing: "Kept")
    }

    private func row(symbol: String, title: String, detail: String, bytes: Int?, free: Int, open: (() -> Void)?,
                     trailing: String? = nil, action: String? = nil) -> some View {
        Button { open?() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(width: 30, height: 30)
                    .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(BrandFonts.sans(14, weight: .semibold))
                    Text(detail)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(bytes.map { $0 == 0 ? "" : WorktreeFormat.size($0) } ?? "\u{2026}")
                    .font(BrandFonts.sans(13.5, weight: .medium))
                    .frame(width: 90, alignment: .trailing)
                Group {
                    if let trailing {
                        Text(trailing).foregroundStyle(PopoverPalette.secondary)
                    } else if open != nil {
                        HStack(spacing: 4) {
                            Text(action ?? (free > 0 ? "Free \(WorktreeFormat.size(free))" : "Review")).fontWeight(.semibold)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(PopoverPalette.brandText)
                    }
                }
                .font(BrandFonts.sans(12.5))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 130, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
    }

    // MARK: - Footer

    @ViewBuilder
    private func footer(_ totals: DiskTotals) -> some View {
        if confirming {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clear everything safe and free \(WorktreeFormat.size(totals.safe))?")
                        .font(BrandFonts.sans(13.5, weight: .semibold))
                    Text("Merged worktrees and everything marked safe in each list. Branches and session history stay.")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                Spacer()
                DiskPill(title: "Cancel", filled: false) { confirming = false }
                    .keyboardShortcut(.cancelAction)
                DiskPill(title: "Clear", filled: true) {
                    confirming = false
                    Task { await monitor.clearSafe() }
                }
            }
        } else {
            HStack(spacing: 12) {
                DiskPill(title: "Refresh", filled: false) { Task { await monitor.refresh() } }
                    .disabled(monitor.isRefreshing || monitor.worktrees.isRefreshing || busy)
                Text(busy ? "Clearing\u{2026}" : monitor.isRefreshing || monitor.worktrees.isRefreshing ? "Checking\u{2026}" : "")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
                if totals.measured, totals.safe > 0 {
                    DiskPill(title: "Clear everything safe \u{00B7} \(WorktreeFormat.size(totals.safe))", filled: true) { confirming = true }
                        .disabled(busy)
                }
            }
        }
    }
}

/// Said before macOS asks: why the app wants to look in the folders macOS guards, what it reads
/// there, and what follows. Continue is what starts the looking, so the system's own dialog comes
/// straight after this page and not out of nowhere.
struct DiskAccessView: View {
    /// The guarded folders sessions ran in, by name.
    let folders: [String]
    let back: () -> Void
    let allow: () -> Void

    var body: some View {
        let list = DiskAccess.list(folders.isEmpty ? ["Desktop", "Documents"] : folders)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 1) {
                    DiskBackLink(action: back).padding(.bottom, 6)
                    Text("Check \(list)")
                        .font(BrandFonts.sans(20, weight: .bold))
                        .tracking(-0.03 * 20)
                    Text("Your coding agents worked in repositories there. The worktrees they left behind are inside those repositories.")
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    point("folder", "What LobsterOne looks at",
                          "Only the repositories your Claude Code sessions ran in: the names and sizes of their worktrees, and what git says about each one.")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    point("lock", "What stays put",
                          "None of it is uploaded. Nothing is removed until you press a button, and your other files are not read.")
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    point("hand.raised", "What happens next",
                          "macOS asks you to confirm, once for each folder. Say no there and LobsterOne leaves that folder alone; you can change your answer in System Settings, under Privacy & Security, Files and Folders.")
                }
                .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            HStack(spacing: 12) {
                Spacer()
                DiskPill(title: "Not now", filled: false, action: back)
                    .keyboardShortcut(.cancelAction)
                DiskPill(title: "Continue", filled: true, action: allow)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 30, height: 30)
                .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BrandFonts.sans(14, weight: .semibold))
                Text(text)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
    }
}

/// One kind's list: scratch folders, or tool versions.
struct DiskItemsView: View {
    @ObservedObject var monitor: DiskMonitor
    let kind: DiskItem.Kind
    let back: () -> Void
    /// What the person has asked to clear and not yet confirmed.
    @State private var pending: [DiskItem] = []
    @State private var showingAll = false

    private static let rowLimit = 12

    var body: some View {
        let items = DiskFormat.sorted(monitor.items(kind))
        let shown = showingAll || items.count <= Self.rowLimit + 1 ? items : Array(items.prefix(Self.rowLimit))
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 1) {
                    DiskBackLink(action: back).padding(.bottom, 6)
                    Text(DiskFormat.title(kind))
                        .font(BrandFonts.sans(20, weight: .bold))
                        .tracking(-0.03 * 20)
                    Text(DiskFormat.about(kind))
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                if !monitor.kept.isEmpty { keptNotice }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            row(item)
                        }
                        if shown.count < items.count {
                            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                            Button { showingAll = true } label: {
                                Text("\(items.count - shown.count) more")
                                    .font(BrandFonts.sans(13, weight: .medium))
                                    .foregroundStyle(PopoverPalette.brandText)
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            footer(items)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    private var keptNotice: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(monitor.kept.count == 1 ? "1 was kept" : "\(monitor.kept.count) were kept")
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

    private func row(_ item: DiskItem) -> some View {
        HStack(spacing: 10) {
            (Text(item.title).fontWeight(.medium)
             + Text(item.detail.map { "  \($0)" } ?? "").foregroundColor(PopoverPalette.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            chip(item)
                .frame(width: 104, alignment: .leading)
            Text(item.lastUsed.map { TeamFormat.when($0, now: Date()) } ?? "")
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 76, alignment: .trailing)
            Text(item.bytes.map(WorktreeFormat.size) ?? "\u{2026}")
                .frame(width: 72, alignment: .trailing)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 0) { action(item) }
                .frame(width: 64, alignment: .trailing)
        }
        .font(BrandFonts.sans(13))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .help(item.path)
    }

    private func chip(_ item: DiskItem) -> some View {
        let clearable = item.state == .clearable
        let busy = item.state != .clearable && item.state != .kept("Unknown")
        return Text(DiskFormat.label(item))
            .font(BrandFonts.sans(11.5, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(clearable ? PopoverPalette.successText : busy ? PopoverPalette.brandText : PopoverPalette.secondary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(clearable ? PopoverPalette.successBackground : busy ? PopoverPalette.blush : PopoverPalette.cardHover, in: Capsule())
    }

    @ViewBuilder
    private func action(_ item: DiskItem) -> some View {
        if monitor.clearing.contains(item.path) {
            Text("Clearing\u{2026}").foregroundStyle(PopoverPalette.secondary)
        } else if item.state == .clearable {
            link("Clear") { pending = [item] }
                .disabled(!monitor.clearing.isEmpty)
        } else if item.state == .kept("Unknown") {
            link("Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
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

    @ViewBuilder
    private func footer(_ items: [DiskItem]) -> some View {
        let clearable = items.filter { $0.state == .clearable }
        if !pending.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(question).font(BrandFonts.sans(13.5, weight: .semibold))
                    Text(DiskFormat.reassurance(kind))
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                Spacer()
                DiskPill(title: "Cancel", filled: false) { pending = [] }
                    .keyboardShortcut(.cancelAction)
                DiskPill(title: "Clear", filled: true) {
                    let chosen = pending
                    pending = []
                    Task { await monitor.clear(chosen) }
                }
            }
        } else {
            HStack(spacing: 12) {
                Text(monitor.clearing.isEmpty ? (monitor.isRefreshing ? "Checking\u{2026}" : "") : "Clearing\u{2026}")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
                if !clearable.isEmpty {
                    let measured = clearable.allSatisfy { $0.bytes != nil }
                    DiskPill(title: "Clear \(clearable.count)" + (measured ? " \u{00B7} \(WorktreeFormat.size(DiskMonitor.bytes(clearable)))" : ""),
                             filled: true) { pending = clearable }
                        .disabled(!monitor.clearing.isEmpty)
                }
            }
        }
    }

    private var question: String {
        let measured = pending.allSatisfy { $0.bytes != nil }
        let freeing = measured ? " and free \(WorktreeFormat.size(DiskMonitor.bytes(pending)))" : ""
        if pending.count == 1, let item = pending.first { return "Clear \(item.title)\(freeing)?" }
        return "Clear \(DiskFormat.count(pending.count, kind))\(freeing)?"
    }
}
