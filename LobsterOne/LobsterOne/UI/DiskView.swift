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
        case .scratch: "Temporary files from past sessions."
        case .version: "Copies of Claude Code that updates left behind."
        case .build: "Xcode builds for checkouts that no longer exist."
        case .npx: "Tools npx fetched and has not used for a month."
        }
    }

    static func art(_ kind: DiskItem.Kind) -> DiskArt.Kind {
        switch kind {
        case .scratch: .sheets
        case .version: .stack
        case .build: .hammer
        case .npx: .parcel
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

// MARK: - Shared pieces

/// The Disk window's type: the brand face, a step larger than the popover's, since this is a
/// window people read at arm's length and not a glance at the menu bar. One place to change it.
@MainActor
enum DiskFont {
    static let scale: CGFloat = 1.14

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        BrandFonts.sans((size * scale * 2).rounded() / 2, weight: weight)
    }
}

/// A question asked before anything is deleted, shown in the middle of a dimmed window so it
/// cannot be missed. `run` is what Yes does.
struct DiskQuestion: Identifiable {
    let id = UUID()
    var symbol = "trash"
    let title: String
    let message: String
    var confirm = "Clear"
    let run: () async -> Void
}

struct DiskSpinner: View {
    var body: some View {
        ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 16)
    }
}

/// The window's button: filled for the one thing a page is for, plain otherwise. While `busy` it
/// gains a spinner and cannot be pressed twice.
struct DiskPill: View {
    let title: String
    var filled = false
    var busy = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { DiskSpinner().colorScheme(filled ? .dark : .light) }
                Text(title).font(DiskFont.sans(13, weight: .semibold))
            }
            .foregroundStyle(filled ? PopoverPalette.onBrand : PopoverPalette.text)
            .padding(.horizontal, 18)
            .frame(height: 38)
            .background(filled ? (hovering ? PopoverPalette.primaryHover : PopoverPalette.brand)
                               : (hovering ? PopoverPalette.cardHover : PopoverPalette.card), in: Capsule())
            .opacity(enabled ? 1 : 0.55)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { hovering = $0 }
    }
}

