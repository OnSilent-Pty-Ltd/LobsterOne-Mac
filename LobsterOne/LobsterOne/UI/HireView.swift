import AppKit
import SwiftUI

/// Crew › Hire in three steps: meet someone in the scene and pick them from the town's line-up,
/// read their charter, then the first job to give them.
struct HireView: View {
    enum Step: Equatable { case pick, charter, done }

    /// Who is being hired: one of the ready roles, a member of the community library, or
    /// someone new under a name you give.
    enum Choice: Equatable {
        case role(CrewRole)
        case community(CommunityMember)
        case someoneNew
    }

    /// The sheets Hire opens: sharing the one just hired, or asking for an agent nobody has written.
    enum Sheet: String, Identifiable {
        case submit, request
        var id: Self { self }
    }

    let installer: CrewInstaller
    let onChange: () -> Void
    let close: () -> Void
    @State private var step: Step
    @State private var choice: Choice
    @State private var newName = ""
    @State private var newJob = ""
    @State private var model: CrewInstaller.Model = .opus
    @State private var failure: String?
    /// The first tile showing in the line-up, so the arrows know where to go from.
    @State private var leading: String?
    @State private var sheet: Sheet?
    /// Only verified members are ever in here.
    @ObservedObject private var library = CommunityCatalog.shared
    @FocusState private var nameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(installer: CrewInstaller = CrewInstaller(), step: Step = .pick, choice: Choice? = nil,
         onChange: @escaping () -> Void, close: @escaping () -> Void) {
        self.installer = installer
        self.onChange = onChange
        self.close = close
        self._step = State(initialValue: step)
        // Start on the first person not yet on the crew.
        let firstFree = CrewRole.ready.first { !CrewInstaller.isOurs(installer.charterURL(for: $0)) }
        self._choice = State(initialValue: choice ?? firstFree.map(Choice.role) ?? .someoneNew)
    }

    /// The role as it would be hired; nil while "someone new" has no name or job yet.
    private var role: CrewRole? {
        switch choice {
        case .role(let role): role
        case .community(let member): member.role
        case .someoneNew: CrewRole.custom(name: newName, job: newJob)
        }
    }

