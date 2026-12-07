import AppKit
import SwiftUI

/// The community library's screens: sharing one of your agents, asking for one nobody has
/// written yet, and taking a newer version of one you hired. Nothing leaves the Mac until a
/// button that says so is pressed.

extension CommunityStanding {
    /// The short word on a closed crew row, when there is one worth a glance.
    var pill: (text: String, tone: TeamPill.Tone)? {
        switch self {
        case .changesRequested: ("Changes asked", .warning)
        case .updateAvailable: ("Update available", .brand)
        case .gone: ("Left the library", .warning)
        default: nil
        }
    }
}

// MARK: - Submit

/// "Submit to the library": exactly what will be sent, each field editable and checked as it is
/// typed. Used as a page in the app window and as a sheet after hiring someone new.
struct CommunitySubmitView: View {
    let agent: String
    let charterURL: URL
    let close: () -> Void
    @ObservedObject private var submissions = CommunitySubmissions.shared
    @ObservedObject private var library = CommunityCatalog.shared
    @State private var draft: CommunityDraft
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?
    /// The field the API turned down, with its words.
    @State private var refused: (field: CommunityDraft.Field, text: String)?
    private let readable: Bool

    init(agent: String, charterURL: URL, close: @escaping () -> Void) {
        self.agent = agent
        self.charterURL = charterURL
        self.close = close
        let text = (try? Data(contentsOf: charterURL)).flatMap { String(data: $0, encoding: .utf8) }
        readable = text != nil
        _draft = State(initialValue: CommunityDraft.from(charter: text ?? "", agent: agent))
    }

    /// The submission this one follows: changes asked for, or a listed member to update.
    private var latest: AgentSubmission? { submissions.latest(for: agent) }
    private var resubmitting: String? { latest?.status == AgentSubmission.changesRequested ? latest?.id : nil }
    private var replaces: String? { latest?.status == AgentSubmission.accepted ? latest?.memberId : nil }
    private var waiting: Bool { latest?.status == AgentSubmission.pending }

    /// Other library members' ids and names, which a new name may not take.
    private var taken: Set<String> {
        Set(library.members.filter { $0.id != replaces }.flatMap { [$0.id, CrewRole.slug($0.name)] })
    }