/// A row's own action: a word in the brand colour, or a spinner while it is being done.
struct DiskLink: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        if busy {
            DiskSpinner()
        } else {
            Button(action: action) {
                Text(title)
                    .font(DiskFont.sans(13, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct DiskChip: View {
    enum Tone { case good, busy, warn, plain }
    let text: String
    let tone: Tone
    var tick = false

    var body: some View {
        let (ink, ground): (Color, Color) = switch tone {
        case .good: (PopoverPalette.successText, PopoverPalette.successBackground)
        case .busy: (PopoverPalette.brandText, PopoverPalette.blush)
        case .warn: (PopoverPalette.warningText, PopoverPalette.warningBackground)
        case .plain: (PopoverPalette.secondary, PopoverPalette.cardHover)
        }
        HStack(spacing: 4) {
            if tick { LineGlyph(data: HorizonGlyphs.check, size: 10, lineWidth: 2.6) }
            Text(text).font(DiskFont.sans(11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .frame(height: 23)
        .background(ground, in: Capsule())
    }
}

/// The top of every page: its name, one short line, and the page's one main action.
struct DiskPaneHeader<Trailing: View>: View {
    let title: String
    let about: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DiskFont.sans(22, weight: .bold))
                    .tracking(-0.03 * 22)
                Text(about)
                    .font(DiskFont.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.bottom, 6)
    }
}

/// A small heading over a group on a page.
struct DiskSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DiskFont.sans(12, weight: .semibold))
            .foregroundStyle(PopoverPalette.secondary)
            .padding(.leading, 2)
    }
}

/// The square a row's symbol sits in.
struct DiskTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(PopoverPalette.secondary)
            .frame(width: 36, height: 36)
            .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - The window

struct DiskView: View {
    enum Page: Hashable { case overview, worktrees, items(DiskItem.Kind), automation, sharing, history }

    @ObservedObject var monitor: DiskMonitor
    @State var page: Page = .overview
    @State var question: DiskQuestion?

    static let kinds: [DiskItem.Kind] = [.scratch, .version, .build, .npx]

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 244)
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 16) {
                banners
                pane
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(DiskFont.sans(14))
        .overlay { if let question { DiskDialog(question: question) { self.question = nil } } }
        .animation(.easeOut(duration: 0.15), value: question?.id)
    }

    private func ask(_ question: DiskQuestion) { self.question = question }

    @ViewBuilder
    private var pane: some View {
        switch page {
        case .overview: overview
        case .worktrees: WorktreesPane(disk: monitor, monitor: monitor.worktrees, ask: ask)
        case .items(let kind): DiskItemsPane(monitor: monitor, kind: kind, ask: ask)
        case .automation: DiskAutomationPane(monitor: monitor, ask: ask)
        case .sharing: DiskSharingPane(monitor: monitor.worktrees)
        case .history: DiskHistoryPane(monitor: monitor)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        let snapshot = monitor.worktrees.snapshot
        let shareable = snapshot?.repositories.filter { !$0.shareable.isEmpty } ?? []
        let sharing = shareable.filter { $0.shareable.allSatisfy($0.shared.contains) }.count
        return VStack(alignment: .leading, spacing: 2) {
            sidebarRow(.overview, symbol: "internaldrive", title: "Overview")

            group("Clean up")
            sidebarRow(.worktrees, symbol: "arrow.triangle.branch", title: "Worktrees",
                       free: snapshot?.isMeasured == true ? WorktreeSnapshot.bytes(snapshot?.merged ?? []) : nil,
                       flag: !(snapshot?.unchecked.isEmpty ?? true) || !(snapshot?.blocked.isEmpty ?? true))
            ForEach(Self.kinds, id: \.self) { kind in
                let clearable = monitor.items(kind).filter { $0.state == .clearable }
                sidebarRow(.items(kind), symbol: Self.symbol(kind), title: Self.short(kind),
                           free: clearable.allSatisfy { $0.bytes != nil } && monitor.items != nil ? DiskMonitor.bytes(clearable) : nil)
            }

            group("Keep it small")
            sidebarRow(.automation, symbol: "clock.arrow.circlepath", title: "Automation")
            sidebarRow(.sharing, symbol: "link", title: "Sharing",
                       note: shareable.isEmpty ? nil : "\(sharing) of \(shareable.count)")

            group("Kept")
            sidebarRow(.history, symbol: "text.bubble", title: "History",
                       note: monitor.historyBytes.map(WorktreeFormat.size))

            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let activity = monitor.activity {
                    DiskSpinner()
                    Text(activity + "\u{2026}").lineLimit(1)
                } else {
                    Text(monitor.scannedAt.map { "Checked \(TeamFormat.when($0, now: Date()))" } ?? "").lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { Task { await monitor.refresh() } } label: {
                    LineGlyph(data: HorizonGlyphs.refresh, size: 15).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(monitor.isBusy)
                .opacity(monitor.isBusy ? 0.35 : 1)
                .help("Check again")
                .accessibilityLabel("Check again")
            }
            .font(DiskFont.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            .padding(.leading, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(PopoverPalette.card)
    }

    private func group(_ title: String) -> some View { DiskSidebarGroup(title: title) }

    /// `free` is what the page can give back; `note` is a plain fact about it.
    private func sidebarRow(_ target: Page, symbol: String, title: String, free: Int? = nil, note: String? = nil, flag: Bool = false) -> some View {
        DiskSidebarRow(symbol: symbol, title: title, selected: page == target,
                       value: free.flatMap { $0 > 0 ? WorktreeFormat.size($0) : nil }, note: note, flag: flag) { page = target }
    }

    static func symbol(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "folder"
        case .version: "square.stack.3d.up"
        case .build: "hammer"
        case .npx: "shippingbox"
        }
    }

    private static func short(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Scratch"
        case .version: "Old versions"
        case .build: "Build folders"
        case .npx: "npx tools"
        }
    }

    // MARK: Banners

    /// What the last action came to, and what it could not do. Above every page, so it is seen wherever the person is.
    @ViewBuilder
    private var banners: some View {
        if let notice = monitor.notice {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                LineGlyph(data: HorizonGlyphs.check, size: 13, lineWidth: 2.6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.text).font(DiskFont.sans(13.5, weight: .semibold))
                    if notice.trashedBytes > 0 {
                        Text("It still takes \(WorktreeFormat.size(notice.trashedBytes)) until you empty the Trash.")
                            .font(DiskFont.sans(12.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if notice.trashedBytes > 0 {
                    DiskLink(title: "Open Trash") { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }
                }
                Button { monitor.notice = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(PopoverPalette.successText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(PopoverPalette.successBackground, in: RoundedRectangle(cornerRadius: 12))
            // A plain "Freed" says its piece and goes; a reminder about the Trash stays until dismissed.
            .task(id: notice.id) {
                guard notice.trashedBytes == 0 else { return }
                try? await Task.sleep(for: .seconds(8))
                if monitor.notice?.id == notice.id { monitor.notice = nil }
            }
        }
        let kept = monitor.kept + monitor.worktrees.kept
        if !kept.isEmpty, !monitor.isWorking {
            VStack(alignment: .leading, spacing: 3) {
                Text(kept.count == 1 ? "1 was left as it was" : "\(kept.count) were left as they were")
                    .font(DiskFont.sans(13, weight: .semibold))
                ForEach(kept, id: \.self) { line in
                    Text(line).font(DiskFont.sans(12.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(PopoverPalette.warningText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: Overview

    /// One number, one button, and where the number comes from. Everything else has its own page.
    private var overview: some View {
        let totals = DiskTotals(monitor)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(!totals.measured ? "Adding it up" : totals.safe > 0 ? "Safe to clear" : "Nothing to clear")
                        .font(DiskFont.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                    Text(!totals.measured ? "\u{2026}" : totals.safe > 0 ? WorktreeFormat.size(totals.safe) : "All clear")
                        .font(DiskFont.sans(44, weight: .semibold))
                        .tracking(-0.03 * 44)
                    if totals.measured, totals.safe > 0 {
                        DiskPill(title: monitor.isWorking ? "Clearing" : "Clear it all", filled: true, busy: monitor.isWorking) {
                            ask(DiskQuestion(title: "Clear everything safe?",
                                             message: "Frees \(WorktreeFormat.size(totals.safe)). Branches and your session history stay.") {
                                await monitor.clearSafe()
                            })
                        }
                        .disabled(monitor.isWorking)
                        .padding(.top, 10)
                    }
                }
                Spacer(minLength: 0)
                DiskArt(kind: .box, width: 190)
            }
            .padding(.top, 8)

            VStack(alignment: .leading, spacing: 8) {
                WorktreeBar(merged: totals.safe, other: totals.look, inUse: totals.kept)
                HStack(spacing: 18) {
                    legend("Safe to clear", totals.safe, PopoverPalette.brand)
                    legend("Needs a look", totals.look, PopoverPalette.bar)
                    legend("In use or kept", totals.kept, PopoverPalette.track)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Keep it small")
                VStack(alignment: .leading, spacing: 0) {
                    row(symbol: "clock.arrow.circlepath", title: "Clear automatically", trailing: automationStatus) { page = .automation }
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    row(symbol: "link", title: "Share dependencies between worktrees", trailing: sharingStatus) { page = .sharing }
                }
                .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.top, 6)
        }
    }

    /// "Off", or how many kinds are cleared by themselves.
    private var automationStatus: String {
        let on = DiskAutoClean.Target.allCases.filter { DiskAutoClean.days($0, defaults: monitor.worktrees.defaults) != nil }.count
        return on == 0 ? "Off" : on == 1 ? "1 kind" : "\(on) kinds"
    }

    /// How many repositories share, of those that could; nil while still looking.
    private var sharingStatus: String? {
        guard let snapshot = monitor.worktrees.snapshot else { return nil }
        let able = snapshot.repositories.filter { !$0.shareable.isEmpty }
        let on = able.filter { $0.shareable.allSatisfy($0.shared.contains) }.count
        return able.isEmpty ? "Nothing to share" : on == 0 ? "Off" : "\(on) of \(able.count) repos"
    }

    @ViewBuilder
    private func legend(_ title: String, _ bytes: Int, _ color: Color) -> some View {
        if bytes > 0 {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text("\(title) \(WorktreeFormat.size(bytes))")
                    .font(DiskFont.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
        }
    }

    private func row(symbol: String, title: String, trailing: String?, open: @escaping () -> Void) -> some View {
        DiskNavRow(symbol: symbol, title: title, trailing: trailing, open: open)
    }
}

/// One kind's page: scratch folders, tool versions, build folders or npx tools. The list and its
/// one button; the settings that go with it live on the Automation page.
struct DiskItemsPane: View {
    @ObservedObject var monitor: DiskMonitor
    let kind: DiskItem.Kind
    let ask: (DiskQuestion) -> Void
    /// Whether the many small ones are listed one by one.
    @State private var showingSmall = false

    /// Below this an item gets no row of its own once there are several: a list of "4 KB" lines hides the ones that matter.
    private static let small = 1_000_000

    var body: some View {
        let items = DiskFormat.sorted(monitor.items(kind))
        let clearable = items.filter { $0.state == .clearable }
        let small = items.filter { ($0.bytes ?? Self.small) < Self.small }
        let folded = small.count >= 5 && !showingSmall
        let shown = folded ? items.filter { item in !small.contains { $0.path == item.path } } : items
        return VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: DiskFormat.title(kind), about: DiskFormat.about(kind)) {
                if !clearable.isEmpty {
                    let measured = clearable.allSatisfy { $0.bytes != nil }
                    DiskPill(title: monitor.isWorking ? "Clearing" : "Clear " + (measured ? WorktreeFormat.size(DiskMonitor.bytes(clearable)) : "\(clearable.count)"),
                             filled: true, busy: monitor.isWorking) { askToClear(clearable) }
                        .disabled(monitor.isWorking)
                }
            }
            if monitor.items == nil {
                HStack(spacing: 8) { DiskSpinner(); Text("Looking\u{2026}") }
                    .font(DiskFont.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
            } else if items.isEmpty {
                DiskEmpty(art: DiskFormat.art(kind), title: "Nothing here", text: "When there is something to clear, it is listed on this page.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            row(item)
                        }
                        if small.count >= 5 {
                            if !shown.isEmpty { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            smallRow(small, folded: folded)
                        }
                    }
                    .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func askToClear(_ chosen: [DiskItem]) {
        let measured = chosen.allSatisfy { $0.bytes != nil }
        let frees = measured ? "Frees \(WorktreeFormat.size(DiskMonitor.bytes(chosen))). " : ""
        let title = chosen.count == 1 ? "Clear \u{201C}\(chosen[0].title)\u{201D}?" : "Clear \(DiskFormat.count(chosen.count, kind))?"
        ask(DiskQuestion(title: title, message: frees + DiskFormat.reassurance(kind)) { await monitor.clear(chosen) })
    }

    private func row(_ item: DiskItem) -> some View {
        let clearable = item.state == .clearable
        let detail = [item.detail, item.lastUsed.map { TeamFormat.when($0, now: Date()) }].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(DiskFont.sans(13.5, weight: .medium)).lineLimit(1)
                Text(detail).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !clearable {
                DiskChip(text: DiskFormat.label(item), tone: item.state == .kept("Unknown") ? .plain : .busy)
            }
            Group {
                if let bytes = item.bytes { Text(WorktreeFormat.size(bytes)) } else { DiskSpinner() }
            }
            .frame(width: 86, alignment: .trailing)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 0) {
                if clearable {
                    DiskLink(title: "Clear", busy: monitor.clearing.contains(item.path)) { askToClear([item]) }
                        .disabled(monitor.isWorking)
                } else if item.state == .kept("Unknown") {
                    DiskLink(title: "Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                }
            }
            .frame(width: 54, alignment: .trailing)
        }
        .font(DiskFont.sans(13))
        .padding(.horizontal, 14)
        .frame(height: 62)
        .opacity(monitor.clearing.contains(item.path) ? 0.55 : 1)
        .help(item.path)
    }

    /// The small ones as one line: what they come to together, and one action for the lot.
    private func smallRow(_ all: [DiskItem], folded: Bool) -> some View {
        let small = all.filter { $0.state == .clearable }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(all.count) small ones").font(DiskFont.sans(13.5, weight: .medium))
                DiskLink(title: folded ? "Show them" : "Hide them") { showingSmall.toggle() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(WorktreeFormat.size(DiskMonitor.bytes(all)))
                .frame(width: 86, alignment: .trailing)
            HStack(spacing: 0) {
                if !small.isEmpty {
                    DiskLink(title: "Clear", busy: folded && small.contains { monitor.clearing.contains($0.path) }) { askToClear(small) }
                        .disabled(monitor.isWorking)
                }
            }
            .frame(width: 54, alignment: .trailing)
        }
        .font(DiskFont.sans(13))
        .padding(.horizontal, 14)
        .frame(height: 62)
    }
}

// MARK: - Pieces every window with a sidebar shares

/// A small heading over a group of pages in a sidebar.
struct DiskSidebarGroup: View {
    let title: String

    var body: some View {
        Text(title)
            .font(DiskFont.sans(11.5, weight: .semibold))
            .foregroundStyle(PopoverPalette.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 18)
            .padding(.bottom, 4)
    }
}

/// One page in a sidebar. `value` is what the page offers, in the brand colour; `note` is a plain
/// fact about it; `flag` is a dot that says the page wants a look.
struct DiskSidebarRow: View {
    let symbol: String
    let title: String
    let selected: Bool
    var value: String?
    var note: String?
    var flag = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selected ? PopoverPalette.brandText : PopoverPalette.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(DiskFont.sans(13.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if flag {
                    Circle().fill(PopoverPalette.warningText).frame(width: 6, height: 6)
                } else if let value {
                    Text(value)
                        .font(DiskFont.sans(12, weight: .medium))
                        .foregroundStyle(PopoverPalette.brandText)
                        .lineLimit(1)
                        .fixedSize()
                } else if let note {
                    Text(note)
                        .font(DiskFont.sans(12))
                        .foregroundStyle(PopoverPalette.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(selected ? PopoverPalette.background : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row that opens another page: a symbol, a name, where things stand, and a chevron.
/// `trailing` nil means still being measured.
struct DiskNavRow: View {
    let symbol: String
    let title: String
    let trailing: String?
    var warn = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                DiskTile(symbol: symbol)
                Text(title).font(DiskFont.sans(14, weight: .medium))
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(DiskFont.sans(13.5))
                        .foregroundStyle(warn ? PopoverPalette.warningText : PopoverPalette.secondary)
                } else {
                    DiskSpinner()
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A `DiskQuestion`, asked in the middle of a dimmed window.
struct DiskDialog: View {
    let question: DiskQuestion
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: question.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: 42, height: 42)
                    .background(PopoverPalette.blush, in: Circle())
                Text(question.title)
                    .font(DiskFont.sans(17, weight: .bold))
                    .tracking(-0.02 * 17)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                Text(question.message)
                    .font(DiskFont.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                HStack(spacing: 8) {
                    Spacer()
                    DiskPill(title: "Cancel", action: dismiss)
                        .keyboardShortcut(.cancelAction)
                    DiskPill(title: question.confirm, filled: true) {
                        dismiss()
                        Task { await question.run() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 22)
            }
            .padding(22)
            .frame(width: 460)
            .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(PopoverPalette.border))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .transition(.opacity)
    }
}
