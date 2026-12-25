import AppKit
import SwiftUI

// MARK: - Pieces the pages share

/// A card of rows. Put an `AwakeDivider` between them.
struct AwakeRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .lanternGroup()
    }
}

struct AwakeDivider: View {
    var body: some View {
        Rectangle().fill(PopoverPalette.divider).frame(height: 1)
    }
}

/// One setting: a symbol, a name, a line about it, and its control.
struct AwakeSettingRow<Control: View>: View {
    let symbol: String
    let title: String
    let caption: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            DiskTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DiskFont.sans(14, weight: .medium))
                if !caption.isEmpty {
                    Text(caption).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .frame(height: 66)
    }
}

struct AwakeSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(PopoverPalette.brand)
    }
}

struct AwakeMenu<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let choices: [Value]
    let name: (Value) -> String

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(choices, id: \.self) { Text(name($0)).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
    }
}

/// A page's header with its drawing beside it. Every drawing sits in the same frame, so the
/// title is at the same height on every page.
struct AwakeHeader: View {
    let title: String
    let about: String
    let art: AwakeArt.Kind

    static let frame = CGSize(width: 124, height: 88)

    var body: some View {
        // Top-aligned, so the title sits at the same height as on pages without a drawing.
        HStack(alignment: .top, spacing: 16) {
            DiskPaneHeader(title: title, about: about) { EmptyView() }
            AwakeArt(kind: art, width: min(Self.frame.width, Self.frame.height * AwakeArt.aspect(art)))
                .frame(width: Self.frame.width, height: Self.frame.height, alignment: .trailing)
        }
    }
}

// MARK: - Sessions