    private var problems: [CommunityDraft.Field: String] {
        var current = draft
        current.replaces = replaces
        return current.problems(taken: taken)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if sent { thanks } else { form }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PopoverPalette.background)
        .foregroundStyle(LanternPalette.text)
        .font(BrandFonts.sans(14))
        .onChange(of: draft) { refused = nil; failure = nil }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LanternPageTitle(title: replaces == nil ? "Share \(draft.cleanName.isEmpty ? "your agent" : draft.cleanName)" : "Update \(draft.cleanName)",
                                     about: "Goes to the LobsterOne library. Someone reads it before anyone can hire it. Nothing is sent until you press Submit.")
                    if let note = latest?.reviewerNote, resubmitting != nil {
                        callout("The reviewer asked: \(note)", tone: .brand)
                    } else if waiting {
                        callout("\(latest?.name ?? "This agent") is already waiting for review. You'll hear back on its row.", tone: .brand)
                    }
                    if !readable {
                        callout("LobsterOne couldn't read \(TeamFormat.homePath(charterURL)).", tone: .critical)
                    }
                    fields
                }
                .padding(.horizontal, LanternPage.side)
                .padding(.top, LanternPage.top)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            footer
                .padding(.horizontal, LanternPage.side)
                .padding(.vertical, 14)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            labelled("Name", .name) {
                textField("Their name", text: $draft.name)
            }
            labelled("Job", .job, hint: "One line. Shown as what they do.") {
                textField("For example: checks database migrations before they run.", text: $draft.job)
            }
            labelled("Instructions", .instructions,
                     hint: "LobsterOne adds the guard and the house rules to every charter, so they're left out here.",
                     count: "\(CommunityRules.length(draft.cleanInstructions)) / 8000") {
                TextEditor(text: $draft.instructions)
                    .font(BrandFonts.mono(11.5))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 220)
                    .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LanternPalette.cardLine))
                    .accessibilityLabel("Instructions")
            }
            labelled("Tools", .tools, hint: "Read, Grep and Glob read files. Bash runs only read-only git and ls, under the guard.") {
                HStack(spacing: 6) {
                    ForEach(CommunityRules.allowedTools, id: \.self) { tool in toolChip(tool) }
                }
            }
            labelled("Credit", .credit, hint: "Leave it blank to stay anonymous: \u{201C}by a LobsterOne user\u{201D}.") {
                textField("Your name, as it should appear", text: $draft.credit)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $draft.licence) {
                    Text("I wrote this and share it under the Apache 2.0 licence.")
                        .font(BrandFonts.sans(13))
                }
                .toggleStyle(.checkbox)
                problem(.licence, quietUntilTouched: true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let failure {
                Text(failure)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.criticalText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            LanternActions {
                LanternButton(title: "Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                LanternButton(title: sending ? "Sending" : "Submit", primary: true, busy: sending, action: submit)
                    .disabled(!problems.isEmpty || sending || waiting || !readable)
                    .opacity(!problems.isEmpty || waiting || !readable ? 0.45 : 1)
            }
            .fixedSize()
        }
    }

    /// Garry takes it to the harbour office.
    private var thanks: some View {
        VStack(alignment: .leading, spacing: 0) {
            LanternScene(top: "Sent.", accent: "Over to the library.") {
                GarrySprite(walking: true, scale: 1.4)
            } actions: {
                LanternActions {
                    LanternButton(title: "Done", primary: true, action: close)
                        .keyboardShortcut(.defaultAction)
                }
            }
            Text("Someone reads \(draft.cleanName) and answers. You'll see it on \(draft.cleanName)\u{2019}s row in Crew and in your notifications.")
                .font(BrandFonts.sans(13.5))
                .foregroundStyle(LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 20)
        }
    }

    // MARK: Pieces

    private func labelled<Content: View>(_ title: String, _ field: CommunityDraft.Field, hint: String? = nil, count: String? = nil,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(BrandFonts.sans(13, weight: .semibold))
                Spacer()
                if let count {
                    Text(count)
                        .font(BrandFonts.sans(11.5))
                        .monospacedDigit()
                        .foregroundStyle(problems[field] == nil ? PopoverPalette.tertiary : PopoverPalette.criticalText)
                }
            }
            content()
            if let hint {
                Text(hint)
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            problem(field)
        }
    }

    @ViewBuilder
    private func problem(_ field: CommunityDraft.Field, quietUntilTouched: Bool = false) -> some View {
        if let refused, refused.field == field {
            problemText(refused.text)
        } else if let text = problems[field], !(quietUntilTouched && field == .licence && problems.count > 1) {
            problemText(text)
        }
    }

    private func problemText(_ text: String) -> some View {
        Text(text)
            .font(BrandFonts.sans(12))
            .foregroundStyle(PopoverPalette.criticalText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func textField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .font(BrandFonts.sans(14))
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LanternPalette.cardLine))
    }

    private func toolChip(_ tool: String) -> some View {
        let on = draft.tools.contains(tool)
        return Button {
            if on { draft.tools.removeAll { $0 == tool } } else { draft.tools = CommunityRules.allowedTools.filter { draft.tools.contains($0) || $0 == tool } }
        } label: {
            HStack(spacing: 5) {
                if on { LineGlyph(data: HorizonGlyphs.check, size: 11, lineWidth: 2.2) }
                Text(tool)
            }
            .font(BrandFonts.mono(12, weight: .medium))
            .foregroundStyle(on ? LanternPalette.onInk : LanternPalette.text)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(on ? LanternPalette.ink : LanternPalette.cardQuiet, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Color.clear : LanternPalette.cardLine))
            .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .accessibilityLabel(tool)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func callout(_ text: String, tone: TeamPill.Tone) -> some View {
        Text(text)
            .font(BrandFonts.sans(13))
            .foregroundStyle(tone == .critical ? PopoverPalette.criticalText : PopoverPalette.brandText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone == .critical ? PopoverPalette.criticalBackground : PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
    }

    private func submit() {
        guard problems.isEmpty, !sending else { return }
        var outgoing = draft
        outgoing.replaces = replaces
        sending = true
        failure = nil
        Task {
            defer { sending = false }
            do {
                try await submissions.submit(outgoing, agent: agent, resubmitting: resubmitting)
                sent = true
            } catch let error as CommunityAPIError {
                if let name = error.field, let field = CommunityDraft.Field(rawValue: name) {
                    refused = (field, error.localizedDescription)
                } else {
                    failure = error.localizedDescription
                }
            } catch {
                failure = "Couldn\u{2019}t reach LobsterOne. Check your connection and try again."
            }
        }
    }
}

// MARK: - Request

/// "Can't find the one you need? Request it": one line of text, sent only on Send.
struct CommunityRequestView: View {
    let close: () -> Void
    @State private var text = ""
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                GarrySprite(walking: sending, scale: 0.8)
                VStack(alignment: .leading, spacing: 4) {
                    Text(sent ? "Noted." : "Request an agent")
                        .font(BrandFonts.sans(22, weight: .heavy))
                        .tracking(-0.03 * 22)
                    Text(sent ? "It's on the list. You'll hear in your notifications if it's planned or done."
                              : "Say what you'd like them to do. We read every request.")
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(LanternPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !sent {
                TextField("I'd like an agent that\u{2026}", text: $text, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.plain)
                    .font(BrandFonts.sans(14))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LanternPalette.cardLine))
                    .onChange(of: text) { failure = nil }
                HStack(alignment: .firstTextBaseline) {
                    Text(failure ?? (text.isEmpty ? " " : CommunityRequest.problem(text) ?? " "))
                        .font(BrandFonts.sans(12))
                        .foregroundStyle(PopoverPalette.criticalText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("\(CommunityRules.length(text.trimmingCharacters(in: .whitespacesAndNewlines))) / 500")
                        .font(BrandFonts.sans(11.5))
                        .monospacedDigit()
                        .foregroundStyle(PopoverPalette.tertiary)
                }
            }
            HStack {
                Spacer()
                LanternActions {
                    if sent {
                        LanternButton(title: "Done", primary: true, action: close)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        LanternButton(title: "Cancel", action: close)
                            .keyboardShortcut(.cancelAction)
                        LanternButton(title: sending ? "Sending" : "Send", primary: true, busy: sending, action: send)
                            .disabled(CommunityRequest.problem(text) != nil || sending)
                            .opacity(CommunityRequest.problem(text) != nil ? 0.45 : 1)
                    }
                }
                .fixedSize()
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(PopoverPalette.background)
        .foregroundStyle(LanternPalette.text)
    }

    private func send() {
        guard CommunityRequest.problem(text) == nil, !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await CommunitySubmissions.shared.request(text)
                sent = true
            } catch let error as CommunityAPIError {
                failure = error.status == 409 ? "You have 5 requests open already. Wait for one to be answered." : error.localizedDescription
            } catch {
                failure = "Couldn\u{2019}t reach LobsterOne. Check your connection and try again."
            }
        }
    }
}

