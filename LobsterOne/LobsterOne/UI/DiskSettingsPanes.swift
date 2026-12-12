import AppKit
import SwiftUI

/// One kind's switch for clearing by itself, with its days menu. Turning it on asks first, since
/// from then on things are deleted without a question each time.
struct DiskAutoCleanRow: View {
    let target: DiskAutoClean.Target
    let symbol: String
    /// "Scratch folders".
    let title: String
    /// How many would go at the next check with the days now chosen, and what they take.
    let due: (Int) -> (count: Int, bytes: Int)
    let ask: (DiskQuestion) -> Void
    let changed: () -> Void
    @AppStorage private var enabled: Bool
    @AppStorage private var days: Int

    init(target: DiskAutoClean.Target, symbol: String, title: String, due: @escaping (Int) -> (count: Int, bytes: Int),
         ask: @escaping (DiskQuestion) -> Void, changed: @escaping () -> Void) {
        self.target = target
        self.symbol = symbol
        self.title = title
        self.due = due
        self.ask = ask
        self.changed = changed
        _enabled = AppStorage(wrappedValue: false, DiskAutoClean.enabledKey(target))
        _days = AppStorage(wrappedValue: DiskAutoClean.defaultDays, DiskAutoClean.daysKey(target))
    }

    /// npx only calls a tool unused after 30 days, so shorter waits would do nothing there.
    private var choices: [Int] { target == .npx || target == .simulator ? DiskAutoClean.choices.filter { $0 >= 30 } : DiskAutoClean.choices }