/// Every agent session on this Mac, what it is doing, and whether the Mac is waiting for it.
struct AwakeSessionsPane: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        let sessions = model.sessions.sorted { Self.order($0) < Self.order($1) }
        VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: "Sessions", about: "What each agent is doing right now.") { EmptyView() }
            if sessions.isEmpty, model.others.isEmpty {
                DiskEmpty(title: "Nobody is working",
                          text: "A session shows up here when Claude Code or Codex starts a turn.") {
                    AwakeArt(kind: .chair, width: 130)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !sessions.isEmpty {
                            AwakeRows {
                                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                                    if index > 0 { AwakeDivider() }
                                    row(session)
                                }
                            }
                        }
                        if !model.others.isEmpty {
                            DiskSectionTitle(text: "Also keeping it awake")
                                .padding(.top, sessions.isEmpty ? 0 : 12)
                            AwakeRows {
                                ForEach(Array(model.others.enumerated()), id: \.element.id) { index, other in
                                    if index > 0 { AwakeDivider() }
                                    row(other)
                                }
                            }
                            Text("LobsterOne leaves these alone. Your Mac sleeps once they let go too.")
                                .font(DiskFont.sans(12.5))
                                .foregroundStyle(PopoverPalette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private static func order(_ session: AwakeSession) -> Int {
        switch session.state {
        case .working: 0
        case .waiting: 1
        case .finished: 2
        case .ended: 3
        }
    }

    private func row(_ session: AwakeSession) -> some View {
        let quiet = session.state == .finished || session.state == .ended
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.project).font(DiskFont.sans(13.5, weight: .medium)).lineLimit(1)
                Text(detail(session))
                    .font(DiskFont.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            chip(session)
            // In a stack of its own: a row with no action must keep the column.
            HStack(spacing: 0) {
                if session.state == .working || session.state == .waiting {
                    DiskLink(title: session.ignored ? "Wait" : "Don\u{2019}t wait") { toggle(session) }
                        .help(session.ignored ? "Keep the Mac awake for this session again" : "Let the Mac sleep without waiting for this session")
                }
            }
            .frame(width: 78, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
        .opacity(quiet || session.ignored ? 0.6 : 1)
    }

    private func row(_ other: AwakeOther) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(other.name).font(DiskFont.sans(13.5, weight: .medium)).lineLimit(1)
                Text("\(other.reason) \u{00B7} since \(AwakeFormat.clock(other.since))")
                    .font(DiskFont.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DiskChip(text: "Not LobsterOne", tone: .plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
    }

    private func detail(_ session: AwakeSession) -> String {
        var parts = [session.tool.name, session.doing]
        if session.state == .working, let last = session.lastToken {
            parts.append("last token \(AwakeFormat.ago(last, now: model.now))")
        } else {
            parts.append(AwakeFormat.ago(session.since, now: model.now))
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    @ViewBuilder
    private func chip(_ session: AwakeSession) -> some View {
        if session.ignored {
            DiskChip(text: "Not waited for", tone: .plain)
        } else {
            switch session.state {
            case .working: DiskChip(text: "Working", tone: .busy)
            case .waiting: DiskChip(text: "Waiting on you", tone: .warn)
            case .finished: DiskChip(text: "Finished", tone: .good, tick: true)
            case .ended: DiskChip(text: "Closed", tone: .plain)
            }
        }
    }

    private func toggle(_ session: AwakeSession) {
        model.act(.skip(sessionID: session.id, !session.ignored))
    }
}

// MARK: - While agents work

/// The rule this feature is for: stay up while agents work, sleep once they are done. Says
/// exactly what "done" means, since everything hangs on it.
struct AwakeAgentsPane: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AwakeHeader(title: "While agents work", about: "Stay awake while an agent is busy. Sleep once all are done.", art: .lighthouse)

            AwakeRows {
                AwakeSettingRow(symbol: "bolt", title: "Stay awake while agents work", caption: "") {
                    AwakeSwitch(label: "Stay awake while agents work", isOn: $model.settings.agents)
                }
                AwakeDivider()
                AwakeSettingRow(symbol: "moon", title: "Sleep after", caption: "Counted from the last token or turn end.") {
                    AwakeMenu(label: "Quiet time before sleep", selection: $model.settings.quietMinutes, choices: AwakeSettings.quietChoices) {
                        "\($0) minutes"
                    }
                }
                if model.detectsWaiting {
                    AwakeDivider()
                    AwakeSettingRow(symbol: "hand.raised", title: "If an agent waits on you", caption: "A permission prompt or a question.") {
                        AwakeMenu(label: "If an agent waits on you", selection: $model.settings.waiting, choices: AwakeSettings.waitingChoices,
                                  name: AwakeFormat.waiting)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "What counts as done")
                AwakeDonePicture(quietMinutes: model.settings.quietMinutes)
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Agents")
                AwakeRows {
                    ForEach(AwakeSession.Tool.allCases, id: \.self) { tool in
                        if tool != AwakeSession.Tool.allCases.first { AwakeDivider() }
                        AwakeSettingRow(symbol: "terminal", title: tool.name, caption: "") {
                            AwakeSwitch(label: "Watch \(tool.name)", isOn: Binding(
                                get: { model.settings.tools.contains(tool) },
                                set: { on in
                                    if on { model.settings.tools.insert(tool) } else { model.settings.tools.remove(tool) }
                                }))
                        }
                    }
                }
            }
            .opacity(model.settings.agents ? 1 : 0.5)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// What "done" means, along one line of time: a turn that goes silent for a long while and is
/// still work, then a token that lands during the wait and starts it again.
struct AwakeDonePicture: View {
    let quietMinutes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AwakeTimeline(tokens: Self.burst(0.03...0.13) + Self.burst(0.33...0.41), silence: 0.15...0.31,
                          silenceNote: "40 min of tests, no tokens", turnEnds: 0.42, restart: 0.61, sleeps: 0.88,
                          quietNote: "\(quietMinutes) min quiet")
            HStack(spacing: 8) {
                Text("A silent turn is still work. A late token starts the wait again.")
                    .font(DiskFont.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                // The key: a sliver of the bar with one token in it.
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(PopoverPalette.brand).frame(width: 16, height: 10)
                    Capsule().fill(Color.white.opacity(0.9)).frame(width: 1.5, height: 6)
                }
                Text("a token").font(DiskFont.sans(11.5)).foregroundStyle(PopoverPalette.secondary)
            }
        }
        .padding(16)
        .lanternGroup()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("An agent is working from your prompt until its turn ends, even with no tokens for a long time. "
                            + "Then the Mac waits \(quietMinutes) minutes and sleeps. A token in that time starts the wait again.")
    }

    private static func burst(_ range: ClosedRange<CGFloat>) -> [CGFloat] {
        Array(stride(from: range.lowerBound, through: range.upperBound, by: 0.016))
    }
}

/// One line of time. Positions are fractions of its length. Top to bottom: brackets naming two
/// stretches, the bar (the turn in orange with its tokens marked inside, then the wait, then
/// sleep), and the names of its moments under their ticks.
private struct AwakeTimeline: View {
    let tokens: [CGFloat]
    /// A stretch of the turn with no tokens: a plain gap in the marks, bracketed above.
    let silence: ClosedRange<CGFloat>?
    let silenceNote: String
    let turnEnds: CGFloat
    /// Where a token lands during the wait, if one does. The wait before it is thrown away.
    let restart: CGFloat?
    let sleeps: CGFloat
    let quietNote: String

    private let bracketY: CGFloat = 18
    private let barY: CGFloat = 28
    private let barHeight: CGFloat = 10
    private let namesY: CGFloat = 46

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let waitStart = restart ?? turnEnds
            ZStack(alignment: .topLeading) {
                if let silence { bracket(silenceNote, silence, width: width) }
                bracket(quietNote, waitStart...sleeps, width: width)

                // Sleep is the ground; the wait and the turn are laid over it.
                segment(0, 1, PopoverPalette.track, width: width)
                if let restart { segment(turnEnds, restart, PopoverPalette.bar.opacity(0.45), width: width) }
                segment(waitStart, sleeps, PopoverPalette.bar, width: width)
                segment(0, turnEnds, PopoverPalette.brand, width: width)
                ForEach(tokens, id: \.self) { at in
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: 1.5, height: barHeight - 4)
                        .offset(x: width * at, y: barY + 2)
                }

                tick(at: 0, width: width)
                tick(at: turnEnds, width: width)
                if let restart { tick(at: restart, width: width, strong: true) }
                tick(at: sleeps, width: width)

                name("Prompt", at: 0, width: width, align: .leading)
                name("Turn ends", at: turnEnds, width: width)
                if let restart { name("Late token", at: restart, width: width) }
                name("Mac sleeps", at: sleeps, width: width)
            }
        }
        .frame(height: 62)
    }

    private func segment(_ from: CGFloat, _ to: CGFloat, _ color: Color, width: CGFloat) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: from == 0 ? 5 : 0, bottomLeadingRadius: from == 0 ? 5 : 0,
                               bottomTrailingRadius: to == 1 ? 5 : 0, topTrailingRadius: to == 1 ? 5 : 0)
            .fill(color)
            .frame(width: max(0, width * (to - from)), height: barHeight)
            .offset(x: width * from, y: barY)
    }

    /// A thin bracket over a stretch, its note centred on top.
    private func bracket(_ text: String, _ range: ClosedRange<CGFloat>, width: CGFloat) -> some View {
        let from = width * range.lowerBound + 2, to = width * range.upperBound - 2
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: from, y: bracketY + 4))
                path.addLine(to: CGPoint(x: from, y: bracketY))
                path.addLine(to: CGPoint(x: to, y: bracketY))
                path.addLine(to: CGPoint(x: to, y: bracketY + 4))
            }
            .stroke(PopoverPalette.secondary.opacity(0.6), lineWidth: 1)
            Text(text)
                .font(DiskFont.sans(11.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize()
                .frame(width: 0)
                .offset(x: (from + to) / 2, y: 0)
        }
    }

    private func tick(at: CGFloat, width: CGFloat, strong: Bool = false) -> some View {
        Capsule().fill(PopoverPalette.text.opacity(strong ? 1 : 0.75))
            .frame(width: strong ? 2 : 1.5, height: barHeight + 8)
            .offset(x: min(max(width * at - 0.75, 0), width - 2), y: barY - 4)
    }

    /// A moment's name under its tick: centred, except at the very start, where it lines up with the tick.
    private func name(_ text: String, at: CGFloat, width: CGFloat, align: HorizontalAlignment = .center) -> some View {
        let label = Text(text).font(DiskFont.sans(11.5, weight: .medium)).fixedSize()
        return Group {
            if align == .leading {
                label.offset(x: width * at, y: namesY)
            } else {
                label.frame(width: 0).offset(x: width * at, y: namesY)
            }
        }
    }
}

