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

/// The window's button: filled for the one thing a page is for, plain otherwise. Shows a spinner in
/// place of nothing: while `busy`, it keeps its title and gains one, and cannot be pressed twice.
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
                Text(title).font(BrandFonts.sans(13, weight: .semibold))
            }
            .foregroundStyle(filled ? PopoverPalette.onBrand : PopoverPalette.text)
            .padding(.horizontal, 16)
            .frame(height: 32)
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
                    .font(BrandFonts.sans(13, weight: .semibold))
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
            Text(text).font(BrandFonts.sans(11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(ground, in: Capsule())
    }
}

/// The top of every page: what it is, one line on why it matters, and the page's one main action.
struct DiskPaneHeader<Trailing: View>: View {
    let title: String
    let about: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(BrandFonts.sans(20, weight: .bold))
                    .tracking(-0.03 * 20)
                Text(about)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

/// The switch and days menu for clearing one kind by itself. Turning it on asks first, since from
/// then on things are deleted without a question each time.
struct DiskAutoCleanRow: View {
    let target: DiskAutoClean.Target
    /// "Clear scratch folders automatically".
    let label: String
    /// How many would go at the next check with the days now chosen, and what they take.
    let due: (Int) -> (count: Int, bytes: Int)
    let ask: (DiskQuestion) -> Void
    let changed: () -> Void
    @AppStorage private var enabled: Bool
    @AppStorage private var days: Int

    init(target: DiskAutoClean.Target, label: String, due: @escaping (Int) -> (count: Int, bytes: Int),
         ask: @escaping (DiskQuestion) -> Void, changed: @escaping () -> Void) {
        self.target = target
        self.label = label
        self.due = due
        self.ask = ask
        self.changed = changed
        _enabled = AppStorage(wrappedValue: false, DiskAutoClean.enabledKey(target))
        _days = AppStorage(wrappedValue: DiskAutoClean.defaultDays, DiskAutoClean.daysKey(target))
    }