    var body: some View {
        Group {
            switch step {
            case .pick:
                pick.lanternActionBar(pickNote) { pickActions }
            case .charter:
                charter.lanternActionBar("Nothing is hired until you press Hire.") {
                    LanternButton(title: "Back") { go(.pick) }
                        .keyboardShortcut(.cancelAction)
                    if let role {
                        LanternButton(title: "Hire \(role.name)", cta: true, action: hire)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            case .done:
                done.lanternActionBar("Give them a first job in Claude Code, or from Crew's calendar.") {
                    LanternButton(title: "Hire another", action: hireAnother)
                    LanternButton(title: "Back to Today", cta: true, action: close)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LanternPalette.canvas)
        .foregroundStyle(LanternPalette.text)
        .font(BrandFonts.sans(14))
        .sheet(item: $sheet) { which in
            switch which {
            case .submit:
                if let role {
                    CommunitySubmitView(agent: role.id, charterURL: installer.charterURL(for: role)) { sheet = nil }
                        .frame(width: 640, height: 680)
                }
            case .request:
                CommunityRequestView { sheet = nil }
            }
        }
    }

    /// Step one's call to action: hire whoever stands in the scene, unless they already work here.
    @ViewBuilder
    private var pickActions: some View {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch choice {
        case .someoneNew:
            LanternButton(title: name.isEmpty ? "Hire them" : "Hire \(name)", cta: true, action: proceed)
                .keyboardShortcut(.defaultAction)
        default:
            if let role, !isHired(role) {
                LanternButton(title: "Hire \(role.name)", cta: true, action: proceed)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var pickNote: String {
        if case .someoneNew = choice { return "Name them and write the job; the charter comes next." }
        if let role, isHired(role) { return "\(role.name) is already on your crew. Pick someone else from the row." }
        return "Next you read the charter. Nothing is hired until you say so."
    }

    private func isHired(_ role: CrewRole) -> Bool {
        CrewInstaller.isOurs(installer.charterURL(for: role))
    }

    private static let newID = "someone-new"

    // MARK: - Step 1

    /// The one picked stands in the scene; the whole town waits in one row beneath.
    private var pick: some View {
        // Those already on the crew go to the end of the row, whichever group they came from.
        let hired = CrewRole.ready.filter(isHired)
        let open = CrewRole.ready.filter { !hired.contains($0) }
        let ids = (open + hired).map(\.id) + [Self.newID]
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    pickScene
                        .id(sceneKey)
                        .transition(.opacity)
                }
                .background(LanternPalette.ground)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        LanternSectionHeader(title: hired.isEmpty ? "Who's first?" : "Who's next?")
                        pager(ids)
                    }
                    .padding(.horizontal, LanternPage.side)
                    lineup(open: open, hired: hired, ids: ids)
                        .padding(.top, 6)
                    if library.isStale {
                        Text("The community library can\u{2019}t be reached right now.")
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .padding(.horizontal, LanternPage.side)
                            .padding(.top, 14)
                    } else if !library.members.isEmpty {
                        community
                            .padding(.top, 14)
                    }
                    about
                        .padding(.horizontal, LanternPage.side)
                        .padding(.top, 12)
                    requestLine
                        .padding(.horizontal, LanternPage.side)
                        .padding(.top, 14)
                    teams
                        .padding(.horizontal, LanternPage.side)
                        .padding(.top, 14)
                }
                .padding(.top, 20)
                .padding(.bottom, LanternPage.bottom)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .task { await library.refresh(ifOlderThan: 600) }
        // A complaint about the fields goes away as soon as they are being filled in.
        .onChange(of: newName) { failure = nil }
        .onChange(of: newJob) { failure = nil }
    }

    /// Changes only with the person, so typing a new name does not replay the crossfade.
    private var sceneKey: String {
        switch choice {
        case .role(let role): role.id
        case .community(let member): "community:" + member.id
        case .someoneNew: Self.newID
        }
    }

    @ViewBuilder
    private var pickScene: some View {
        switch choice {
        case .role(let role):
            roleScene(role)
        case .community(let member):
            roleScene(member.role)
        case .someoneNew:
            newScene
        }
    }

    @ViewBuilder
    private func roleScene(_ role: CrewRole) -> some View {
        let accent = HireHeadline.accent(quote: role.quote, townJob: role.townJob)
        LanternScene(top: role.name + ".", accent: accent.text) {
            HireArch(face: role.face, name: role.name, width: 120, height: 156)
        } actions: {
            if isHired(role) { HireOnCrew() }
        }
    }

    @ViewBuilder
    private var newScene: some View {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        LanternScene(top: name.isEmpty ? "Someone new." : name + ".",
                     accent: role == nil ? "You write the job." : "New in town.") {
            HireArch(face: "newcomer", name: "Someone new", width: 120, height: 156)
        } actions: {
            EmptyView()
        }
    }

    /// The library's members in a row of their own, after the town's.
    private var community: some View {
        VStack(alignment: .leading, spacing: 6) {
            LanternSectionHeader(title: "From the community")
                .padding(.horizontal, LanternPage.side)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(library.members) { member in
                        let role = member.role
                        HireTile(face: role.face, name: role.name, job: role.title,
                                 selected: choice == .community(member), hired: isHired(role)) {
                            select(.community(member))
                        }
                    }
                }
            }
            .contentMargins(.horizontal, LanternPage.side, for: .scrollContent)
        }
    }

    /// For the one nobody has written yet.
    private var requestLine: some View {
        HStack(spacing: 8) {
            Text("Can\u{2019}t find the one you need?")
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
            Button { sheet = .request } label: {
                Text("Request it \u{2192}")
                    .font(BrandFonts.sans(12.5, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens a short form to ask for an agent")
            Spacer(minLength: 0)
        }
    }

    /// Everyone in one row: those free to hire, then the crew, then a blank arch for your own.
    private func lineup(open: [CrewRole], hired: [CrewRole], ids: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(open + hired) { role in
                    HireTile(face: role.face, name: role.name, job: role.title,
                             selected: choice == .role(role), hired: hired.contains(role)) {
                        select(.role(role))
                    }
                    .id(role.id)
                }
                HireTile(face: nil, name: "Someone new", job: "Write your own", selected: choice == .someoneNew, empty: true) {
                    select(.someoneNew)
                    nameFocused = true
                }
                .id(Self.newID)
            }
            .scrollTargetLayout()
        }
        // Tiles' edges line up with the card below, at the page margin.
        .contentMargins(.horizontal, LanternPage.side, for: .scrollContent)
        .scrollPosition(id: $leading, anchor: .leading)
        // Someone opened from elsewhere may stand far along the row; bring them into view,
        // with a neighbour or two before them so the row still reads as a row.
        .onAppear {
            if leading == nil, let at = ids.firstIndex(of: sceneKey), at > 3 { leading = ids[at - 2] }
        }
    }

    /// Arrows that page the row, for a mouse wheel that only scrolls up and down.
    private func pager(_ ids: [String]) -> some View {
        let at = leading.flatMap { ids.firstIndex(of: $0) } ?? 0
        let page = 4
        return HStack(spacing: 4) {
            pagerButton(left: true, enabled: at > 0) { move(ids, to: max(0, at - page)) }
            pagerButton(left: false, enabled: at < ids.count - 5) { move(ids, to: min(ids.count - 1, at + page)) }
        }
    }

    private func pagerButton(left: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LineGlyph(data: HorizonGlyphs.chevronDown, size: 14, lineWidth: 2.2)
                .rotationEffect(.degrees(left ? 90 : -90))
                .frame(width: 26, height: 26)
                .background(LanternPalette.ground, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(left ? "Earlier in the row" : "Further along the row")
    }

    private func move(_ ids: [String], to index: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { leading = ids[index] }
    }

    private func select(_ next: Choice) {
        failure = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { choice = next }
    }

    /// What the one picked does, and what to say to try them; or the fields for your own.
    @ViewBuilder
    private var about: some View {
        switch choice {
        case .role(let role):
            roleAbout(role, byline: nil)
        case .community(let member):
            roleAbout(member.role, byline: member.byline)
        case .someoneNew:
            newAbout
        }
    }

    @ViewBuilder
    private func roleAbout(_ role: CrewRole, byline: String?) -> some View {
        let quoteInScene = HireHeadline.accent(quote: role.quote, townJob: role.townJob).isQuote
        VStack(alignment: .leading, spacing: 0) {
            // The scene says one of the two; the card says the other.
            if quoteInScene {
                Text(role.townJob.uppercased())
                    .font(BrandFonts.sans(11, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(PopoverPalette.brandText)
            } else {
                Text("\u{201C}\(role.quote)\u{201D}")
                    .font(BrandFonts.sans(14, weight: .medium))
                    .foregroundStyle(PopoverPalette.brandText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(role.does)
                .font(BrandFonts.sans(14.5, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Text("\(role.works) \(role.touches)")
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            HStack(spacing: 10) {
                Text(isHired(role) ? "Ask" : "Try first")
                    .font(BrandFonts.sans(12, weight: .semibold))
                    .foregroundStyle(LanternPalette.secondary)
                HireFirstJob(text: role.firstJob)
            }
            .padding(.top, 12)
            if let byline {
                Text("From the community library, \(byline). It runs under the same guard and house rules as the crew.")
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if let failure { failureText(failure).padding(.top, 10) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
    }

    private var newAbout: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Their name", text: $newName, size: 17, weight: .bold, lines: 1)
                .focused($nameFocused)
                .accessibilityLabel("Name")
            field("What should they do? For example: checks database migrations before they run.",
                  text: $newJob, size: 13.5, weight: .regular, lines: 2)
                .accessibilityLabel("Job")
            Text("Like the rest of the crew, they read your project and write only in their own notebook.")
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            if let failure { failureText(failure) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
    }

    /// Where agents shared across a team will appear, for those on LobsterOne for Teams.
    private var teams: some View {
        HStack(spacing: 8) {
            LineGlyph(data: HorizonGlyphs.people, size: 15, lineWidth: 1.8)
                .foregroundStyle(LanternPalette.secondary)
            Text("With LobsterOne for Teams, agents your teammates share show up here.")
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            Spacer(minLength: 8)
            Button {
                if let url = URL(string: Constants.teamsURL) { NSWorkspace.shared.open(url) }
            } label: {
                Text("For Teams \u{2192}")
                    .font(BrandFonts.sans(12.5, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the LobsterOne for Teams page in your browser")
        }
    }

    private func field(_ prompt: String, text: Binding<String>, size: CGFloat, weight: Font.Weight, lines: Int) -> some View {
        TextField(prompt, text: text, axis: lines > 1 ? .vertical : .horizontal)
            .lineLimit(lines > 1 ? lines...lines : 1...1)
            .textFieldStyle(.plain)
            .font(BrandFonts.sans(size, weight: weight))
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LanternPalette.cardLine))
    }

    private func failureText(_ text: String) -> some View {
        Text(text)
            .font(BrandFonts.sans(12.5))
            .foregroundStyle(PopoverPalette.criticalText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// On to the charter, once there is someone to write it for under a free name.
    private func proceed() {
        guard let role else {
            failure = "Give them a name and a job first."
            nameFocused = newName.trimmingCharacters(in: .whitespaces).isEmpty
            return
        }
        if installer.isNameTaken(role) {
            failure = CrewInstaller.Failure.nameTaken(role.id).errorDescription
            return
        }
        go(.charter)
    }

    // MARK: - Step 2

    @ViewBuilder
    private var charter: some View {
        if let role {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    LanternPageTitle(title: "\(role.name)'s charter",
                                     about: "The whole of \(role.pronoun.object): one file on your Mac. Edit it any time.")
                        .frame(maxWidth: .infinity, alignment: .leading)

                }
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        Text(installer.charter(for: role, model: model))
                            .font(BrandFonts.mono(11))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .lanternGroup()
                    charterSide(role)
                        .frame(width: 196, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.top, LanternPage.top)
            .padding(.bottom, LanternPage.bottom)
        }
    }

    private func charterSide(_ role: CrewRole) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HireArch(face: role.face, name: role.name, width: 72, height: 90)
                .padding(.top, 4)
            Text(role.name)
                .font(BrandFonts.sans(20, weight: .bold))
                .tracking(-0.03 * 20)
                .padding(.top, 12)
            Text(role.title)
                .font(BrandFonts.sans(13))
                .foregroundStyle(LanternPalette.secondary)
            if case .community(let member) = choice {
                Text(member.byline)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.brandText)
                    .padding(.top, 2)
            }
            Text("Thinks with")
                .font(BrandFonts.sans(12, weight: .semibold))
                .foregroundStyle(LanternPalette.secondary)
                .padding(.top, 20)
            Picker("Thinks with", selection: $model) {
                ForEach(CrewInstaller.Model.allCases) { Text($0.label.prefix(1).uppercased() + $0.label.dropFirst()).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .padding(.top, 4)
            Text("Runs on your Claude plan.")
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .padding(.top, 6)
            Spacer(minLength: 16)
            Text("Saved to \(TeamFormat.homePath(installer.charterURL(for: role))). The rule near the top stops \(role.pronoun.object) writing anywhere but \(role.pronoun.possessive) notebook. Nothing is uploaded.")
                .font(BrandFonts.sans(12))
                .foregroundStyle(LanternPalette.secondary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
            if let failure { failureText(failure).padding(.top, 8) }
        }
    }

    // MARK: - Step 3

    @ViewBuilder
    private var done: some View {
        if let role {
            let they = role.pronoun.subject.prefix(1).uppercased() + role.pronoun.subject.dropFirst()
            let plural = role.pronoun == .they
            VStack(alignment: .leading, spacing: 0) {
                LanternScene(top: role.name, accent: "is on the crew.") {
                    HireArch(face: role.face, name: role.name, width: 120, height: 156)
                        .overlay(alignment: .topTrailing) {
                            LineGlyph(data: HorizonGlyphs.check, size: 16, lineWidth: 2.6)
                                .foregroundStyle(PopoverPalette.successText)
                                .frame(width: 32, height: 32)
                                .background(PopoverPalette.successBackground, in: Circle())
                                .overlay(Circle().strokeBorder(LanternPalette.ground, lineWidth: 3))
                                .offset(x: 8, y: 14)
                                .accessibilityHidden(true)
                        }
                } actions: {
                    EmptyView()
                }

                VStack(alignment: .leading, spacing: 12) {
                    LanternSectionHeader(title: "First job")
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(they) \(plural ? "start" : "starts") with an empty notebook and \(plural ? "fill" : "fills") it as \(role.pronoun.subject) \(plural ? "work" : "works"). Say this in Claude Code:")
                            .font(BrandFonts.sans(13.5))
                            .fixedSize(horizontal: false, vertical: true)
                        HireFirstJob(text: role.firstJob)
                        Text("Claude Code picks up new crew in sessions you start from now on.")
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lanternGroup()
                    if choice == .someoneNew { share(role) }
                }
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 22)
                .padding(.bottom, LanternPage.bottom)
            }
        }
    }

    /// Someone you wrote could help others too. Offered, never sent: the sheet shows what would go.
    private func share(_ role: CrewRole) -> some View {
        HStack(alignment: .center, spacing: 14) {
            GarrySprite(walking: false, scale: 0.6)
            VStack(alignment: .leading, spacing: 3) {
                Text("Share \(role.name) with everyone?")
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                Text("Send them to the community library. Someone reads them first, and nothing is sent until you press Submit.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LanternButton(title: "Submit to the library\u{2026}") { sheet = .submit }
                .background(LanternPalette.actions, in: Capsule())
                .fixedSize()
        }
        .padding(14)
        .lanternGroup()
    }

    private func hireAnother() {
        newName = ""
        newJob = ""
        choice = CrewRole.ready.first { !isHired($0) }.map(Choice.role) ?? .someoneNew
        leading = nil
        go(.pick)
    }

    private func go(_ next: Step) {
        failure = nil
        step = next
    }

    private func hire() {
        guard let role else { return }
        do {
            try installer.hire(role, model: model)
            onChange()
            go(.done)
        } catch {
            failure = error.localizedDescription
        }
    }
}
