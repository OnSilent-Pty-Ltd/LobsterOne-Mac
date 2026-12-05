import AppKit
import SwiftUI

/// Settings › Tools: LobsterOne's plugin for Paseo and for Orca, one row for each that is on
/// this Mac. Absent when neither is, or when this build carries no plugin to offer.
struct ToolPluginsSection: View {
    struct Row: Identifiable, Equatable {
        let tool: ToolPlugin.Tool
        var status: ToolPlugin.Status

        var id: String { tool.id }
    }

    /// The install waiting on the person's answer.
    private struct Question: Identifiable {
        let tool: ToolPlugin.Tool
        let consent: ToolPlugin.Consent

        var id: String { tool.id }
    }

    @State private var rows: [Row]
    @State private var busy: ToolPlugin.Tool?
    @State private var question: Question?
    @State private var error: String?
    /// Rows given from outside are shown as they are and never read from the tools.
    private let fixed: Bool

    /// `showing` is for pictures of the section: sample rows, and the line an error would add.
    init(showing rows: [Row]? = nil, error: String? = nil) {
        _rows = State(initialValue: rows ?? [])
        _error = State(initialValue: error)
        fixed = rows != nil
    }

    var body: some View {
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    LanternGroupTitle(text: "Inside other apps")
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { divider }
                            self.row(row)
                        }
                        if let error {
                            divider
                            Text(error)
                                .font(BrandFonts.sans(12.5))
                                .foregroundStyle(PopoverPalette.criticalText)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .lanternGroup()
                }
            }
        }
        .task { await refresh() }
        // Coming back from opening Paseo or Orca, the row should say what is true now.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
        .alert(question.map { "Install the LobsterOne plugin in \($0.tool.title)?" } ?? "",
               isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
               presenting: question) { question in
            Button("Install") { install(question) }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(question.consent.text)
        }
    }

    private var divider: some View {
        Rectangle().fill(PopoverPalette.divider).frame(height: 1)
    }

    private func row(_ row: Row) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.tool.title)
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                Text(Self.detail(row))
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            actions(row)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 56)
    }

    static func detail(_ row: Row) -> String {
        switch row.status {
        case .notInstalled: row.tool.summary
        case .installed(current: true): "Installed. It shows what this app counts, with no login of its own."
        case .installed(current: false): "Installed. This LobsterOne carries a newer version of it."
        case .installedElsewhere: "\(row.tool.title) has a LobsterOne plugin from another folder. Installing replaces it with this app's."
        case .notRunning: "Open \(row.tool.title) to install LobsterOne's plugin in it."
        }
    }

    @ViewBuilder
    private func actions(_ row: Row) -> some View {
        let working = busy == row.tool
        switch row.status {
        case .notInstalled, .installedElsewhere:
            LanternButton(title: "Install", primary: true, busy: working) { prepare(row.tool) }
                .accessibilityLabel("Install the LobsterOne plugin in \(row.tool.title)")
        case .installed(let current):
            LanternActions {
                if !current {
                    LanternButton(title: "Update", busy: working) { prepare(row.tool) }
                        .accessibilityLabel("Update the LobsterOne plugin in \(row.tool.title)")
                }
                LanternButton(title: "Remove", busy: working && current) { remove(row.tool) }
                    .accessibilityLabel("Remove the LobsterOne plugin from \(row.tool.title)")
            }
        case .notRunning:
            LanternActions {
                LanternButton(title: "Open \(row.tool.title)") { open(row.tool) }
            }
        }
    }

    // MARK: Actions

    /// Every tool on this Mac that has a plugin to offer or one already in place.
    private func refresh() async {
        guard !fixed else { return }
        let found = await Task.detached { () -> [Row] in
            ToolPlugin.Tool.allCases.compactMap { tool in
                guard let plugin = ToolPlugin(tool) else { return nil }
                let status = plugin.status()
                if plugin.bundled == nil, status == .notInstalled || status == .notRunning { return nil }
                return Row(tool: tool, status: status)
            }
        }.value
        if found != rows { rows = found }
    }

    private func prepare(_ tool: ToolPlugin.Tool) {
        work(on: tool) { plugin in
            let consent = try plugin.prepare()
            return { if let consent { question = Question(tool: tool, consent: consent) } }
        }
    }

    private func install(_ question: Question) {
        work(on: question.tool) { plugin in
            try plugin.install(question.consent)
            return {}
        }
    }

    private func remove(_ tool: ToolPlugin.Tool) {
        work(on: tool) { plugin in
            try plugin.remove()
            return {}
        }
    }

    private func open(_ tool: ToolPlugin.Tool) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tool.bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Runs one step off the main thread, then what it hands back on it, and reads the row again.
    private func work(on tool: ToolPlugin.Tool, _ step: @escaping @Sendable (ToolPlugin) throws -> @MainActor () -> Void) {
        guard busy == nil else { return }
        busy = tool
        error = nil
        Task {
            let outcome = await Task.detached { () -> Result<@MainActor () -> Void, Error> in
                guard let plugin = ToolPlugin(tool) else { return .failure(ToolPlugin.Failure.notRunning(tool)) }
                return Result { try step(plugin) }
            }.value
            switch outcome {
            case .success(let after): after()
            case .failure(let failure): error = failure.localizedDescription
            }
            busy = nil
            await refresh()
        }
    }
}