// MARK: - Timer

/// Keeping the Mac awake by hand, for a set time or until told otherwise.
struct AwakeTimerPane: View {
    @ObservedObject var model: AwakeModel

    private var running: Bool {
        if case .timer = model.hold { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AwakeHeader(title: "Timer", about: "Stay awake for a set time, whatever the agents do.", art: .hourglass)

            if case .timer(let until) = model.hold {
                VStack(alignment: .leading, spacing: 4) {
                    Text(until.map { "Awake until \(AwakeFormat.clock($0))" } ?? "Awake")
                        .font(DiskFont.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                    Text(until.map { AwakeFormat.duration($0.timeIntervalSince(model.now)) } ?? "Until you say")
                        .font(DiskFont.sans(44, weight: .semibold))
                        .tracking(-0.03 * 44)
                    HStack(spacing: 8) {
                        DiskPill(title: "Stop timer", filled: true) { model.act(.letSleep) }
                        if let until {
                            DiskPill(title: "Add 30 minutes") { model.act(.keepAwake(until: until.addingTimeInterval(1800))) }
                        }
                    }
                    .padding(.top, 12)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: running ? "Change to" : "Keep awake for")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(AwakeSettings.timerChoices, id: \.self) { minutes in
                        choice(AwakeFormat.length(minutes: minutes), "Until \(AwakeFormat.clock(model.now.addingTimeInterval(TimeInterval(minutes * 60))))") {
                            model.act(.keepAwake(until: model.now.addingTimeInterval(TimeInterval(minutes * 60))))
                        }
                    }
                    choice("Until I say", "No end") { model.act(.keepAwake(until: nil)) }
                }
            }

            Text("When it runs out, the other rules take over. Limits still apply.")
                .font(DiskFont.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func choice(_ title: String, _ caption: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DiskFont.sans(14, weight: .semibold))
                Text(caption).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .lanternGroup()
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - While apps are open

struct AwakeAppsPane: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AwakeHeader(title: "While apps are open", about: "Stay awake while one of these is open, busy or not.", art: .windows)

            VStack(alignment: .leading, spacing: 8) {
                AwakeRows {
                    ForEach($model.settings.apps) { $app in
                        if app.id != model.settings.apps.first?.id { AwakeDivider() }
                        HStack(spacing: 12) {
                            DiskTile(symbol: app.id.hasPrefix("cli.") ? "terminal" : "macwindow")
                            Text(app.name).font(DiskFont.sans(14, weight: .medium))
                            Spacer(minLength: 8)
                            DiskChip(text: app.running ? "Open" : "Not open", tone: app.running && app.on ? .busy : .plain)
                            AwakeSwitch(label: "Stay awake while \(app.name) is open", isOn: $app.on)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 62)
                    }
                }
            }

            Text("The Mac stays up as long as the app is open, working or not. The Agents rule follows the work instead.")
                .font(DiskFont.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(AwakeProgramList(model: model))
    }
}

/// Has the engine keep track of every listed program while its page is on screen. SwiftUI does not
/// say when the window around a page closes, so the engine asks this view.
private struct AwakeProgramList: NSViewRepresentable {
    let model: AwakeModel

    func makeNSView(context: Context) -> Page { Page(model: model) }
    func updateNSView(_ page: Page, context: Context) {}

    final class Page: NSView {
        private let model: AwakeModel

        init(model: AwakeModel) {
            self.model = model
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            model.listPrograms { [weak self] in self?.window?.isVisible ?? false }
        }
    }
}

// MARK: - Lid closed

/// Staying awake with the lid shut, which macOS only allows through a helper with more rights
/// than the app has. Says what the helper does before asking for it.
struct AwakeLidPane: View {
    @ObservedObject var model: AwakeModel
    let ask: (DiskQuestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if model.settings.helper == .notSetUp {
                setUp
            } else {
                settings
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var setUp: some View {
        VStack(alignment: .leading, spacing: 20) {
            AwakeHeader(title: "Lid closed", about: "Shut the MacBook and keep the agents going.", art: .lamp)

            VStack(alignment: .leading, spacing: 14) {
                Text("macOS sleeps a closed MacBook whatever apps ask. A small helper holds that off while LobsterOne keeps your Mac awake.")
                    .font(DiskFont.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DiskPill(title: "Set up the helper", filled: true) {
                    ask(DiskQuestion(symbol: "laptopcomputer", title: "Allow the helper?",
                                     message: "System Settings opens at Login Items. Switch LobsterOne on, then come back.",
                                     confirm: "Open System Settings") { model.settings.helper = .allowed; model.settings.lidClosed = true })
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "What the helper does")
                AwakeRows {
                    promise("switch.2", "One switch, nothing else", "Turns system sleep off and on. No files, no network.")
                    AwakeDivider()
                    promise("arrow.uturn.backward", "Sleep comes back by itself", "Within 90 seconds if LobsterOne quits or crashes.")
                    AwakeDivider()
                    promise("checkmark.seal", "Listens to LobsterOne only", "Checks the app's signature. The source is public.")
                }
            }
        }
    }

    private func promise(_ symbol: String, _ title: String, _ text: String) -> some View {
        AwakeSettingRow(symbol: symbol, title: title, caption: text) { EmptyView() }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 20) {
            AwakeHeader(title: "Lid closed", about: "Shut the MacBook and keep the agents going.", art: .lamp)

            if model.lidHeldElsewhere {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Something else already has lid-closed switched on")
                        .font(DiskFont.sans(13, weight: .semibold))
                    Text("LobsterOne did not switch it on, so it will leave it on when the agents are done.")
                        .font(DiskFont.sans(12.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(PopoverPalette.warningText)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
            }

            AwakeRows {
                AwakeSettingRow(symbol: "laptopcomputer", title: "Stay awake with the lid closed", caption: "Whenever a rule is keeping the Mac up.") {
                    AwakeSwitch(label: "Stay awake with the lid closed", isOn: $model.settings.lidClosed)
                }
                AwakeDivider()
                AwakeSettingRow(symbol: "powerplug", title: "Only on power", caption: "On battery, a closed lid sleeps as usual.") {
                    AwakeSwitch(label: "Only on power", isOn: $model.settings.lidOnPowerOnly)
                }
                AwakeDivider()
                AwakeSettingRow(symbol: "speaker.wave.2", title: "Sound when the lid closes", caption: "So you know it is still running.") {
                    AwakeSwitch(label: "Play a sound when the lid closes", isOn: $model.settings.lidSound)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Helper")
                AwakeRows {
                    AwakeSettingRow(symbol: "checkmark.seal", title: "LobsterOne helper", caption: "Gives sleep back if the app stops.") {
                        DiskChip(text: "Allowed", tone: .good, tick: true)
                        DiskLink(title: "Remove") {
                            ask(DiskQuestion(symbol: "laptopcomputer", title: "Remove the helper?",
                                             message: "Your Mac will sleep when the lid closes, as before. The rules still work with the lid open.",
                                             confirm: "Remove") { model.settings.helper = .notSetUp; model.settings.lidClosed = false })
                        }
                    }
                }
            }

            Text("A closed MacBook at work gets warm. Give it air: a desk, not a bag.")
                .font(DiskFont.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
    }
}

// MARK: - Limits

/// When to let the Mac sleep whatever the rules say.
struct AwakeLimitsPane: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AwakeHeader(title: "Limits", about: "When to let the Mac sleep, whatever is still running.", art: .battery)

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Let it sleep when")
                AwakeRows {
                    AwakeSettingRow(symbol: "battery.25percent", title: "The battery is low", caption: "On battery only.") {
                        AwakeMenu(label: "Battery level", selection: $model.settings.batteryFloor, choices: AwakeSettings.batteryChoices) {
                            $0.map { "Below \($0)%" } ?? "Never"
                        }
                    }
                    AwakeDivider()
                    AwakeSettingRow(symbol: "thermometer.medium", title: "It runs hot", caption: "macOS reports serious heat.") {
                        AwakeSwitch(label: "Sleep when hot", isOn: $model.settings.stopWhenHot)
                    }
                    AwakeDivider()
                    AwakeSettingRow(symbol: "clock", title: "It has been awake for", caption: "One stretch, from any rule.") {
                        AwakeMenu(label: "Longest stretch awake", selection: $model.settings.longestHours, choices: AwakeSettings.longestChoices) {
                            $0.map { "\($0) hours" } ?? "No limit"
                        }
                    }
                    AwakeDivider()
                    AwakeSettingRow(symbol: "leaf", title: "Low Power Mode is on", caption: "The rules step aside.") {
                        AwakeSwitch(label: "Respect Low Power Mode", isOn: $model.settings.respectLowPower)
                    }
                }
            }

            Text("When a limit lets the Mac go, it is written in the log.")
                .font(DiskFont.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Log

/// When the Mac stayed up, why, and when it went to sleep.
struct AwakeLogPane: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DiskPaneHeader(title: "Log", about: "When your Mac stayed up, why, and when it slept.") { EmptyView() }
            if model.log.isEmpty {
                DiskEmpty(title: "Nothing yet", text: "The first time a rule keeps your Mac awake, it is written here.") {
                    AwakeArt(kind: .logbook, width: 150)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(days, id: \.day) { day in
                            DiskSectionTitle(text: Self.name(day.day, now: model.now))
                                .padding(.top, day.day == days.first?.day ? 0 : 10)
                            AwakeRows {
                                ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 { AwakeDivider() }
                                    row(entry)
                                }
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The log by day, newest first.
    private var days: [(day: Date, entries: [AwakeLogEntry])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: model.log) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { day in (day, (grouped[day] ?? []).sorted { $0.date > $1.date }) }
    }

    static func name(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private func row(_ entry: AwakeLogEntry) -> some View {
        HStack(spacing: 12) {
            Text(AwakeFormat.clock(entry.date))
                .font(DiskFont.sans(13, weight: .medium))
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(DiskFont.sans(13.5, weight: .medium)).lineLimit(1)
                Text(entry.detail).font(DiskFont.sans(12)).foregroundStyle(PopoverPalette.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry.kind == .stopped { DiskChip(text: "Limit", tone: .warn) }
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
    }
}
