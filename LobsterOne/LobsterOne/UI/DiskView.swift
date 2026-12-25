import AppKit
import SwiftUI

nonisolated enum DiskFormat {
    static func title(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Scratch folders"
        case .version: "Old tool versions"
        case .build: "Xcode build folders"
        case .npx: "Tools run with npx"
        case .simulator: "Simulators"
        }
    }

    static func about(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Temporary files from past sessions."
        case .version: "Copies of Claude Code that updates left behind."
        case .build: "Xcode builds for checkouts that no longer exist."
        case .npx: "Tools npx fetched and has not used for a month."
        case .simulator: "Simulators nobody has booted for a month, and iOS runtimes no simulator uses."
        }
    }

    static func art(_ kind: DiskItem.Kind) -> DiskArt.Kind {
        switch kind {
        case .scratch: .sheets
        case .version: .stack
        case .build: .hammer
        case .npx: .parcel
        case .simulator: .stack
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
            case .simulator: DiskScanner.cannotRun(item) ? "Can't run" : "Not used lately"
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
        case .simulator: count == 1 ? "1 simulator or runtime" : "\(count) simulators and runtimes"
        }
    }

    /// Said under the question before clearing.
    static func reassurance(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "What the sessions wrote there goes for good. The sessions and their history stay, and so does any folder with a git checkout in it."
        case .version: "The current version, and any that is running, stay."
        case .build: "Xcode builds again from the source if the project ever comes back."
        case .npx: "npx fetches a tool again the next time it is asked for."
        case .simulator: "Xcode makes a fresh simulator whenever one is asked for, and downloads a runtime again from Settings, Components. Apps and data inside a cleared simulator go with it."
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

/// What the Disk window adds up: safe to clear, worth a look, and in use or kept. The popover's
/// Clean up tile reads it too.
@MainActor
struct DiskTotals {
    let safe: Int
    let look: Int
    let kept: Int
    let measured: Bool
    var total: Int { safe + look + kept }

    init(_ monitor: DiskMonitor) {
        let snapshot = monitor.worktrees.snapshot
        let items = monitor.items ?? []
        safe = WorktreeSnapshot.bytes(snapshot?.clearable ?? []) + DiskMonitor.bytes(monitor.clearable)
        look = WorktreeSnapshot.bytes(snapshot?.other ?? [])
        kept = WorktreeSnapshot.bytes(snapshot?.inUse ?? []) + DiskMonitor.bytes(items.filter { $0.state != .clearable || $0.kind == .simulator })
            + (monitor.historyBytes ?? 0)
        measured = monitor.isMeasured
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

/// The window's button: filled for the one thing a page is for, plain otherwise. While `busy` it
/// gains the loading dots and cannot be pressed twice.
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
                if busy { LanternDots(size: 5, tint: filled ? LanternPalette.onInk : LanternPalette.text) }
                Text(title).font(DiskFont.sans(13, weight: .semibold))
            }
            .foregroundStyle(filled ? LanternPalette.onInk : LanternPalette.text)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(filled ? (hovering ? LanternPalette.ink.opacity(0.85) : LanternPalette.ink)
                               : (hovering ? LanternPalette.actions : LanternPalette.ground), in: Capsule())
            .opacity(enabled ? 1 : 0.55)
            .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .disabled(busy)
        .onHover { hovering = $0 }
    }
}

/// A row's own action: a word in the brand colour, or the loading dots while it is being done.
struct DiskLink: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        if busy {
            LanternDots(size: 5)
                .accessibilityElement()
                .accessibilityLabel("Working")
                .accessibilityAddTraits(.updatesFrequently)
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
        HStack(alignment: .top, spacing: 16) {
            LanternPageTitle(title: title, about: about)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.bottom, 8)
    }
}

/// A small heading over a group on a page.
struct DiskSectionTitle: View {
    let text: String

    var body: some View { LanternGroupTitle(text: text) }
}

/// The square a row's symbol sits in.
struct DiskTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(PopoverPalette.secondary)
            .frame(width: 36, height: 36)
            .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - The window

/// Clean up's pages in the app window: a scene first, then a page per kind of leftover and the
/// settings that keep it small.
struct DiskView: View {
    enum Page: Hashable { case overview, worktrees, items(DiskItem.Kind), automation, sharing, history, spotlight, backups, icloud }

