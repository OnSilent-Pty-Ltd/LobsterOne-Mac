import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One of a crew member's own files. Shown in the window rather than handed to the Mac's default
/// app for Markdown, which on a developer's Mac is often Xcode.
enum CrewFileKind: Hashable, CaseIterable {
    case ledger, charter, notebook

    var title: String {
        switch self {
        case .ledger: "Tasks"
        case .charter: "Profile"
        case .notebook: "Memory"
        }
    }

    func caption(for name: String) -> String {
        switch self {
        case .ledger: "What \(name) found, and what you ruled."
        case .charter: "Who \(name) is and how they work. Claude Code reads it on every run."
        case .notebook: "What \(name) keeps between runs."
        }
    }

    func url(for member: TeamMember) -> URL? {
        switch self {
        case .ledger: CrewFindings.url(for: member)
        case .charter: member.charterURL
        case .notebook: member.notebook?.url
        }
    }
}

/// A crew member's file, read in place and laid out for what it is: the ledger as a desk to rule
/// on findings, the charter as a spec, the notebook as its notes. Editing the charter or notebook
/// goes to the Mac's text editor, by choice.
struct CrewFileView: View {
    @ObservedObject var team: TeamMonitor
    let member: TeamMember?
    let name: String
    let face: String?
    let kind: CrewFileKind
    /// The folders the crew's jobs run in, where a finding's file is looked for.
    let folders: [String]
    /// Opens another of the member's files in place of this one.
    let open: (CrewFileKind) -> Void
    let close: () -> Void
    /// Gives the member a job now, in one folder, to look again at what they found there. Nil
    /// where there is no calendar to put it on.
    var recheck: ((String) -> Void)?
    @State private var raw: String?
    @State private var missing = false
    @State private var findings: [CrewFinding] = []
    @State private var notebook = CrewNotebook()

    private var url: URL? { member.flatMap { kind.url(for: $0) } }

