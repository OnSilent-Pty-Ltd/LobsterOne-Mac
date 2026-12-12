import AppKit
import SwiftUI

/// "Keep this Mac fast": Spotlight, Backups and iCloud. Simulators is a kind of leftover and uses
/// `DiskItemsPane`.
nonisolated enum SpeedFormat {
    static func count(_ files: Int) -> String {
        files.formatted(.number)
    }

    /// "412K files" for a card's corner.
    static func short(_ files: Int) -> String {
        files >= 1_000_000 ? String(format: "%.1fM", Double(files) / 1_000_000)
            : files >= 1_000 ? "\(files / 1_000)K" : "\(files)"
    }
}

/// A row's figure on the right, with the loading dots until it is known.
private struct SpeedFigure: View {
    let text: String?

    var body: some View {
        Group {
            if let text { Text(text) } else { LanternLoader(dots: 5) }
        }
        .font(BrandFonts.mono(12.5))
        .foregroundStyle(PopoverPalette.secondary)
        .frame(width: 110, alignment: .trailing)
    }
}

private struct SpeedProblem: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DiskFont.sans(13))
            .foregroundStyle(PopoverPalette.warningText)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SpeedNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DiskFont.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

// MARK: - Spotlight

struct SpotlightPane: View {
    @ObservedObject var monitor: MacSpeedMonitor
    /// The folders the walkthrough is open for.
    @State private var walking: [SpotlightGuard.Folder] = []
    @State private var showingWalkthrough = false
    /// Below this a folder costs Spotlight next to nothing, and gets no button.
    static let worthIt = 1_000