    var body: some View {
        HStack(spacing: 12) {
            DiskTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DiskFont.sans(14, weight: .medium))
                Text(caption).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Picker("Days without use", selection: $days) {
                ForEach(choices, id: \.self) { Text("After \($0) days").tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .opacity(enabled ? 1 : 0.6)
            Toggle("Clear \(title.lowercased()) automatically", isOn: Binding(get: { enabled }, set: { $0 ? turnOn() : (enabled = false) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(PopoverPalette.brand)
        }
        .padding(.horizontal, 14)
        .frame(height: 66)
    }

    private var caption: String {
        guard enabled else { return "Off" }
        if let last = DiskAutoClean.last(target) {
            return "Last cleared \(WorktreeFormat.size(last.bytes)) \(TeamFormat.when(last.date, now: Date()))"
        }
        return "Nothing cleared yet"
    }

    private func turnOn() {
        let now = due(days)
        let matching = now.count == 0 ? "Nothing matches right now."
            : "\(now.count) \(now.count == 1 ? "matches" : "match") now (\(WorktreeFormat.size(now.bytes))) and will go straight away."
        ask(DiskQuestion(symbol: "clock.arrow.circlepath", title: "Clear \(title.lowercased()) automatically?",
                         message: "Anything on that page that is safe to clear and not used for \(days) days will be cleared without asking. \(matching)",
                         confirm: "Turn on") {
            enabled = true
            changed()
        })
    }
}

/// Automation: what the app may clear by itself, and when it should speak up. One switch per kind.
struct DiskAutomationPane: View {
    @ObservedObject var monitor: DiskMonitor
    let ask: (DiskQuestion) -> Void
    @AppStorage(DiskAlert.enabledKey) private var alertEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 16) {
                DiskPaneHeader(title: "Automation", about: "Clear what is already safe, once it sits unused.") { EmptyView() }
                DiskArt(kind: .clock, width: 120)
            }
            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Clear automatically")
                VStack(spacing: 0) {
                    row(.worktrees, "arrow.triangle.branch", "Merged worktrees") { days in
                        let due = monitor.worktrees.snapshot.map { WorktreeMonitor.dueForAutoRemoval($0, days: days, now: Date()) } ?? []
                        return (due.count, WorktreeSnapshot.bytes(due))
                    }
                    ForEach(DiskView.kinds, id: \.self) { kind in
                        Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                        row(DiskAutoClean.Target(kind), DiskView.symbol(kind), Self.title(kind)) { days in
                            let due = DiskMonitor.dueForAutoClean(monitor.items(kind), days: days, now: Date())
                            return (due.count, DiskMonitor.bytes(due))
                        }
                    }
                }
                .lanternGroup()
                Text("Checked when LobsterOne starts and when you open it. Only what a page already marks as safe is ever cleared.")
                    .font(DiskFont.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Tell me")
                HStack(spacing: 12) {
                    DiskTile(symbol: "bell")
                    Text("When more than \(WorktreeFormat.size(DiskAlert.threshold)) is safe to clear")
                        .font(DiskFont.sans(14, weight: .medium))
                    Spacer(minLength: 8)
                    Toggle("Tell me when more than \(WorktreeFormat.size(DiskAlert.threshold)) is safe to clear", isOn: $alertEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(PopoverPalette.brand)
                        .onChange(of: alertEnabled) { _, on in
                            if on { DiskAlertNotifier.requestPermission() }
                        }
                }
                .padding(.horizontal, 14)
                .frame(height: 66)
                .lanternGroup()
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ target: DiskAutoClean.Target, _ symbol: String, _ title: String,
                     due: @escaping (Int) -> (count: Int, bytes: Int)) -> some View {
        DiskAutoCleanRow(target: target, symbol: symbol, title: title, due: due, ask: ask, changed: { Task { await monitor.refresh() } })
    }

    private static func title(_ kind: DiskItem.Kind) -> String {
        switch kind {
        case .scratch: "Scratch folders"
        case .version: "Old tool versions"
        case .build: "Orphaned build folders"
        case .npx: "Unused npx tools"
        case .simulator: "Simulators"
        }
    }
}

/// Shared dependencies: the one setting that stops the pile growing. Has Claude Code link each new
/// worktree to the main checkout's installed dependencies, so a worktree stops costing a full install.
struct DiskSharingPane: View {
    @ObservedObject var monitor: WorktreeMonitor

    var body: some View {
        let repositories = monitor.snapshot?.repositories.filter { !$0.shareable.isEmpty } ?? []
        return VStack(alignment: .leading, spacing: 22) {
            DiskPaneHeader(title: "Shared dependencies", about: "Stop every new worktree installing its own node_modules.") { EmptyView() }
            if monitor.snapshot == nil {
                LanternLoader(label: "Looking for repositories", style: .page)
            } else if repositories.isEmpty {
                DiskEmpty(art: .branches, title: "Nothing to share",
                          text: "A repository shows up here once it has worktrees and installed dependencies of its own.")
            } else {
                HStack(alignment: .top, spacing: 12) {
                    SharingPicture(shared: false, bytes: example(repositories))
                    SharingPicture(shared: true, bytes: example(repositories))
                }

                VStack(alignment: .leading, spacing: 8) {
                    DiskSectionTitle(text: "Your repositories")
                    VStack(spacing: 0) {
                        ForEach(Array(repositories.enumerated()), id: \.element.id) { index, repository in
                            if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            row(repository)
                        }
                    }
                    .lanternGroup()
                    Text("Applies to worktrees made from now on. One on a branch with different dependencies should run its own install.")
                        .font(DiskFont.sans(12))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// A real size for the picture: what one of these repositories' dependencies take.
    private func example(_ repositories: [WorktreeSnapshot.Repository]) -> Int? {
        repositories.compactMap(\.shareableBytes).filter { $0 > 0 }.max()
    }

    private func row(_ repository: WorktreeSnapshot.Repository) -> some View {
        let on = repository.shareable.allSatisfy(repository.shared.contains)
        let folders = repository.shareable.count == 1 ? repository.shareable[0] : "\(repository.shareable.count) folders"
        let cost = repository.shareableBytes.map { $0 > 0 ? " \u{00B7} \(WorktreeFormat.size($0)) per worktree" : "" } ?? ""
        return HStack(spacing: 12) {
            DiskTile(symbol: on ? "link" : "square.on.square")
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.name).font(DiskFont.sans(14, weight: .medium)).lineLimit(1)
                Text(folders + cost).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if monitor.sharing.contains(repository.root) {
                LanternDots(size: 5)
                    .accessibilityElement()
                    .accessibilityLabel("Changing")
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                Toggle("Share dependencies in \(repository.name)", isOn: Binding(get: { on }, set: { value in
                    Task { await monitor.setSharing(value, in: repository) }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(PopoverPalette.brand)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 66)
        .help("Covers \(repository.shareable.joined(separator: ", ")). Sets Claude Code's worktree.symlinkDirectories in this repository's .claude/settings.local.json.")
    }
}

/// Session history: shown so the number is not a mystery, never cleared.
struct DiskHistoryPane: View {
    @ObservedObject var monitor: DiskMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DiskPaneHeader(title: "Session history", about: "The record of your Claude Code sessions.") { EmptyView() }
            VStack(spacing: 6) {
                DiskArt(kind: .bubbles, width: 180)
                    .padding(.bottom, 10)
                if let bytes = monitor.historyBytes {
                    Text(WorktreeFormat.size(bytes))
                        .font(DiskFont.sans(34, weight: .semibold))
                        .tracking(-0.03 * 34)
                } else {
                    // In the figure's own space, so the words under it stay put when it lands.
                    Text(verbatim: "0 KB")
                        .font(DiskFont.sans(34, weight: .semibold))
                        .hidden()
                        .overlay { LanternLoader(label: "Measuring").fixedSize() }
                }
                Text("LobsterOne never clears it. Claude Code removes old sessions itself, and most of the size is screenshots.")
                    .font(DiskFont.sans(13))
                    .foregroundStyle(PopoverPalette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
                DiskPill(title: "Show in Finder") {
                    NSWorkspace.shared.open(TeamScanner.defaultClaudeDirectory.appendingPathComponent("projects"))
                }
                .padding(.top, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 60)
        }
    }
}

/// Sharing shown with the things themselves: a main checkout and two worktrees, and what each
/// holds. Without sharing, every one has a full copy of the dependencies; with it, the worktrees
/// hold a link to the main checkout's, which takes no space. The total underneath is the point.
struct SharingPicture: View {
    let shared: Bool
    /// What one copy takes, when a repository's has been measured.
    let bytes: Int?

    var body: some View {
        let copies = shared ? 1 : 3
        return VStack(alignment: .leading, spacing: 0) {
            Text(shared ? "With sharing" : "Without sharing")
                .font(DiskFont.sans(13.5, weight: .semibold))
                .padding(.bottom, 10)
            folder("Main", linked: false)
            folder("Worktree 1", linked: shared)
            folder("Worktree 2", linked: shared)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1).padding(.vertical, 10)
            HStack {
                Text(copies == 1 ? "1 copy" : "\(copies) copies")
                Spacer()
                if let bytes { Text(WorktreeFormat.size(bytes * copies)).fontWeight(.semibold) }
            }
            .font(DiskFont.sans(13))
            .foregroundStyle(shared ? PopoverPalette.successText : PopoverPalette.text)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .accessibilityElement(children: .combine)
    }

    /// A folder and the dependencies inside it: a solid block for a real copy, an outline with an
    /// arrow for a link to the main checkout's.
    private func folder(_ name: String, linked: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 18)
            Text(name).font(DiskFont.sans(13)).lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Image(systemName: linked ? "arrow.turn.left.up" : "shippingbox.fill").font(.system(size: 9, weight: .bold))
                Text(linked ? "link to Main" : bytes.map(WorktreeFormat.size) ?? "own copy")
                    .font(DiskFont.sans(11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(linked ? PopoverPalette.brandText : PopoverPalette.onBrand)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background {
                if linked {
                    Capsule().strokeBorder(PopoverPalette.brand, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
                } else {
                    Capsule().fill(PopoverPalette.brand)
                }
            }
        }
        .frame(height: 34)
    }
}