    /// The files this member has: a ledger once a review has written one, a notebook only for
    /// `memory: user`.
    private var kinds: [CrewFileKind] {
        guard let member else { return [kind] }
        return CrewFileKind.allCases.filter { candidate in
            switch candidate {
            case .ledger: candidate == kind || FileManager.default.fileExists(atPath: CrewFindings.url(for: member).path)
            case .charter: true
            // Reached from a "Memory full" warning; not offered beside the other two.
            case .notebook: candidate == kind
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, LanternPage.side)
                .padding(.top, LanternPage.top - 8)
                .padding(.bottom, kind == .ledger && !missing ? 18 : 6)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
        .task(id: url) { load() }
        // Ledger lines, notes and charters are written by agents and the repos they read, so a
        // Markdown link in them opens nothing.
        .environment(\.openURL, OpenURLAction { _ in .discarded })
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CrewFace(face: face, name: name, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(BrandFonts.sans(14, weight: .semibold))
                    if let title = member?.persona?.title ?? member.map({ TeamScanner.title($0.name) }), title != name {
                        Text(title).font(BrandFonts.sans(12.5)).foregroundStyle(PopoverPalette.secondary)
                    }
                }
                Spacer(minLength: 12)
                if kinds.count > 1 { tabs }
            }
            Text(kind.title)
                .font(BrandFonts.sans(32, weight: .heavy))
                .tracking(-0.03 * 32)
                .lineLimit(1)
                .padding(.top, 20)
                .accessibilityAddTraits(.isHeader)
            Text(kind.caption(for: name))
                .font(BrandFonts.sans(13.5))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.top, 5)
        }
    }

    /// The member's files side by side, so going from one to the next needs no trip back to Crew.
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(kinds, id: \.self) { candidate in
                let on = candidate == kind
                let open = candidate == .ledger ? findings.filter { $0.status == .open }.count : 0
                Button { if !on { self.open(candidate) } } label: {
                    HStack(spacing: 6) {
                        Text(candidate.title).font(BrandFonts.sans(13, weight: .semibold))
                        if open > 0 {
                            Text("\(open)").font(BrandFonts.mono(11, weight: .semibold)).foregroundStyle(PopoverPalette.brandText)
                        }
                    }
                    .foregroundStyle(on ? PopoverPalette.text : PopoverPalette.secondary)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 7).fill(LanternPalette.card)
                                .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityLabel(open > 0 ? "\(candidate.title), \(open) open" : candidate.title)
            }
        }
        .padding(3)
        .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 9))
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if missing {
            Text(kind == .ledger
                 ? "\(name) has no tasks for you yet. They start with the first review."
                 : "This file isn\u{2019}t there any more. It comes back on the next run.")
                .font(BrandFonts.sans(13.5))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 16)
        } else if let raw, let member {
            switch kind {
            case .ledger:
                CrewLedgerDesk(team: team, member: member, name: name, findings: $findings,
                               locate: { TeamFormat.locate($0, near: folders, remembered: CrewProjectPlaces().load()) },
                               project: { CrewHandoff.projectFolder($0, near: folders, remembered: CrewProjectPlaces().load()) },
                               recheck: recheck, reload: load)
            case .charter:
                CrewCharterPage(charter: CrewCharter(raw), member: member, name: name,
                                guarded: CrewInstaller.hasGuard(raw, agent: member.name), open: open)
            case .notebook:
                CrewNotebookPage(notebook: notebook, name: name,
                                 hasLedger: FileManager.default.fileExists(atPath: CrewFindings.url(for: member).path))
            }
        } else {
            LanternLoader(label: "Opening the \(kind.title.lowercased())")
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 16)
        }
    }

    private func load() {
        if let member { findings = CrewFindings.read(for: member) }
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else {
            raw = nil
            missing = true
            return
        }
        missing = false
        raw = text
        if kind == .notebook { notebook = CrewNotebook(index: url) }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if let url, !missing {
                CrewFileButton(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                if kind != .ledger, let editor = Self.textEditor {
                    CrewFileButton(title: "Edit in \(editor.deletingPathExtension().lastPathComponent)") {
                        NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
                    }
                }
                Text(TeamFormat.homePath(url))
                    .font(BrandFonts.mono(11))
                    .foregroundStyle(PopoverPalette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 8)
            CrewFileButton(title: "Done", filled: true, action: close)
        }
        .padding(.horizontal, LanternPage.side)
        .padding(.vertical, 14)
    }

    /// The Mac's plain-text editor (TextEdit unless changed), never the source-code app.
    private static var textEditor: URL? { NSWorkspace.shared.urlForApplication(toOpen: .plainText) }

    /// The file as DigestText reads it: no settings block, every heading level as a heading,
    /// code fences dropped so their lines read as text.
    static func readable(_ raw: String) -> String {
        var lines = raw.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }
        return lines.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { return nil }
            if let hashes = trimmed.firstIndex(where: { $0 != "#" }), trimmed[..<hashes].count >= 1,
               trimmed[hashes] == " " {
                return "## " + trimmed[hashes...].trimmingCharacters(in: .whitespaces)
            }
            return line
        }
        .joined(separator: "\n")
    }
}