    @ObservedObject var monitor: DiskMonitor
    @Binding var page: Page
    let ask: (DiskQuestion) -> Void

    static let kinds: [DiskItem.Kind] = [.scratch, .version, .build, .npx, .simulator]

    var body: some View {
        if page == .overview {
            // The "Keep this Mac fast" cards take the page past the window's height.
            ScrollView {
                overview
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .lanternActionBar(overviewNote) { overviewActions }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                banners
                pane
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.top, LanternPage.top)
            .padding(.bottom, LanternPage.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var pane: some View {
        switch page {
        case .overview: EmptyView()
        case .worktrees: WorktreesPane(disk: monitor, monitor: monitor.worktrees, ask: ask)
        case .items(let kind): DiskItemsPane(monitor: monitor, kind: kind, ask: ask)
        case .automation: DiskAutomationPane(monitor: monitor, ask: ask)
        case .sharing: DiskSharingPane(monitor: monitor.worktrees)
        case .history: DiskHistoryPane(monitor: monitor)
        case .spotlight: SpotlightPane(monitor: monitor.speed)
        case .backups: BackupsPane(monitor: monitor.speed)
        case .icloud: ICloudPane(monitor: monitor.speed)
        }
    }

    static func symbol(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "folder"
        case .version: "square.stack.3d.up"
        case .build: "hammer"
        case .npx: "shippingbox"
        case .simulator: "iphone"
        }
    }

    static func short(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Scratch"
        case .version: "Old versions"
        case .build: "Build folders"
        case .npx: "npx tools"
        case .simulator: "Simulators"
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
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(kept.count == 1 ? "1 was left as it was" : "\(kept.count) were left as they were")
                        .font(DiskFont.sans(13, weight: .semibold))
                    ForEach(kept, id: \.self) { line in
                        Text(line).font(DiskFont.sans(12.5)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    monitor.dismissKept()
                    monitor.worktrees.dismissKept()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(PopoverPalette.warningText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: Overview

    /// One kind of leftover as a card: what it is, how much of it is safe to clear, and its page.
    private struct Pile: Identifiable {
        let id: String
        let title: String
        let caption: String
        let art: DiskArt.Kind
        let bytes: Int
        let page: Page
    }

    /// The kinds with something safe to clear, biggest first.
    private var piles: [Pile] {
        var piles: [Pile] = []
        if let snapshot = monitor.worktrees.snapshot, snapshot.isMeasured {
            piles.append(Pile(id: "worktrees", title: "Worktrees", caption: "Checkouts your agents left behind, already merged.",
                              art: .branches, bytes: WorktreeSnapshot.bytes(snapshot.clearable), page: .worktrees))
        }
        for kind in Self.kinds where kind != .simulator {
            let clearable = monitor.items(kind).filter { $0.state == .clearable }
            guard clearable.allSatisfy({ $0.bytes != nil }) else { continue }
            piles.append(Pile(id: "\(kind)", title: Self.short(kind), caption: DiskFormat.about(kind),
                              art: DiskFormat.art(kind), bytes: DiskMonitor.bytes(clearable), page: .items(kind)))
        }
        return piles.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    /// The bar's actions: clear what is safe, or look again when nothing is left.
    @ViewBuilder
    private var overviewActions: some View {
        let totals = DiskTotals(monitor)
        if totals.measured, totals.safe > 0 {
            if let first = piles.first {
                LanternButton(title: "Review first") { page = first.page }
            }
            LanternButton(title: monitor.isWorking ? "Clearing" : "Clear it all", cta: true, busy: monitor.isWorking) {
                ask(DiskQuestion(title: "Clear everything safe?",
                                 message: "Frees \(WorktreeFormat.size(totals.safe)). Branches and your session history stay.") {
                    await monitor.clearSafe()
                })
            }
            .disabled(monitor.isWorking)
        } else {
            LanternButton(title: "Check again", cta: true, busy: monitor.isBusy) { Task { await monitor.refresh() } }
                .disabled(monitor.isBusy)
        }
    }

    private var overviewNote: String {
        let totals = DiskTotals(monitor)
        if !totals.measured { return "Adding up what can go." }
        if totals.safe > 0 { return "Frees \(WorktreeFormat.size(totals.safe)). Branches and your session history stay." }
        return "Nothing to clear right now. Check again after a busy day."
    }

    /// One number, one button; then where the number comes from, as cards.
    private var overview: some View {
        let totals = DiskTotals(monitor)
        let words: (top: String, accent: String) =
            !totals.measured ? ("Adding it up.", "One moment.")
            : totals.safe > 0 ? ("\(WorktreeFormat.size(totals.safe)) ready", "to clear away.")
            : ("All clear.", "Nothing left behind.")
        let piles = Array(piles.prefix(3))
        return VStack(alignment: .leading, spacing: 0) {
            DashboardHeader(leading: AnyView(DiskArt(kind: .box, width: 118, glow: monitor.isWorking)
                                                .frame(width: 120, height: 104, alignment: .bottom)),
                            overline: "CLEAN UP \u{00B7} THIS MAC", top: words.top, accent: words.accent,
                            detail: "Worktrees, tools and scratch your agents leave behind.")

            VStack(alignment: .leading, spacing: 10) {
                banners
                icloudBanner
                if piles.isEmpty {
                    LanternSectionHeader(title: "Keep it small")
                    LanternList {
                        LanternListRow(title: "Clear automatically", caption: "Clear what is safe once it sits unused.",
                                       divided: false, open: { page = .automation }) {
                            DiskArt(kind: .clock, width: 40)
                        } accessory: {
                            LanternTag(text: automationStatus.uppercased(), good: automationStatus != "Off")
                        }
                        LanternListRow(title: "Share dependencies", caption: "Stop every new worktree installing its own node_modules.",
                                       open: { page = .sharing }) {
                            DiskArt(kind: .branches, width: 40)
                        } accessory: {
                            if let sharingStatus { LanternTag(text: sharingStatus.uppercased(), good: sharingStatus != "Off") }
                        }
                    }
                } else {
                    LanternSectionHeader(title: "Biggest piles", link: "Clear automatically") { page = .automation }
                    LanternList {
                        ForEach(Array(piles.enumerated()), id: \.element.id) { index, pile in
                            LanternListRow(title: pile.title, caption: pile.caption, divided: index > 0, open: { page = pile.page }) {
                                DiskArt(kind: pile.art, width: 40)
                            } accessory: {
                                Text(WorktreeFormat.size(pile.bytes))
                                    .font(BrandFonts.mono(13, weight: .semibold))
                            }
                        }
                    }
                }
                fast.padding(.top, 14)
            }
            .padding(.horizontal, 32)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
    }

    // MARK: Keep this Mac fast

    /// Repositories iCloud uploads, said above the cards since it is the one thing here only the person can fix.
    @ViewBuilder
    private var icloudBanner: some View {
        if let synced = monitor.speed.icloud, !synced.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(synced.count == 1 ? "Your repo \u{201C}\(synced[0].name)\u{201D} sits in \(synced[0].place), which iCloud syncs" : "\(synced.count) repos sit in folders iCloud syncs")
                        .font(DiskFont.sans(13.5, weight: .semibold))
                    Text("Every file an agent writes gets uploaded. That slows builds and the whole Mac.")
                        .font(DiskFont.sans(12.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { page = .icloud } label: {
                    Text("See which").font(DiskFont.sans(13, weight: .semibold)).underline()
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(PopoverPalette.warningText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    /// Four cards, two by two: Spotlight, Backups, iCloud, Simulators.
    private var fast: some View {
        let speed = monitor.speed
        let simulators = monitor.items(.simulator).filter { $0.state == .clearable }
        let simulatorBytes = simulators.allSatisfy { $0.bytes != nil } ? DiskMonitor.bytes(simulators) : nil
        let spotlightTag: (String, Bool)? = speed.spotlight.flatMap { folders in
            guard !folders.isEmpty else { return nil }
            return speed.indexedTotal.map { $0 == 0 ? ("NOT INDEXED", true) : ("\(SpeedFormat.short($0)) FILES", false) }
        }
        let backupTag: (String, Bool)? = speed.backups.flatMap { folders in
            guard !folders.isEmpty else { return nil }
            if folders.allSatisfy(\.skipped) { return ("ALL SKIPPED", true) }
            return speed.backupBytes.map { (WorktreeFormat.size($0).uppercased(), false) }
        }
        let icloudTag: (String, Bool)? = speed.icloud.map { $0.isEmpty ? ("CLEAR", true) : ("\($0.count) \($0.count == 1 ? "REPO" : "REPOS")", false) }
        return VStack(alignment: .leading, spacing: 10) {
            LanternSectionHeader(title: "Keep this Mac fast")
            LanternList {
                row("Spotlight", "Stop macOS indexing every file your agents write.", .bubbles, spotlightTag, first: true) { page = .spotlight }
                row("Backups", "Keep node_modules and build output out of Time Machine.", .clock, backupTag) { page = .backups }
                row("iCloud", "Find code that iCloud uploads on every change.", .parcel, icloudTag) { page = .icloud }
                row("Simulators", "Simulators and old iOS runtimes nothing uses.", .stack,
                    simulatorBytes.map { $0 > 0 ? (WorktreeFormat.size($0).uppercased(), false) : ("CLEAR", true) }) { page = .items(.simulator) }
            }
        }
    }

    private func row(_ title: String, _ caption: String, _ art: DiskArt.Kind, _ tag: (String, Bool)?, first: Bool = false,
                     open: @escaping () -> Void) -> some View {
        LanternListRow(title: title, caption: caption, divided: !first, open: open) {
            DiskArt(kind: art, width: 40)
        } accessory: {
            if let tag { LanternTag(text: tag.0, good: tag.1) }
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
}

/// One kind's page: scratch folders, tool versions, build folders or npx tools. The list and its
/// one button; the settings that go with it live on the Automation page.
struct DiskItemsPane: View {
    @ObservedObject var monitor: DiskMonitor
    let kind: DiskItem.Kind
    let ask: (DiskQuestion) -> Void
    /// Whether the many small ones are listed one by one.
    @State private var showingSmall = false
    /// The person's own cut: everything under 50 MB folds into one row, on every list page.
    @AppStorage("diskHideUnder50MB") private var hidingUnder50 = true

    /// Below this an item gets no row of its own once there are several: a list of "4 KB" lines hides the ones that matter.
    private static let small = 1_000_000
    private static let fifty = 50_000_000

    var body: some View {
        let items = DiskFormat.sorted(monitor.items(kind))
        let clearable = items.filter { $0.state == .clearable }
        // Unmeasured ones stay in view: they may well be big.
        let cut = hidingUnder50 ? Self.fifty : Self.small
        let small = items.filter { ($0.bytes ?? cut) < cut }
        let folds = hidingUnder50 ? !small.isEmpty : small.count >= 5
        let folded = hidingUnder50 || (folds && !showingSmall)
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
                LanternLoader(label: "Looking on this Mac", style: .page)
            } else if items.isEmpty {
                DiskEmpty(art: DiskFormat.art(kind), title: "Nothing here", text: "When there is something to clear, it is listed on this page.")
            } else {
                Toggle("Hide under 50 MB", isOn: $hidingUnder50)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(DiskFont.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.bottom, -8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            row(item)
                        }
                        if folds {
                            if !shown.isEmpty { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            smallRow(small, folded: folded)
                        }
                    }
                    .lanternGroup()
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

    /// Kept because it may be the person's own work, so they are shown where it is.
    private func isPersons(_ item: DiskItem) -> Bool { item.state == .kept("Unknown") || item.state == .checkout }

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
                DiskChip(text: DiskFormat.label(item), tone: isPersons(item) ? .plain : .busy)
            }
            Group {
                if let bytes = item.bytes { Text(WorktreeFormat.size(bytes)) } else { LanternLoader(dots: 5) }
            }
            .frame(width: 86, alignment: .trailing)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 0) {
                if clearable {
                    DiskLink(title: "Clear", busy: monitor.clearing.contains(item.path)) { askToClear([item]) }
                        .disabled(monitor.isWorking)
                } else if isPersons(item) {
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
                if hidingUnder50 {
                    Text(all.count == 1 ? "1 under 50 MB" : "\(all.count) under 50 MB").font(DiskFont.sans(13.5, weight: .medium))
                    DiskLink(title: "Show them") { hidingUnder50 = false }
                } else {
                    Text("\(all.count) small ones").font(DiskFont.sans(13.5, weight: .medium))
                    DiskLink(title: folded ? "Show them" : "Hide them") { showingSmall.toggle() }
                }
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