    /// npx only calls a tool unused after 30 days, so shorter waits would do nothing there.
    private var choices: [Int] { target == .npx ? DiskAutoClean.choices.filter { $0 >= 30 } : DiskAutoClean.choices }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(BrandFonts.sans(13.5, weight: .semibold))
                HStack(spacing: 6) {
                    Text("Once not used for")
                    Picker("Days without use", selection: $days) {
                        ForEach(choices, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .fixedSize()
                    Text("\u{00B7} \(caption)").lineLimit(1)
                }
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
            }
            Spacer(minLength: 8)
            Toggle(label, isOn: Binding(get: { enabled }, set: { $0 ? turnOn() : (enabled = false) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(PopoverPalette.brand)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private var caption: String {
        if !enabled { return "Off" }
        if let last = DiskAutoClean.last(target) {
            return "On, last cleared \(WorktreeFormat.size(last.bytes)) \(TeamFormat.when(last.date, now: Date()))"
        }
        return "On, checked when LobsterOne starts or is opened"
    }

    private func turnOn() {
        let now = due(days)
        let matching = now.count == 0 ? "Nothing matches right now."
            : "\(now.count) \(now.count == 1 ? "matches" : "match") now (\(WorktreeFormat.size(now.bytes))) and will be cleared straight away."
        ask(DiskQuestion(symbol: "clock.arrow.circlepath", title: "\(label)?",
                         message: "From now on, anything here that is safe to clear and has not been used for \(days) days is cleared without asking. \(matching)",
                         confirm: "Turn on") {
            enabled = true
            changed()
        })
    }
}

// MARK: - The window

struct DiskView: View {
    enum Page: Hashable { case overview, worktrees, items(DiskItem.Kind) }

    @ObservedObject var monitor: DiskMonitor
    @State var page: Page = .overview
    @State var question: DiskQuestion?
    @AppStorage(DiskAlert.enabledKey) private var alertEnabled = false

    private static let kinds: [DiskItem.Kind] = [.scratch, .version, .build, .npx]

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 226)
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 14) {
                banners
                pane
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
        .overlay { if let question { dialog(question) } }
        .animation(.easeOut(duration: 0.15), value: question?.id)
    }

    private func ask(_ question: DiskQuestion) { self.question = question }

    @ViewBuilder
    private var pane: some View {
        switch page {
        case .overview: overview
        case .worktrees: WorktreesPane(disk: monitor, monitor: monitor.worktrees, ask: ask)
        case .items(let kind): DiskItemsPane(monitor: monitor, kind: kind, ask: ask)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        let snapshot = monitor.worktrees.snapshot
        return VStack(alignment: .leading, spacing: 2) {
            sidebarRow(.overview, symbol: "internaldrive", title: "Overview", free: nil)
            Text("Leftovers")
                .font(BrandFonts.sans(11.5, weight: .semibold))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 4)
            sidebarRow(.worktrees, symbol: "arrow.triangle.branch", title: "Worktrees",
                       free: snapshot?.isMeasured == true ? WorktreeSnapshot.bytes(snapshot?.merged ?? []) : nil,
                       flag: !(snapshot?.unchecked.isEmpty ?? true) || !(snapshot?.blocked.isEmpty ?? true))
            ForEach(Self.kinds, id: \.self) { kind in
                let clearable = monitor.items(kind).filter { $0.state == .clearable }
                sidebarRow(.items(kind), symbol: Self.symbol(kind), title: Self.short(kind),
                           free: clearable.allSatisfy { $0.bytes != nil } && monitor.items != nil ? DiskMonitor.bytes(clearable) : nil)
            }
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
            .font(BrandFonts.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            .padding(.leading, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(PopoverPalette.card)
    }

    private func sidebarRow(_ target: Page, symbol: String, title: String, free: Int?, flag: Bool = false) -> some View {
        let selected = page == target
        return Button { page = target } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selected ? PopoverPalette.brandText : PopoverPalette.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(BrandFonts.sans(13.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if flag {
                    Circle().fill(PopoverPalette.warningText).frame(width: 6, height: 6)
                } else if let free, free > 0 {
                    Text(WorktreeFormat.size(free))
                        .font(BrandFonts.sans(12, weight: .medium))
                        .foregroundStyle(PopoverPalette.brandText)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(selected ? PopoverPalette.background : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(flag ? "Needs your say before it can be checked" : free.map { $0 > 0 ? "\(WorktreeFormat.size($0)) safe to clear" : "Nothing to clear" } ?? "")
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
                    Text(notice.text).font(BrandFonts.sans(13.5, weight: .semibold))
                    if notice.trashedBytes > 0 {
                        Text("It is in the Trash, still taking \(WorktreeFormat.size(notice.trashedBytes)). Empty the Trash to get that space back.")
                            .font(BrandFonts.sans(12.5))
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
                    .font(BrandFonts.sans(13, weight: .semibold))
                ForEach(kept, id: \.self) { line in
                    Text(line).font(BrandFonts.sans(12.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(PopoverPalette.warningText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: Question

    private func dialog(_ question: DiskQuestion) -> some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture { self.question = nil }
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: question.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: 42, height: 42)
                    .background(PopoverPalette.blush, in: Circle())
                Text(question.title)
                    .font(BrandFonts.sans(17, weight: .bold))
                    .tracking(-0.02 * 17)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                Text(question.message)
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                HStack(spacing: 8) {
                    Spacer()
                    DiskPill(title: "Cancel") { self.question = nil }
                        .keyboardShortcut(.cancelAction)
                    DiskPill(title: question.confirm, filled: true) {
                        self.question = nil
                        Task { await question.run() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 22)
            }
            .padding(22)
            .frame(width: 420)
            .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(PopoverPalette.border))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .transition(.opacity)
    }

    // MARK: Overview

    private var overview: some View {
        let totals = DiskTotals(monitor)
        return VStack(alignment: .leading, spacing: 14) {
            DiskPaneHeader(title: "Disk", about: "What your coding agents have left on this Mac, and what is safe to clear.") { EmptyView() }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(!totals.measured ? "Measuring\u{2026}" : totals.safe > 0 ? WorktreeFormat.size(totals.safe) : "All clear")
                            .font(BrandFonts.sans(30, weight: .semibold))
                            .tracking(-0.02 * 30)
                        Text(!totals.measured ? "Adding up what is here" : totals.safe > 0 ? "safe to clear, of \(WorktreeFormat.size(totals.total)) left behind"
                             : "Nothing here is safe to clear right now")
                            .font(BrandFonts.sans(13))
                            .foregroundStyle(PopoverPalette.secondary)
                    }
                    Spacer(minLength: 8)
                    if totals.measured, totals.safe > 0 {
                        DiskPill(title: monitor.isWorking ? "Clearing" : "Clear everything safe", filled: true, busy: monitor.isWorking) {
                            ask(DiskQuestion(title: "Clear everything safe?",
                                             message: "Frees \(WorktreeFormat.size(totals.safe)): merged worktrees and everything marked safe in each list. Branches and your session history stay.") {
                                await monitor.clearSafe()
                            })
                        }
                        .disabled(monitor.isWorking)
                    }
                }
                WorktreeBar(merged: totals.safe, other: totals.look, inUse: totals.kept)
                HStack(spacing: 18) {
                    legend("Safe to clear", totals.safe, PopoverPalette.brand)
                    legend("Needs a look", totals.look, PopoverPalette.bar)
                    legend("In use or kept", totals.kept, PopoverPalette.track)
                }
            }
            .padding(16)
            .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 0) {
                worktreesRow
                ForEach(Self.kinds, id: \.self) { kind in
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    itemsRow(kind)
                }
                Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                row(symbol: "text.bubble", title: "Session history", detail: "Your sessions' record. Claude Code clears old ones itself.",
                    bytes: monitor.historyBytes, trailing: "Kept", open: nil)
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

    private var worktreesRow: some View {
        let snapshot = monitor.worktrees.snapshot
        let trees = snapshot?.trees ?? []
        let merged = snapshot?.merged ?? []
        let repos = snapshot?.repositories.count ?? 0
        let bytes = snapshot?.isMeasured == true ? WorktreeSnapshot.bytes(trees) : nil
        let detail: String
        var trailing: String?
        if let unchecked = snapshot?.unchecked, !unchecked.isEmpty {
            detail = "Your repositories in \(DiskAccess.list(unchecked)) have not been checked"
            trailing = "Check"
        } else if let blocked = snapshot?.blocked, !blocked.isEmpty {
            detail = "macOS is not letting LobsterOne look in \(DiskAccess.list(blocked))"
            trailing = "Fix"
        } else if snapshot == nil {
            detail = "Looking\u{2026}"
        } else if trees.isEmpty {
            detail = "None left behind"
        } else {
            detail = "\(trees.count) in \(repos == 1 ? "1 repo" : "\(repos) repos") \u{00B7} \(merged.count) already merged"
            let free = WorktreeSnapshot.bytes(merged)
            trailing = free > 0 ? "Free \(WorktreeFormat.size(free))" : "Review"
        }
        return row(symbol: "arrow.triangle.branch", title: "Worktrees", detail: detail, bytes: bytes, trailing: trailing) { page = .worktrees }
    }

    private func itemsRow(_ kind: DiskItem.Kind) -> some View {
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
        let free = DiskMonitor.bytes(clearable)
        return row(symbol: Self.symbol(kind), title: DiskFormat.title(kind), detail: detail,
                   bytes: items.allSatisfy { $0.bytes != nil } && monitor.items != nil ? DiskMonitor.bytes(items) : nil,
                   trailing: items.isEmpty ? nil : free > 0 ? "Free \(WorktreeFormat.size(free))" : "Review") { page = .items(kind) }
    }

    private func row(symbol: String, title: String, detail: String, bytes: Int?, trailing: String?, open: (() -> Void)?) -> some View {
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
                if let bytes {
                    Text(bytes == 0 ? "" : WorktreeFormat.size(bytes)).font(BrandFonts.sans(13.5, weight: .medium))
                } else {
                    DiskSpinner()
                }
                HStack(spacing: 4) {
                    if let trailing {
                        Text(trailing).fontWeight(open == nil ? .regular : .semibold)
                        if open != nil { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }
                    }
                }
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(open == nil ? PopoverPalette.secondary : PopoverPalette.brandText)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 104, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(open != nil)
    }
}

/// One kind's page: scratch folders, tool versions, build folders or npx tools.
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
        return VStack(alignment: .leading, spacing: 14) {
            DiskPaneHeader(title: DiskFormat.title(kind), about: DiskFormat.about(kind)) {
                if !clearable.isEmpty {
                    let measured = clearable.allSatisfy { $0.bytes != nil }
                    DiskPill(title: monitor.isWorking ? "Clearing" : "Clear \(clearable.count)" + (measured ? " \u{00B7} \(WorktreeFormat.size(DiskMonitor.bytes(clearable)))" : ""),
                             filled: true, busy: monitor.isWorking) { askToClear(clearable) }
                        .disabled(monitor.isWorking)
                }
            }
            DiskAutoCleanRow(target: DiskAutoClean.Target(kind), label: Self.autoLabel(kind),
                             due: { days in
                                 let due = DiskMonitor.dueForAutoClean(monitor.items(kind), days: days, now: Date())
                                 return (due.count, DiskMonitor.bytes(due))
                             }, ask: ask, changed: { Task { await monitor.refresh() } })
            if monitor.items == nil {
                HStack(spacing: 8) { DiskSpinner(); Text("Looking\u{2026}") }
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
            } else if items.isEmpty {
                empty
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
                    .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private static func autoLabel(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Clear scratch folders automatically"
        case .version: "Remove old versions automatically"
        case .build: "Clear orphaned build folders automatically"
        case .npx: "Clear unused tools automatically"
        }
    }

    private var empty: some View {
        HStack(spacing: 10) {
            LineGlyph(data: HorizonGlyphs.check, size: 14, lineWidth: 2.4).foregroundStyle(PopoverPalette.successText)
            Text("Nothing here.").font(BrandFonts.sans(13.5)).foregroundStyle(PopoverPalette.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func askToClear(_ chosen: [DiskItem]) {
        let measured = chosen.allSatisfy { $0.bytes != nil }
        let frees = measured ? "Frees \(WorktreeFormat.size(DiskMonitor.bytes(chosen))). " : ""
        let title = chosen.count == 1 ? "Clear \u{201C}\(chosen[0].title)\u{201D}?" : "Clear \(DiskFormat.count(chosen.count, kind))?"
        ask(DiskQuestion(title: title, message: frees + DiskFormat.reassurance(kind)) { await monitor.clear(chosen) })
    }

    private func row(_ item: DiskItem) -> some View {
        let clearable = item.state == .clearable
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(BrandFonts.sans(13, weight: .medium)).lineLimit(1)
                if let detail = item.detail {
                    Text(detail).font(BrandFonts.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DiskChip(text: DiskFormat.label(item), tone: clearable ? .good : item.state == .kept("Unknown") ? .plain : .busy)
                .frame(width: 110, alignment: .leading)
            Text(item.lastUsed.map { TeamFormat.when($0, now: Date()) } ?? "")
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 72, alignment: .trailing)
            Group {
                if let bytes = item.bytes { Text(WorktreeFormat.size(bytes)) } else { DiskSpinner() }
            }
            .frame(width: 70, alignment: .trailing)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 0) {
                if clearable {
                    DiskLink(title: "Clear", busy: monitor.clearing.contains(item.path)) { askToClear([item]) }
                        .disabled(monitor.isWorking)
                } else if item.state == .kept("Unknown") {
                    DiskLink(title: "Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                }
            }
            .frame(width: 46, alignment: .trailing)
        }
        .font(BrandFonts.sans(13))
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .opacity(monitor.clearing.contains(item.path) ? 0.55 : 1)
        .help(item.path)
    }

    /// The small ones as one line: what they come to together, and one action for the lot.
    private func smallRow(_ all: [DiskItem], folded: Bool) -> some View {
        let small = all.filter { $0.state == .clearable }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(all.count) small ones").font(BrandFonts.sans(13, weight: .medium))
                Text("Each under 1 MB \u{00B7} \(small.count) can be cleared").font(BrandFonts.sans(12)).foregroundStyle(PopoverPalette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DiskLink(title: folded ? "List them" : "Fold away") { showingSmall.toggle() }
            Text(WorktreeFormat.size(DiskMonitor.bytes(all)))
                .frame(width: 70, alignment: .trailing)
            HStack(spacing: 0) {
                if !small.isEmpty {
                    DiskLink(title: "Clear", busy: folded && small.contains { monitor.clearing.contains($0.path) }) { askToClear(small) }
                        .disabled(monitor.isWorking)
                }
            }
            .frame(width: 46, alignment: .trailing)
        }
        .font(BrandFonts.sans(13))
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
    }
}