/// The pill buttons along the foot of a crew file.
private struct CrewFileButton: View {
    let title: String
    var filled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13, weight: .semibold))
                .foregroundStyle(filled ? LanternPalette.onInk : PopoverPalette.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(filled ? LanternPalette.ink : (hovering ? LanternPalette.rowHover : LanternPalette.ground), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Ledger

/// The ledger as a desk: every finding in a list, one open beside it, and the ruling one key away.
/// A ruling goes into the member's own ledger; a dismissal with a reason also goes into their
/// notebook as an accepted risk, which the charter tells them to check before raising anything.
struct CrewLedgerDesk: View {
    @ObservedObject var team: TeamMonitor
    let member: TeamMember
    let name: String
    @Binding var findings: [CrewFinding]
    let locate: (CrewFinding) -> URL?
    /// The finding's project folder on this Mac, where Claude Code is started.
    var project: (CrewFinding) -> URL? = { _ in nil }
    /// Asks the member to look again now, in one folder.
    var recheck: ((String) -> Void)?
    let reload: () -> Void

    enum Filter: CaseIterable {
        case open, kept, fixed, dismissed, suspected, all

        var title: String {
            switch self {
            case .open: "Open"
            case .kept: "To fix"
            case .fixed: "Fixed"
            case .dismissed: "Not a problem"
            case .suspected: "Suspected"
            case .all: "All"
            }
        }
    }

    /// A finding with its place in the ledger, which reviewers cite ("recheck of line 4").
    struct Row: Identifiable {
        let line: Int
        let finding: CrewFinding
        let remark: CrewFindingRemark
        var id: Int { line }

        var file: String { finding.place.split(separator: "/").last.map(String.init) ?? finding.place }
        var folder: String {
            guard let slash = finding.place.lastIndex(of: "/") else { return "" }
            return String(finding.place[...slash])
        }
    }

    @State private var filter: Filter = .open
    @State private var chosen = false
    @State private var selected: Int?
    @State private var reason = ""
    @State private var problem: String?
    @State private var busy = false
    /// Findings handed to Claude Code, by id, with when.
    @State private var handoffs = CrewHandoffs().load()
    /// Findings the member was asked to look at again from here, this visit.
    @State private var asked: Set<String> = []
    /// A word after Copy brief, so the click is seen to have done something.
    @State private var copied: String?
    /// Bumped when the person points at a project's folder, so the page looks again.
    @State private var placesChanged = 0
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rows: [Row] {
        findings.enumerated().map { Row(line: $0.offset + 1, finding: $0.element, remark: CrewFindingRemark($0.element.summary)) }
    }

    private func shows(_ row: Row, _ filter: Filter) -> Bool {
        switch filter {
        case .open: row.finding.status == .open
        case .kept: row.finding.status == .kept
        case .fixed: row.finding.status == .fixed
        case .dismissed: row.finding.status == .dismissed
        case .suspected: row.remark.isSuspected
        case .all: true
        }
    }

    /// The projects in the order they first come up, each with its findings.
    private var groups: [(project: String, rows: [Row])] {
        var order: [String] = []
        var byProject: [String: [Row]] = [:]
        for row in rows where shows(row, filter) {
            if byProject[row.finding.project] == nil { order.append(row.finding.project) }
            byProject[row.finding.project, default: []].append(row)
        }
        return order.map { ($0, byProject[$0] ?? []) }
    }

    /// The findings as the list shows them, top to bottom.
    private var visible: [Row] { groups.flatMap(\.rows) }

    private var current: Row? {
        let visible = visible
        return visible.first { $0.line == selected } ?? visible.first
    }

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: 300)
                .background(LanternPalette.cardQuiet)
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            if let row = current {
                detail(row).id(row.line)
            } else {
                Text(rows.isEmpty ? "No findings yet." : "Nothing here.")
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
        .background { if !typing { keys } }
        .onAppear {
            guard !chosen else { return }
            chosen = true
            // Nothing to rule on: what is waiting to be fixed, else everything.
            if !rows.contains(where: { $0.finding.status == .open }) {
                filter = rows.contains(where: { $0.finding.status == .kept }) ? .kept : .all
            }
        }
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 0) {
            filters
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.project) { group in
                            Text(Self.projectTitle(group.project))
                                .font(BrandFonts.sans(10.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(PopoverPalette.tertiary)
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.top, 14)
                                .padding(.bottom, 6)
                                .help(group.project)
                            ForEach(group.rows) { row in
                                listRow(row, on: row.line == current?.line).id(row.line)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selected) { _, line in
                    guard let line else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { scroller.scrollTo(line) }
                }
            }
        }
    }

    private var filters: some View {
        let counts = Dictionary(uniqueKeysWithValues: Filter.allCases.map { f in (f, rows.filter { shows($0, f) }.count) })
        return FlowRow(spacing: 4) {
            ForEach(Filter.allCases, id: \.self) { f in
                let on = f == filter
                Button { filter = f; selected = nil } label: {
                    HStack(spacing: 4) {
                        Text(f.title)
                        Text("\(counts[f] ?? 0)").monospacedDigit().opacity(0.6)
                    }
                    .font(BrandFonts.sans(12, weight: .semibold))
                    .foregroundStyle(on ? LanternPalette.onInk : PopoverPalette.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(on ? LanternPalette.ink : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private func listRow(_ row: Row, on: Bool) -> some View {
        Button { select(row.line) } label: {
            HStack(alignment: .top, spacing: 9) {
                Circle().fill(dot(row.finding.status)).frame(width: 7, height: 7).padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.file)
                            .font(BrandFonts.mono(11, weight: .medium))
                            .foregroundStyle(PopoverPalette.brandText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(Self.day(row.finding.date, long: false))
                            .font(BrandFonts.sans(11.5))
                            .foregroundStyle(PopoverPalette.tertiary)
                    }
                    DigestText.inline(row.remark.text)
                        .font(BrandFonts.sans(12.8))
                        .foregroundStyle(row.finding.status == .dismissed ? PopoverPalette.tertiary : PopoverPalette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if row.remark.isSuspected {
                        Text("suspected").font(BrandFonts.sans(11)).italic().foregroundStyle(PopoverPalette.brandText)
                    }
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? LanternPalette.card : .clear)
            .overlay(alignment: .leading) { if on { Rectangle().fill(PopoverPalette.brand).frame(width: 3) } }
            .overlay(alignment: .bottom) { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.file), \(Self.status(row.finding.status)): \(row.remark.text)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func dot(_ status: CrewFinding.Status) -> Color {
        switch status {
        case .open: PopoverPalette.brand
        case .kept: PopoverPalette.warningText
        case .fixed: PopoverPalette.successText
        case .dismissed: LanternPalette.cardLineHover
        }
    }

    // MARK: Detail

    private func detail(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    (Text("\(row.finding.project)  /  \(row.folder)").foregroundStyle(PopoverPalette.tertiary)
                        + Text(row.file).foregroundStyle(PopoverPalette.brandText))
                        .font(BrandFonts.mono(11.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.finding.place)
                    DigestText.inline(row.remark.text)
                        .font(BrandFonts.sans(19, weight: .semibold))
                        .tracking(-0.15)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    facts(row).padding(.top, 16)
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            ruling(row)
                .padding(.horizontal, 28)
                .padding(.bottom, 18)
        }
    }

    private func facts(_ row: Row) -> some View {
        let laterLooks = rows.filter { $0.remark.recheck == row.line }
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 11) {
            fact("Raised") {
                Text("\(Self.day(row.finding.date, long: true)), ledger line \(row.line)")
            }
            if !row.remark.labels.isEmpty {
                fact("How sure") {
                    HStack(spacing: 6) {
                        ForEach(row.remark.labels, id: \.self) { label in
                            Text(label.prefix(1).uppercased() + label.dropFirst())
                                .font(BrandFonts.sans(12, weight: .semibold))
                                .foregroundStyle(label == "suspected" ? PopoverPalette.brandText : PopoverPalette.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background {
                                    if label == "suspected" {
                                        RoundedRectangle(cornerRadius: 5)
                                            .strokeBorder(PopoverPalette.bar, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                                    } else {
                                        RoundedRectangle(cornerRadius: 5).fill(LanternPalette.ground)
                                    }
                                }
                        }
                    }
                }
            }
            if let line = row.remark.recheck, let earlier = rows.first(where: { $0.line == line }) {
                fact("Looks again at") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        lineLink(line)
                        Text((row.remark.at.map { "after \($0): " } ?? "") + earlier.remark.text)
                            .foregroundStyle(PopoverPalette.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            if !laterLooks.isEmpty {
                fact("Looked at again") {
                    HStack(spacing: 8) { ForEach(laterLooks) { lineLink($0.line) } }
                }
            }
            fact("Status") {
                Text(Self.statusSentence(row.finding.status, name: name))
            }
        }
        .font(BrandFonts.sans(13))
    }

    private func fact<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        GridRow {
            Text(label).foregroundStyle(PopoverPalette.secondary).gridColumnAlignment(.leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func lineLink(_ line: Int) -> some View {
        Button("Line \(line)") {
            if let row = rows.first(where: { $0.line == line }), !shows(row, filter) { filter = .all }
            select(line)
        }
        .buttonStyle(.plain)
        .font(BrandFonts.sans(13, weight: .semibold))
        .foregroundStyle(PopoverPalette.brandText)
        .fixedSize()
    }

    private func ruling(_ row: Row) -> some View {
        let file = placesChanged >= 0 ? locate(row.finding) : nil
        let notes = member.notebook != nil
        return VStack(alignment: .leading, spacing: 10) {
            if row.finding.status == .open {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your ruling").font(BrandFonts.sans(13.5, weight: .semibold))
                    Text(notes
                         ? "Real if it should be fixed. Not a problem if it isn\u{2019}t, or if you accept the risk: say why and it goes in \(name)\u{2019}s notebook."
                         : "Real if it should be fixed. Not a problem if it isn\u{2019}t, or if you accept the risk.")
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if notes {
                    TextField("Why it\u{2019}s not a problem (optional)", text: $reason)
                        .textFieldStyle(.plain)
                        .font(BrandFonts.sans(13))
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(LanternPalette.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(typing ? PopoverPalette.brand : LanternPalette.cardLine))
                        .focused($typing)
                        .onSubmit { decide(row, .dismissed) }
                        .onExitCommand { typing = false }
                }
                HStack(spacing: 8) {
                    if let file {
                        CrewOpenButton(file: file)
                    }
                    Spacer(minLength: 8)
                    TriageButton(title: "Not a problem", key: typing ? "\u{21A9}" : "D", prominent: false) { decide(row, .dismissed) }
                        .help("\(name) will not raise it again.")
                    TriageButton(title: "It\u{2019}s real", key: "K", prominent: true) { decide(row, .kept) }
                        .help("It was real. \(name) will say so if it comes back.")
                }
            } else if row.finding.status == .kept {
                toFix(row, file: file)
            } else {
                HStack(spacing: 8) {
                    (row.finding.status == .fixed
                     ? Text("\(name) found it ") + Text("fixed").bold() + Text(" in the code.")
                     : Text("You ruled this ") + Text("not a problem").bold() + Text("."))
                        .font(BrandFonts.sans(13))
                    Spacer(minLength: 8)
                    if let file { CrewOpenButton(file: file) }
                    TriageButton(title: "Reopen", key: "", prominent: false) { decide(row, .open) }
                        .help("Back to open. \(name) will raise it again until you rule.")
                }
            }
            if let problem {
                Text(problem)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.criticalText)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 12))
        .disabled(busy)
    }

    /// A finding ruled real: who fixes it, and how it gets closed. Claude Code fixes it, in the
    /// person's own session; the reviewer closes it when it is gone from the code.
    private func toFix(_ row: Row, file: URL?) -> some View {
        let id = row.finding.id
        let handed = handoffs[id]
        let folder = placesChanged >= 0 ? project(row.finding) : nil
        let explanation = handed.map {
            "Handed to Claude Code \(TeamFormat.when($0, now: Date())). \(name) marks it fixed once it\u{2019}s gone from the code."
        } ?? "Hand it to Claude Code in \(row.finding.project). \(name) looks again on the next review and marks it fixed."
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(handed == nil ? "To fix" : "With Claude Code").font(BrandFonts.sans(13.5, weight: .semibold))
                Text(explanation)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The sentence gets the width; the buttons sit on their own line under it.
            if folder == nil {
                Text("LobsterOne doesn\u{2019}t know where \(row.finding.project) is on this Mac.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    TriageButton(title: "Choose the folder\u{2026}", key: "", prominent: true) { choose(row.finding.project) }
                        .help("Point at \(row.finding.project) once; it is remembered for every finding about it.")
                }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // Also for a fix made some other way: the reviewer is the one who says it is gone.
                if let folder, let recheck {
                    TriageButton(title: asked.contains(id) ? "Asked" : "Ask \(name) to check", key: "", prominent: false) {
                        recheck(folder.path)
                        asked.insert(id)
                    }
                    .disabled(asked.contains(id))
                    .help("\(name) looks at \(row.finding.project) now and marks what is fixed. One run on your plan.")
                }
                if let folder {
                    TriageButton(title: handed == nil ? "Hand off to Claude Code" : "Hand off again", key: "", prominent: handed == nil) {
                        handOff(row, folder: folder)
                    }
                    .help("Opens Claude Code in \(TeamFormat.homePath(folder)) with this finding as its first message.")
                }
            }
            HStack(spacing: 14) {
                Button(copied == id ? "Copied" : "Copy brief") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CrewHandoff.brief(row.finding, reviewer: name), forType: .string)
                    copied = id
                }
                .help("The message Claude Code would get, to paste wherever you work")
                Button("Reopen") { decide(row, .open) }
                    .help("Back to open. \(name) will raise it again until you rule.")
                Spacer(minLength: 0)
                // With the quiet links, so the buttons above never squeeze it to its arrow.
                if let file { CrewOpenButton(file: file) }
            }
            .buttonStyle(.plain)
            .font(BrandFonts.sans(12, weight: .semibold))
            .foregroundStyle(PopoverPalette.brandText)
            if asked.contains(id) {
                Text("\(name) is looking now. You\u{2019}ll hear when it\u{2019}s done.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.successText)
            }
        }
    }

    /// Asks where a project is, once. The panel belongs to the app window, so nothing is lost.
    private func choose(_ project: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where is \(project) on this Mac?"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        CrewProjectPlaces().remember(project, at: url)
        placesChanged += 1
    }

    private func handOff(_ row: Row, folder: URL?) {
        problem = nil
        do {
            try CrewHandoff.start(row.finding, reviewer: name, folder: folder)
            CrewHandoffs().record(row.finding.id)
            handoffs = CrewHandoffs().load()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Arrow keys move through the list; K and D rule. Left out while a reason is being typed,
    /// so the letters go into the reason.
    private var keys: some View {
        Group {
            Button("") { move(1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { move(-1) }.keyboardShortcut(.upArrow, modifiers: [])
            if let row = current, row.finding.status == .open {
                Button("") { decide(row, .kept) }.keyboardShortcut("k", modifiers: [])
                Button("") { decide(row, .dismissed) }.keyboardShortcut("d", modifiers: [])
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Acting

    private func select(_ line: Int) {
        selected = line
        reason = ""
        problem = nil
    }

    private func move(_ step: Int) {
        let visible = visible
        guard let at = visible.firstIndex(where: { $0.line == current?.line }) else { return }
        let next = at + step
        guard visible.indices.contains(next) else { return }
        select(visible[next].line)
    }

    private func decide(_ row: Row, _ status: CrewFinding.Status) {
        guard !busy, row.finding.status != status else { return }
        let why = status == .dismissed && member.notebook != nil ? reason : nil
        // Where to go once this one leaves the list: the next finding down, else the one above.
        let visible = visible
        let at = visible.firstIndex { $0.line == row.line }
        busy = true
        problem = nil
        typing = false
        reason = ""
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            findings[row.line - 1].status = status
            if let at, !shows(rows[row.line - 1], filter) {
                let rest = visible.filter { $0.line != row.line }
                selected = rest.isEmpty ? nil : rest[min(at, rest.count - 1)].line
            }
        }
        Task {
            let problem = await team.mark(status, finding: row.finding.id, for: member.name, reason: why)
            busy = false
            reload()
            self.problem = problem
        }
    }

    // MARK: Words

    /// "Robocog---Mac" reads as "ROBOCOG · MAC", ".claude/mods/project-pulse" as "PROJECT PULSE".
    static func projectTitle(_ project: String) -> String {
        let last = project.split(separator: "/").last.map(String.init) ?? project
        return last.replacingOccurrences(of: "---", with: " \u{00B7} ").replacingOccurrences(of: "-", with: " ").uppercased()
    }

    private static func status(_ status: CrewFinding.Status) -> String {
        switch status {
        case .open: "open"
        case .kept: "to fix"
        case .fixed: "fixed"
        case .dismissed: "not a problem"
        }
    }

    private static func statusSentence(_ status: CrewFinding.Status, name: String) -> String {
        switch status {
        case .open: "Open, waiting for your ruling."
        case .kept: "Real, to fix. \(name) looks again on each review and marks it fixed."
        case .fixed: "Fixed. \(name) found it gone from the code."
        case .dismissed: "Not a problem. \(name) won\u{2019}t raise it again."
        }
    }

    /// "19 Nov", or "Thursday 19 November"; the date as written when it is not `yyyy-MM-dd`.
    static func day(_ text: String, long: Bool) -> String {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return text }
        return date.formatted(long ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.abbreviated))
    }
}

/// "Open crew.ts" for the file a finding names, in the source-code editor.
private struct CrewOpenButton: View {
    let file: URL

    var body: some View {
        Button {
            let workspace = NSWorkspace.shared
            if let editor = workspace.urlForApplication(toOpen: .sourceCode) ?? workspace.urlForApplication(toOpen: .plainText) {
                workspace.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
            } else {
                workspace.activateFileViewerSelecting([file])
            }
        } label: {
            HStack(spacing: 5) {
                Text("Open \(file.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                LineGlyph(data: HorizonGlyphs.openExternal, size: 11, lineWidth: 2)
            }
            .font(BrandFonts.sans(12.5, weight: .semibold))
            .foregroundStyle(PopoverPalette.brandText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(TeamFormat.homePath(file))
    }
}

/// Lays its children in a row, wrapping onto the next when the row is full.
private struct FlowRow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - Charter

/// The charter as a one-glance spec, in its own words: who the member is, the steps they follow,
/// and in the margin the settings Claude Code runs them with.
struct CrewCharterPage: View {
    let charter: CrewCharter
    let member: TeamMember
    let name: String
    /// LobsterOne's crew guard is in the charter's hooks.
    let guarded: Bool
    let open: (CrewFileKind) -> Void

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 0) {
                    if let lead = charter.lead {
                        DigestText.inline(lead)
                            .font(BrandFonts.sans(20, weight: .semibold))
                            .tracking(-0.2)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                    }
                    ForEach(Array(charter.blocks.enumerated()), id: \.offset) { index, block in
                        self.block(block, after: index > 0 ? charter.blocks[index - 1] : nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                rail.frame(width: 190, alignment: .leading)
            }
            .textSelection(.enabled)
            .padding(.horizontal, LanternPage.side)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func block(_ block: CrewCharter.Block, after previous: CrewCharter.Block?) -> some View {
        switch block {
        case .label(let text):
            label(text).padding(.top, 22).padding(.bottom, 4)
        case .step(let number, let title, let text, let items):
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(number)")
                        .font(BrandFonts.sans(15, weight: .heavy))
                        .foregroundStyle(PopoverPalette.brand)
                        .frame(width: 20, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        if let title {
                            Text(title).font(BrandFonts.sans(13.5, weight: .semibold))
                        }
                        if !text.isEmpty {
                            DigestText.inline(text).font(BrandFonts.sans(13.5)).fixedSize(horizontal: false, vertical: true)
                        }
                        if !items.isEmpty { list(items).padding(.top, 8) }
                    }
                }
                .padding(.vertical, 12)
            }
        case .bullets(let items):
            list(items).padding(.top, 8)
        case .paragraph(let item):
            if let term = item.term {
                HStack(alignment: .firstTextBaseline) {
                    label(term)
                    Spacer(minLength: 8)
                    if let kind = Self.file(named: term), kind != .charter, member.notebook != nil || kind == .ledger {
                        Button("Open the \(kind.title.lowercased()) \u{2192}") { open(kind) }
                            .buttonStyle(.plain)
                            .font(BrandFonts.sans(12.5, weight: .semibold))
                            .foregroundStyle(PopoverPalette.brandText)
                    }
                }
                .padding(.top, 22)
                .padding(.bottom, 6)
                prose(item.text)
            } else {
                prose(item.text).padding(.top, 8)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(BrandFonts.sans(11, weight: .bold))
            .tracking(0.9)
            .foregroundStyle(PopoverPalette.secondary)
    }

    private func prose(_ text: String) -> some View {
        DigestText.inline(text)
            .font(BrandFonts.sans(13.5))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Points with a short term each ("Secrets: keys…") as a grid of tiles; anything else as a list.
    @ViewBuilder
    private func list(_ items: [CrewCharter.Item]) -> some View {
        if items.count > 1, items.allSatisfy({ $0.term != nil }) {
            Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { start in
                    GridRow {
                        tile(items[start], number: start + 1)
                        if start + 1 < items.count { tile(items[start + 1], number: start + 2) } else { Color.clear }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\u{2022}").foregroundStyle(PopoverPalette.secondary)
                        if item.term == nil, item.text.hasPrefix("[") {
                            Text(item.text).font(BrandFonts.mono(11.5)).fixedSize(horizontal: false, vertical: true)
                        } else {
                            (item.term.map { Text("\($0): ").bold() } ?? Text("")) + DigestText.inline(item.text)
                        }
                    }
                    .font(BrandFonts.sans(13.5))
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func tile(_ item: CrewCharter.Item, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(String(format: "%02d", number))
                    .font(BrandFonts.mono(10, weight: .bold))
                    .foregroundStyle(PopoverPalette.brand)
                Text(item.term ?? "").font(BrandFonts.sans(13, weight: .semibold))
            }
            // The charter writes "Secrets: keys, tokens…"; on its own the point starts a sentence.
            DigestText.inline(item.text.prefix(1).uppercased() + item.text.dropFirst())
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LanternPalette.cardLine))
    }

    /// "Your notebook" and "Your ledger" lead to those files.
    private static func file(named term: String) -> CrewFileKind? {
        let lower = term.lowercased()
        if lower.contains("notebook") { return .notebook }
        if lower.contains("ledger") { return .ledger }
        return nil
    }

    // MARK: Rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 18) {
            railItem("Model") {
                Text(charter.fields["model"].map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Claude Code\u{2019}s choice")
            }
            railItem("Tools") {
                if charter.tools.isEmpty {
                    Text("Every tool")
                } else {
                    FlowRow(spacing: 4) {
                        ForEach(charter.tools, id: \.self) { tool in
                            Text(tool)
                                .font(BrandFonts.mono(11.5, weight: .medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
            }
            if guarded {
                railItem("Guard") {
                    (Text("Installed. ").foregroundStyle(PopoverPalette.successText).bold()
                        + Text("Keeps writes to \(name)\u{2019}s notebook and the shell to read-only git and ls. It guards against mistakes; it isn\u{2019}t a sandbox."))
                }
            } else if member.persona != nil {
                railItem("Guard") {
                    Text("Missing. \(name) can change your code.").foregroundStyle(PopoverPalette.criticalText)
                }
            }
            railItem("Memory") { Text(Self.memory(charter.fields["memory"])) }
            if let description = charter.fields["description"] {
                railItem("Summary") { Text(description) }
            }
        }
        .font(BrandFonts.sans(13))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func railItem<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            label(title)
            value().fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func memory(_ scope: String?) -> String {
        switch scope {
        case "user": "A notebook of its own, across every project"
        case "project": "A notebook kept in the project, shared with the repo"
        case "local": "A notebook kept in the project, on this Mac only"
        default: "None: nothing is kept between runs"
        }
    }
}

// MARK: - Notebook

/// The notebook as its notes: each one with what it is about and what it says.
struct CrewNotebookPage: View {
    let notebook: CrewNotebook
    let name: String
    /// Only a reviewer with a ledger has risks to accept.
    let hasLedger: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if notebook.pages.isEmpty, notebook.loose.isEmpty {
                    Text("Nothing in the notebook yet. \(name) writes here after a run.")
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                ForEach(notebook.pages) { card($0) }
                if !notebook.loose.isEmpty {
                    note(title: "In the index", type: nil, modified: nil, about: "Written straight into MEMORY.md.") {
                        DigestText(text: notebook.loose.map { "- " + $0 }.joined(separator: "\n"))
                    }
                }
                if hasLedger, !notebook.pages.contains(where: { $0.id == CrewRisks.fileName }) {
                    (Text("No accepted risks yet. ").bold().foregroundStyle(PopoverPalette.text)
                        + Text("When you rule a finding not a problem and say why, it\u{2019}s written here and \(name) stops raising it."))
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(LanternPalette.groundLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, LanternPage.side)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func card(_ page: CrewNotebook.Page) -> some View {
        note(title: page.title, type: page.type, modified: page.modified, about: page.description ?? page.hook) {
            if page.body.isEmpty {
                Text("This note isn\u{2019}t in the notebook folder.")
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(PopoverPalette.secondary)
            } else {
                DigestText(text: CrewFileView.readable(page.body))
            }
        }
    }

    private func note<Body: View>(title: String, type: String?, modified: Date?, about: String?,
                                  @ViewBuilder body: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(BrandFonts.sans(15.5, weight: .bold))
                    if let type {
                        Text(type.prefix(1).uppercased() + type.dropFirst())
                            .font(BrandFonts.sans(11, weight: .semibold))
                            .foregroundStyle(PopoverPalette.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1)
                            .background(LanternPalette.card, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(LanternPalette.cardLine))
                    }
                    Spacer(minLength: 8)
                    if let modified {
                        Text(modified.formatted(.dateTime.day().month(.abbreviated)))
                            .font(BrandFonts.sans(12))
                            .foregroundStyle(PopoverPalette.tertiary)
                    }
                }
                if let about {
                    DigestText.inline(about)
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LanternPalette.cardQuiet)
            Rectangle().fill(LanternPalette.cardLine).frame(height: 1)
            body()
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lanternGroup(12)
    }
}