    var body: some View {
        let folders = monitor.spotlight ?? []
        let indexed = folders.filter { ($0.indexed ?? 0) >= SpotlightPane.worthIt }
        return VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: "Spotlight",
                           about: "macOS re-indexes every file an agent touches. Where nobody searches, that's CPU and battery for nothing. Your files stay exactly where they are.") {
                if !indexed.isEmpty {
                    DiskPill(title: indexed.count == 1 ? "Leave it out" : "Leave all \(indexed.count) out", filled: true) { walk(indexed) }
                }
            }
            if monitor.spotlight == nil {
                LanternLoader(label: "Looking where your agents work", style: .page)
            } else if folders.isEmpty {
                DiskEmpty(art: .bubbles, title: "Nothing to leave out",
                          text: "Once Claude Code has run in a repository, its folder shows up here.")
            } else {
                meter(folders)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        DiskSectionTitle(text: "Where your agents work")
                        VStack(spacing: 0) {
                            ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                                if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                                row(folder)
                            }
                        }
                        .lanternGroup()
                        SpeedNote(text: "Leave out shows you, step by step, how to add a folder to Spotlight's Search Privacy list. LobsterOne counts again by itself to confirm, and never turns Spotlight off for the whole Mac.")
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showingWalkthrough) {
            SpotlightWalkthrough(folders: walking) {
                showingWalkthrough = false
                monitor.watch(walking)
            }
        }
    }

    private func walk(_ folders: [SpotlightGuard.Folder]) {
        walking = folders
        showingWalkthrough = true
        NSWorkspace.shared.open(SpotlightGuard.settingsURL)
    }

    private func meter(_ folders: [SpotlightGuard.Folder]) -> some View {
        let counted = folders.filter { $0.indexed != nil }
        return HStack(alignment: .top, spacing: 18) {
            figure("Indexed where agents work", monitor.indexedTotal.map { SpeedFormat.count($0) + " files" }, accent: true)
            figure("Spotlight right now", monitor.spotlightCPU.map { "\(Int($0.rounded()))% CPU" })
            figure("Left out", counted.count == folders.count ? "\(folders.filter(\.isClear).count) of \(folders.count)" : nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup(12)
    }

    private func figure(_ label: String, _ value: String?, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary)
            if let value {
                Text(value).font(BrandFonts.sans(21, weight: .heavy)).foregroundStyle(accent ? PopoverPalette.brand : PopoverPalette.text)
            } else {
                LanternLoader(dots: 5).frame(height: 27)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ folder: SpotlightGuard.Folder) -> some View {
        HStack(spacing: 12) {
            DiskTile(symbol: folder.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.title).font(DiskFont.sans(14, weight: .medium)).lineLimit(1)
                Text(folder.detail).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if folder.isClear {
                DiskChip(text: "Not indexed", tone: .good, tick: true)
            } else {
                SpeedFigure(text: folder.indexed.map { SpeedFormat.count($0) + " files" })
            }
            HStack(spacing: 0) {
                if (folder.indexed ?? 0) >= Self.worthIt {
                    DiskLink(title: "Leave out") { walk([folder]) }
                }
            }
            .frame(width: 78, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
        .help(folder.paths.joined(separator: "\n"))
    }
}

// MARK: - Backups

struct BackupsPane: View {
    @ObservedObject var monitor: MacSpeedMonitor

    var body: some View {
        let folders = monitor.backups ?? []
        let groups = BackupGuard.Group.allCases.filter { group in folders.contains { $0.group == group } }
        let open = groups.filter { group in folders.contains { $0.group == group && !$0.skipped } }
        let done = groups.filter { !open.contains($0) }
        return VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: "Backups",
                           about: "Time Machine copies every node_modules and build folder again and again, though one install or build brings it all back. Your code itself stays backed up.") {
                if !open.isEmpty {
                    DiskPill(title: monitor.backupBytes.map { "Skip \(WorktreeFormat.size($0))" } ?? "Skip them all", filled: true,
                             busy: !monitor.changing.isEmpty) { Task { await monitor.skipAll() } }
                }
            }
            if let problem = monitor.problem { SpeedProblem(text: problem) }
            if !monitor.timeMachineSetUp {
                SpeedNote(text: "Time Machine isn't backing up this Mac right now. Skipping still applies once it is.")
            }
            if monitor.backups == nil {
                LanternLoader(label: "Looking for rebuildable folders", style: .page)
            } else if folders.isEmpty {
                DiskEmpty(art: .clock, title: "Nothing to skip", text: "Rebuildable folders in the repositories your agents work in show up here.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            DiskTile(symbol: "arrow.clockwise")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Skip new ones automatically").font(DiskFont.sans(14, weight: .medium))
                                Text("Checked when LobsterOne starts and when you open it").font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary)
                            }
                            Spacer(minLength: 8)
                            Toggle("Skip new ones automatically", isOn: Binding(get: { monitor.autoSkip }, set: { monitor.autoSkip = $0 }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .tint(PopoverPalette.brand)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 66)
                        .lanternGroup()
                        if !open.isEmpty { group("Rebuildable, still backed up", open, folders) }
                        if !done.isEmpty { group("Already skipped", done, folders) }
                        SpeedNote(text: "Nothing is deleted. Skipped folders stay on disk; only Time Machine leaves them out. No password needed.")
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func group(_ title: String, _ groups: [BackupGuard.Group], _ folders: [BackupGuard.Folder]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DiskSectionTitle(text: title)
            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element) { index, group in
                    if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                    row(group, folders.filter { $0.group == group })
                }
            }
            .lanternGroup()
        }
    }

    private func row(_ group: BackupGuard.Group, _ folders: [BackupGuard.Folder]) -> some View {
        let open = folders.filter { !$0.skipped }
        let shown = open.isEmpty ? folders : open
        let measured = shown.allSatisfy { $0.bytes != nil }
        let repos = Set(folders.compactMap(\.repository)).count
        let where_ = repos > 0 ? "\(folders.count) \(folders.count == 1 ? "folder" : "folders") in \(repos) \(repos == 1 ? "repo" : "repos")"
            : folders.count == 1 ? SpotlightGuard.abbreviated(folders[0].path) : "\(folders.count) folders"
        let busy = folders.contains { monitor.changing.contains($0.path) }
        return HStack(spacing: 12) {
            DiskTile(symbol: group.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title).font(DiskFont.sans(14, weight: .medium)).lineLimit(1)
                Text(where_ + " \u{00B7} " + group.back).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if open.isEmpty { DiskChip(text: "Skipped", tone: .good, tick: true) }
            SpeedFigure(text: measured ? WorktreeFormat.size(shown.reduce(0) { $0 + ($1.bytes ?? 0) }) : nil)
            HStack(spacing: 0) {
                DiskLink(title: open.isEmpty ? "Back up" : "Skip", busy: busy) {
                    Task { await monitor.setBackup(group, skipped: !open.isEmpty) }
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
        .help(folders.map(\.path).joined(separator: "\n"))
    }
}

// MARK: - iCloud

struct ICloudPane: View {
    @ObservedObject var monitor: MacSpeedMonitor
    @State private var copied: String?

    var body: some View {
        let repositories = monitor.icloud ?? []
        let trees = repositories.reduce(0) { $0 + $1.worktrees }
        return VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: "iCloud",
                           about: "Code in a folder iCloud syncs is uploaded on every change an agent makes, and git already keeps it safe.") { EmptyView() }
            if monitor.icloud == nil {
                LanternLoader(label: "Looking where your agents work", style: .page)
            } else if repositories.isEmpty {
                DiskEmpty(art: .parcel, title: "Nothing synced",
                          text: "None of the repositories your agents work in sit in a folder iCloud syncs.")
            } else {
                SpeedProblem(text: "\(repositories.count) \(repositories.count == 1 ? "repo" : "repos")\(trees > 0 ? " and \(trees) \(trees == 1 ? "worktree" : "worktrees")" : "") \(repositories.count + trees == 1 ? "is" : "are") synced. Moving them out is the fix. The app won't move them for you, because open sessions and editors point at these paths.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(spacing: 0) {
                            ForEach(Array(repositories.enumerated()), id: \.element.id) { index, repository in
                                if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                                row(repository)
                            }
                        }
                        .lanternGroup()
                        VStack(alignment: .leading, spacing: 8) {
                            DiskSectionTitle(text: "How to move one")
                            VStack(alignment: .leading, spacing: 6) {
                                Text("1. Finish or stop the sessions running in it.")
                                Text("2. Drag the folder to ~/Code, or anywhere outside Desktop, Documents and iCloud Drive.")
                                (Text("3. Run ") + Text("git worktree repair").font(BrandFonts.mono(12.5)) + Text(" in it if it has worktrees."))
                                Text("Or copy the prompt on its row and paste it into Claude Code.").foregroundStyle(PopoverPalette.secondary)
                            }
                            .font(DiskFont.sans(13))
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lanternGroup()
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ repository: ICloudCheck.Repository) -> some View {
        let trees = repository.worktrees > 0 ? " \u{00B7} \(repository.worktrees) \(repository.worktrees == 1 ? "worktree" : "worktrees")" : ""
        return HStack(spacing: 12) {
            DiskTile(symbol: "icloud")
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.name).font(DiskFont.sans(14, weight: .medium)).lineLimit(1)
                Text(SpotlightGuard.abbreviated(repository.path) + trees).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            DiskChip(text: repository.place, tone: .warn)
            DiskLink(title: copied == repository.path ? "Copied" : "Copy prompt") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ICloudCheck.prompt(for: repository), forType: .string)
                copied = repository.path
            }
            DiskLink(title: "Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repository.path)]) }
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
        .help(repository.path)
    }
}