// MARK: - Update

/// A newer version of a library member you hired: the new charter and what changes, applied only
/// when the person says so. A member gone from the library is said plainly and left alone.
struct CommunityUpdateView: View {
    let member: TeamMember
    let installer: CrewInstaller
    let onChange: () -> Void
    let close: () -> Void
    @ObservedObject private var library = CommunityCatalog.shared
    @State private var showWhole = false
    @State private var failure: String?

    init(member: TeamMember, installer: CrewInstaller = CrewInstaller(), onChange: @escaping () -> Void, close: @escaping () -> Void) {
        self.member = member
        self.installer = installer
        self.onChange = onChange
        self.close = close
    }

    private var listed: CommunityMember? { member.persona?.community.flatMap(library.member) }
    private var model: CrewInstaller.Model { member.model.flatMap(CrewInstaller.Model.init(rawValue:)) ?? .opus }
    private var current: String { (try? String(contentsOf: member.charterURL, encoding: .utf8)) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    CrewFace(face: member.persona?.face, name: member.displayName, size: 44)
                    LanternPageTitle(title: listed.map { "\(member.displayName), version \($0.agentVersion)" } ?? member.displayName,
                                     about: library.isStale
                                        ? "The community library can\u{2019}t be reached right now. Your copy stays as it is, and keeps working."
                                        : listed == nil
                                        ? "No longer in the library. Your copy stays as it is, and keeps working."
                                        : "Here's what changes in \(member.displayName)\u{2019}s charter. Your file changes only when you press Update.")
                }
                if let listed {
                    let next = installer.charter(for: listed.role, model: model)
                    let lines = LineDiff.lines(old: current, new: next)
                    let counts = LineDiff.counts(lines)
                    HStack(spacing: 10) {
                        Text("+\(counts.added)").foregroundStyle(PopoverPalette.successText)
                        Text("\u{2212}\(counts.removed)").foregroundStyle(PopoverPalette.criticalText)
                        Text(listed.byline).foregroundStyle(LanternPalette.secondary)
                        Spacer()
                        Toggle("Show the whole new charter", isOn: $showWhole)
                            .toggleStyle(.checkbox)
                            .font(BrandFonts.sans(12.5))
                    }
                    .font(BrandFonts.sans(12.5, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if showWhole {
                                Text(next)
                                    .font(BrandFonts.mono(11))
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            } else {
                                ForEach(Array(LineDiff.collapsed(lines).enumerated()), id: \.offset) { _, line in diffRow(line) }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: .infinity)
                    .lanternGroup()
                }
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.top, LanternPage.top)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            HStack(spacing: 10) {
                if let failure {
                    Text(failure)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.criticalText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                LanternActions {
                    if let listed {
                        LanternButton(title: "Not now", action: close)
                            .keyboardShortcut(.cancelAction)
                        LanternButton(title: "Update \(listed.role.name)", primary: true) { apply(listed) }
                    } else {
                        LanternButton(title: "Done", primary: true, action: close)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    @ViewBuilder
    private func diffRow(_ line: LineDiff.Line) -> some View {
        switch line.kind {
        case .gap:
            Text("\u{22EF}")
                .font(BrandFonts.mono(11))
                .foregroundStyle(PopoverPalette.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
                .accessibilityHidden(true)
        case .same, .added, .removed:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(line.kind == .added ? "+" : line.kind == .removed ? "\u{2212}" : " ")
                    .frame(width: 10)
                    .accessibilityLabel(line.kind == .added ? "Added" : line.kind == .removed ? "Removed" : "")
                Text(line.text.isEmpty ? " " : line.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .font(BrandFonts.mono(11))
            .foregroundStyle(line.kind == .added ? PopoverPalette.successText
                             : line.kind == .removed ? PopoverPalette.criticalText : PopoverPalette.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(line.kind == .added ? PopoverPalette.successBackground
                        : line.kind == .removed ? PopoverPalette.criticalBackground : Color.clear)
        }
    }

    /// The update writes `charterURL(for:)`; it must be the very file the diff was read from.
    private func writesTheFileShown(_ listed: CommunityMember) -> Bool {
        installer.charterURL(for: listed.role).standardizedFileURL.resolvingSymlinksInPath()
            == member.charterURL.standardizedFileURL.resolvingSymlinksInPath()
    }

    private func apply(_ listed: CommunityMember) {
        guard writesTheFileShown(listed) else {
            failure = "This update would write a different file from \(TeamFormat.homePath(member.charterURL)), so it was not applied."
            return
        }
        do {
            try installer.hire(listed.role, model: model)
            onChange()
            close()
        } catch {
            failure = error.localizedDescription
        }
    }
}
