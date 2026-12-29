import AppKit
import SwiftUI

/// The popover's Code page as a launcher: the limits and the week's spend in one card, then a
/// row per feature that opens the app window there. Each row says one live fact.
enum LauncherPalette {
    /// The same cream as `LanternPalette.ground`, as an NSColor for the popover's frame and arrow.
    static let groundNS = PopoverPalette.dynamic(light: 0xF4EFE8, dark: 0x1F1A17)
    static let ground = Color(nsColor: groundNS)
    /// The days before today in the spend chart: a warm tint, so today's orange bar stands out.
    static let pastBar = Color(nsColor: PopoverPalette.dynamic(light: 0xEFD9CC, dark: 0x4A3328))
    static let meterTrack = Color(nsColor: PopoverPalette.dynamic(light: 0xEFE8DF, dark: 0x3A322C))
    /// A tile with something to do: Blush, a warmer line, Lobster dark text.
    static let hotLine = Color(nsColor: PopoverPalette.dynamic(light: 0xF2D2C3, dark: 0x5A3A2C))
    static let hotText = Color(nsColor: PopoverPalette.dynamic(light: 0x8F3315, dark: 0xF39B70))
}

/// Line icons drawn on a 16-point grid, from the launcher mockup.
enum LauncherGlyphs {
    static let dashboard = "M3 13V8M8 13V3M13 13V6"
    static let crew = "M8.5 5.5a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0M1.8 13.5c0-2.4 1.9-4.2 4.2-4.2s4.2 1.8 4.2 4.2M10.8 3.3a2.3 2.3 0 0 1 0 4.4M12 9.6c1.4.6 2.2 2 2.2 3.9"
    static let awake = "M13 9.6A5.5 5.5 0 1 1 6.4 3a4.4 4.4 0 0 0 6.6 6.6Z"
    static let cleanUp = "M4 4h8a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM5 9.5h3"
}

struct LauncherGlyph: View {
    let data: String
    var size: CGFloat = 17

    var body: some View {
        SVGShape(data: data, viewBox: 16)
            .stroke(style: StrokeStyle(lineWidth: 1.6 * size / 16, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Usage

/// The last seven days, then session and week side by side, and extra usage when it is on.
struct LauncherUsageCard: View {
    let quota: AnthropicQuotaState?
    let burn: SevenDayBurn?
    let now: Date
    let resetText: (Date?) -> String?
    /// Clicking the card opens the Dashboard.
    var open: (() -> Void)?
    @State private var hoveredDay: Int?
    @State private var hoveringCard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(paceWarnings, id: \.limit) { item in
                paceBanner(item.warning, limit: item.limit)
            }
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let burn, burn.totalTokens > 0 {
                spend(burn)
            }
            if let quota, quota.fiveHourPct != nil || quota.sevenDayPct != nil {
                HStack(alignment: .top, spacing: 14) {
                    if let pct = quota.fiveHourPct {
                        meter("Session", pct, accent: PopoverPalette.brand, resetsAt: quota.fiveHourResetsAt, limit: .session)
                    }
                    if let pct = quota.sevenDayPct {
                        meter("Week", pct, accent: PopoverPalette.seagrass, resetsAt: quota.sevenDayResetsAt, limit: .week)
                    }
                }
                if quota.extraUsageEnabled, let used = quota.usedCredits, let limit = quota.monthlyLimit, limit > 0 {
                    credits(used: used, limit: limit)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(open != nil && hoveringCard ? LanternPalette.cardLineHover : .clear)
            .allowsHitTesting(false))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { open?() }
        .onHover { hoveringCard = $0 }
        .accessibilityAddTraits(open != nil ? .isButton : [])
        .accessibilityHint(open != nil ? "Opens the Dashboard" : "")
    }

    // MARK: Pace

    /// Each limit that will run out before it resets, session first.
    private var paceWarnings: [(limit: SessionPace.Limit, warning: SessionPace.Warning)] {
        guard let quota else { return [] }
        let limits: [(SessionPace.Limit, Double?, Date?)] = [
            (.session, quota.fiveHourPct, quota.fiveHourResetsAt),
            (.week, quota.sevenDayPct, quota.sevenDayResetsAt),
        ]
        return limits.compactMap { limit, pct, resetsAt in
            guard let pct, let resetsAt,
                  let warning = SessionPace.warning(percent: pct, resetsAt: resetsAt, now: now, limit: limit) else { return nil }
            return (limit, warning)
        }
    }

    /// A limit that will run out before it resets says so in a strip above the card, where it
    /// is read first. The full sentence is the tooltip.
    private func paceBanner(_ warning: SessionPace.Warning, limit: SessionPace.Limit) -> some View {
        let lines = MenuPopoverView.paceLines(warning)
        let sentence = MenuPopoverView.paceSentence(warning, limit: limit)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(spacing: 5) {
                LineGlyph(data: HorizonGlyphs.warning, size: 12, lineWidth: 2)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
                Text("\(limit == .session ? "Session" : "Week") \(lines.cap.prefix(1).lowercased() + lines.cap.dropFirst())")
                    .font(BrandFonts.sans(12.5, weight: .semibold))
            }
            .foregroundStyle(PopoverPalette.warningText)
            Spacer(minLength: 4)
            Text(lines.gap)
                .font(BrandFonts.sans(12))
                .foregroundStyle(LanternPalette.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .help(sentence)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sentence)
    }

    // MARK: Meters

    /// The pace warning sits above the card; the meter keeps it in its tooltip.
    private func meter(_ title: String, _ percent: Double, accent: Color, resetsAt: Date?, limit: SessionPace.Limit) -> some View {
        let warning = resetsAt.flatMap { SessionPace.warning(percent: percent, resetsAt: $0, now: now, limit: limit) }
        let sentence = warning.map { MenuPopoverView.paceSentence($0, limit: limit) }
        let resets = resetText(resetsAt).map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }
        let critical = percent >= 80
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                Spacer(minLength: 4)
                Text("\(Int(percent.rounded()))%")
                    .font(BrandFonts.mono(18, weight: .semibold))
                    .foregroundStyle(critical ? PopoverPalette.criticalText : LanternPalette.text)
            }
            LauncherBar(fraction: percent / 100, fill: critical ? PopoverPalette.critical : accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help([sentence, resets].compactMap { $0 }.joined(separator: " "))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(["\(title) \(Int(percent.rounded())) percent used.", resets, sentence].compactMap { $0 }.joined(separator: " "))
    }

    private func credits(used: Double, limit: Double) -> some View {
        let fraction = min(max(used / limit, 0), 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Extra usage")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                Spacer(minLength: 4)
                Text("$\(MenuPopoverView.dollars(used)) / $\(MenuPopoverView.dollars(limit))")
                    .font(BrandFonts.mono(12.5, weight: .medium))
            }
            LauncherBar(fraction: fraction, fill: fraction >= 0.8 ? PopoverPalette.critical : PopoverPalette.brand, height: 4)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Spend

    /// Hovering a bar shows that day in place of the week. The figures sit in a column as wide as
    /// the widest of them, so the bars never shift while the cursor moves, and one hover area spans
    /// all the bars, so the gaps between them don't flick back to the week.
    private func spend(_ burn: SevenDayBurn) -> some View {
        let hovered = hoveredDay.flatMap { burn.days.indices.contains($0) ? burn.days[$0] : nil }
        let maxBar = max(burn.bars.max() ?? 0, 1)
        let lastIndex = burn.bars.count - 1
        let todayLabel = burn.days.last.map { $0.isToday(now: now) ? "Today" : $0.longLabel }
        let costs = [burn.costUsd] + burn.days.map(\.costUsd)
        let tokens = [burn.totalTokens] + burn.days.map(\.tokens)
        let barSpacing: CGFloat = 4
        return HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hovered.map { burn.days.last == $0 ? (todayLabel ?? $0.longLabel) : $0.longLabel } ?? "Last 7 days")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                widest(costs.map { "$\(MenuPopoverView.dollars($0))" },
                       showing: "$\(MenuPopoverView.dollars(hovered?.costUsd ?? burn.costUsd))") {
                    $0.font(BrandFonts.sans(24, weight: .heavy))
                        .tracking(-0.02 * 24)
                        .monospacedDigit()
                }
                widest(tokens.map { "\(SevenDayBurn.formatTokens($0)) tokens" },
                       showing: "\(SevenDayBurn.formatTokens(hovered?.tokens ?? burn.totalTokens)) tokens") {
                    $0.font(BrandFonts.mono(11))
                        .foregroundStyle(LanternPalette.secondary)
                }
            }
            .animation(.snappy(duration: 0.22), value: hoveredDay)

            HStack(alignment: .bottom, spacing: barSpacing) {
                ForEach(Array(burn.bars.enumerated()), id: \.offset) { i, value in
                    let lit = hoveredDay == i || (hoveredDay == nil && i == lastIndex)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(value == 0 ? LauncherPalette.meterTrack : lit ? PopoverPalette.brand : LauncherPalette.pastBar)
                        .frame(height: max(3, 52 * CGFloat(value) / CGFloat(maxBar)))
                        .frame(maxWidth: .infinity, maxHeight: 52, alignment: .bottom)
                        .accessibilityLabel(burn.days.indices.contains(i)
                            ? "\(burn.days[i].longLabel): $\(MenuPopoverView.dollars(burn.days[i].costUsd)), \(SevenDayBurn.formatTokens(burn.days[i].tokens)) tokens"
                            : "\(SevenDayBurn.formatTokens(value)) tokens")
                }
            }
            .frame(height: 52)
            .animation(.easeOut(duration: 0.12), value: hoveredDay)
            .overlay {
                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                let count = burn.bars.count
                                guard count > 0 else { return }
                                let slot = (geo.size.width + barSpacing) / CGFloat(count)
                                let index = min(max(Int(point.x / slot), 0), count - 1)
                                if hoveredDay != index { hoveredDay = index }
                            case .ended:
                                hoveredDay = nil
                            }
                        }
                }
            }
        }
        .help("Input and output tokens. Cached input is not counted.")
    }
}

/// Shows `text` in a frame as wide as the widest of `all`, so a changing figure never moves what
/// sits beside it. The number rolls between values rather than snapping.
@ViewBuilder
private func widest(_ all: [String], showing text: String, style: @escaping (Text) -> some View) -> some View {
    ZStack(alignment: .leading) {
        ForEach(Array(Set(all)).sorted(), id: \.self) { candidate in
            style(Text(candidate)).hidden()
        }
        style(Text(text))
            .contentTransition(.numericText())
    }
    .lineLimit(1)
    .fixedSize()
}

/// The usage card's place while the first poll is on its way: the same card, the loading dots
/// where the limits will be.
struct LauncherUsageWaiting: View {
    var body: some View {
        LanternLoader(label: "Reading your usage")
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .lanternGroup()
    }
}

/// A 6-point meter: the track, and the share used in the given colour.
struct LauncherBar: View {
    let fraction: Double
    let fill: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(LauncherPalette.meterTrack)
                Capsule().fill(fill).frame(width: max(geo.size.width * clamped, clamped > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Rows

/// One feature on one line: its icon, its name, one fact, and a chevron. `hot` tints the row Blush
/// when there is something to do; `loading` says the fact is still being found, with the dots after it.
struct LauncherRow: View {
    let glyph: String
    let title: String
    let fact: String
    var hot = false
    var loading = false
    var help: String?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                LauncherGlyph(data: glyph, size: 16)
                    .foregroundStyle(hot ? PopoverPalette.brandText : LanternPalette.text)
                Text(title)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(hot ? LauncherPalette.hotText : LanternPalette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if loading { LanternDots(size: 4) }
                Text(fact)
                    .font(BrandFonts.sans(13.5, weight: .bold))
                    .foregroundStyle(hot ? LauncherPalette.hotText : loading ? LanternPalette.secondary : LanternPalette.text)
                    .lineLimit(1)
                LauncherChevron(hot: hot, hovering: hovering)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(LauncherRowFill(hot: hot, hovering: hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help ?? "Open \(title)")
        .accessibilityLabel(loading ? "\(title): \(fact), loading" : "\(title): \(fact)")
        .accessibilityHint("Opens \(title) in the LobsterOne window")
    }
}

/// The emoji strip under the board for one person: the quick four, yours ringed (press it again
/// to take it back), and a close button. Same four as the web.
struct ReactionStrip: View {
    let name: String
    let mine: String?
    let pick: (String?) -> Void
    let close: () -> Void

    static let quick: [(emoji: String, word: String)] = [("🔥", "Fire"), ("👏", "Applause"), ("🚀", "Rocket"), ("👍", "Thumbs up")]

    var body: some View {
        HStack(spacing: 4) {
            Text("React to \(name.split(separator: " ").first.map(String.init) ?? name)")
                .font(BrandFonts.sans(12))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            ForEach(Self.quick, id: \.emoji) { item in
                let on = mine == item.emoji
                Button { pick(on ? nil : item.emoji) } label: {
                    Text(item.emoji)
                        .font(.system(size: 15))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(on ? PopoverPalette.blush : PopoverPalette.card))
                        .overlay(Circle().stroke(on ? PopoverPalette.brand : .clear, lineWidth: 1.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(on ? "\(item.word): yours, press to take it back" : item.word)
                .accessibilityLabel(on ? "\(item.word), yours. Take it back" : item.word)
            }
            Button(action: close) {
                Text("✕")
                    .font(BrandFonts.sans(11, weight: .semibold))
                    .foregroundStyle(PopoverPalette.tertiary)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close")
            .accessibilityLabel("Close reactions")
        }
    }
}

/// A row's fill: Blush when hot, a tint under the pointer. Always a plain rectangle, so the
/// rows stay square inside the card's rounded corners.
struct LauncherRowFill: View {
    let hot: Bool
    let hovering: Bool

    var body: some View {
        Rectangle().fill(hot ? PopoverPalette.blush : hovering ? PopoverPalette.cardHover : .clear)
    }
}

struct LauncherChevron: View {
    var hot = false
    let hovering: Bool

    var body: some View {
        LineGlyph(data: HorizonGlyphs.chevronDown, size: 11, lineWidth: 2.2)
            .rotationEffect(.degrees(-90))
            .foregroundStyle(hot ? LauncherPalette.hotText : PopoverPalette.tertiary)
            .opacity(hovering ? 1 : 0.6)
    }
}

/// The leaderboard gets the most room: today's board around you, as a departure board. Lines,
/// PRs and active time, switched by the tabs or a sideways swipe; the board on show is read
/// again each minute while the popover is open, and the flaps turn for whatever moved.
struct LauncherLeaderboardRow: View {
    @ObservedObject var service: DashboardService
    /// The popover is on screen. Its view outlives a close, so this is what stops the reads.
    var isOpen = true
    let open: () -> Void
    @State private var metric = BoardMetric.all[0]
    /// Each board's last ranks by name, and how each person moved at the last change.
    @State private var lastRanks: [String: [String: Int]] = [:]
    @State private var moves: [String: [String: Int]] = [:]
    @State private var swipe = SwipeTracker()
    @State private var hoveringTitle = false
    /// The person whose emoji strip is open under the board.
    @State private var reacting: DashboardRace.Row?
    @AppStorage(CommitFolders.declinedKey) private var commitsDeclined = false

    static let readEvery: Duration = .seconds(60)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        LauncherGlyph(data: LauncherGlyphs.dashboard, size: 16)
                        Text("Leaderboard")
                            .font(BrandFonts.sans(13, weight: .semibold))
                        LauncherChevron(hovering: hoveringTitle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringTitle = $0 }
                .help("Open the leaderboards")
                Spacer(minLength: 6)
                tabs
            }

            DepartureBoard(metric: metric, race: race, message: message, moves: moves[metric] ?? [:],
                           reactions: service.boardReactions[metric] ?? BoardReactions(),
                           reacting: reacting?.userId,
                           onReactTap: { row in reacting = reacting?.userId == row.userId ? nil : row })
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .gesture(DragGesture(minimumDistance: 14).onEnded { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    step(drag.translation.width < 0 ? 1 : -1)
                })
                .onHover { inside in inside ? swipe.start() : swipe.stop() }
                .help("Swipe sideways for the next board. Click to open the leaderboards.")

            if let reacting {
                ReactionStrip(
                    name: reacting.name,
                    mine: service.boardReactions[metric]?.mine[reacting.userId],
                    pick: { emoji in
                        let id = reacting.userId
                        self.reacting = nil
                        Task { await service.react(metric, to: id, emoji: emoji) }
                    },
                    close: { self.reacting = nil }
                )
            } else if asksForCommits {
                CommitFoldersNotice(folders: service.commitFolders.waiting) {
                    // Lines is the board the question is about, whichever one the page last showed.
                    Task { await service.showRace("lines_net") }
                    open()
                }
            } else if let note {
                Text(note)
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .onAppear { swipe.onStep = { step($0) } }
        .onDisappear { swipe.stop() }
        .onChange(of: service.nearYou) { _, boards in noteMoves(boards) }
        .task(id: "\(metric) \(isOpen)") {
            guard isOpen else { return }
            while !Task.isCancelled {
                await service.readNearYou(metric)
                await service.readReactions(metric)
                try? await Task.sleep(for: Self.readEvery)
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(BoardMetric.all, id: \.self) { item in
                let on = item == metric
                Button { select(item) } label: {
                    Text(BoardMetric.tab(item))
                        .font(BrandFonts.sans(11.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? LanternPalette.onInk : LanternPalette.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(on ? LanternPalette.ink : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func step(_ by: Int) {
        let all = BoardMetric.all
        let index = all.firstIndex(of: metric) ?? 0
        select(all[(index + by + all.count) % all.count])
    }

    private func select(_ item: String) {
        guard item != metric else { return }
        metric = item
        reacting = nil
    }

    private var race: DashboardRace? {
        if case .ready(let race) = service.nearYou[metric] { return race }
        return nil
    }

    /// What the middle line says when there are no rows to show.
    private var message: String? {
        if case .signedOut = service.state { return "SIGN IN" }
        switch service.nearYou[metric] {
        case .ready(let race): return race.rows.isEmpty ? "NOBODY YET" : nil
        case .failed: return "NO SIGNAL"
        case .loading, nil: return "READING"
        }
    }

    /// The Lines board leaves out commits in a folder the person was not asked about yet.
    private var asksForCommits: Bool {
        guard metric == "lines_net", race != nil, !commitsDeclined else { return false }
        return !service.commitFolders.waiting.isEmpty
    }

    /// Where you stand: the gap to the place above, or that you are not on this board yet.
    private var note: String? {
        guard let race, !race.rows.isEmpty else { return nil }
        return DashboardRaceBoard.note(race, metric: metric)
    }

    /// Compares each board with its last read; whoever changed place gets an arrow, which
    /// stays until the next change on that board.
    private func noteMoves(_ boards: [String: DashboardService.RaceLoad]) {
        for (item, load) in boards {
            guard case .ready(let race) = load else { continue }
            let ranks = Dictionary(race.rows.map { ($0.name, $0.rank) }, uniquingKeysWith: { first, _ in first })
            defer { lastRanks[item] = ranks }
            guard let before = lastRanks[item], before != ranks else { continue }
            var changed: [String: Int] = [:]
            for (name, rank) in ranks {
                if let was = before[name], was != rank { changed[name] = was - rank }
            }
            moves[item] = changed
        }
    }
}

/// Today's jobs, or the agents; whatever needs a look comes first and turns the row Blush.
struct LauncherCrewRow: View {
    @ObservedObject var team: TeamMonitor
    @ObservedObject var calendar: CrewCalendarMonitor
    /// Opens where the first thing needing a look is dealt with.
    let open: (CrewAttention?) -> Void

    var body: some View {
        let attention = team.report.attention
        let jobs = todaysJobs
        // The list shows Aurelia after the members, so she counts too.
        let members = team.snapshot.map { $0.members.isEmpty ? 0 : $0.members.count + 1 } ?? 0
        // The first read of the crew is under way: "Hire your first" would be a guess.
        let reading = team.snapshot == nil && team.isRefreshing && attention.isEmpty && jobs == 0
        let fact: String = if reading {
            "Looking"
        } else if !attention.isEmpty {
            attention.count == 1 ? "1 needs a look" : "\(attention.count) need a look"
        } else if jobs > 0 {
            jobs == 1 ? "1 job today" : "\(jobs) jobs today"
        } else if members > 0 {
            "\(members) agents"
        } else {
            "Hire your first"
        }
        LauncherRow(glyph: LauncherGlyphs.crew, title: "Agents", fact: fact, hot: !attention.isEmpty, loading: reading,
                     help: attention.first.map { "\($0.displayName): \(Self.what($0.kind))" } ?? "Open Agents") {
            open(attention.first)
        }
    }

    private var todaysJobs: Int {
        let cal = calendar.calendar
        return calendar.week(containing: calendar.today).first { cal.isDate($0.date, inSameDayAs: calendar.today) }?.entries.count ?? 0
    }

    private static func what(_ kind: CrewAttention.Kind) -> String {
        switch kind {
        case .guardMissing: "the memory rule is gone from the profile"
        case .charterEdited: "the profile was changed"
        case .findings: "tasks to rule on"
        case .decisions: "decisions waiting in the digest"
        case .notebookFull: "the memory is full"
        }
    }
}

/// Off, or what is keeping the Mac awake, in Awake's own words.
struct LauncherAwakeRow: View {
    @ObservedObject var model: AwakeModel
    let open: () -> Void

    var body: some View {
        let headline = AwakeHeadline(model)
        LauncherRow(glyph: LauncherGlyphs.awake, title: "Awake", fact: model.hold.isHolding ? headline.big : "Off",
                     help: model.hold.isHolding ? "\(headline.label) \(headline.big). \(headline.short)" : "Awake: your Mac sleeps as usual",
                     open: open)
    }
}

/// What can be freed safely, the same figure the Clean up page offers to clear.
struct LauncherCleanUpRow: View {
    @ObservedObject var monitor: DiskMonitor
    let open: () -> Void

    var body: some View {
        let totals = DiskTotals(monitor)
        let unchecked = monitor.worktrees.snapshot?.unchecked ?? []
        let looked = monitor.items != nil && monitor.worktrees.snapshot != nil
        let safe = monitor.safeBytes
        let fact: String = if !looked {
            "Looking"
        } else if !totals.measured {
            "Measuring"
        } else if safe > 0 {
            "\(WorktreeFormat.size(safe)) free"
        } else if !unchecked.isEmpty {
            "Check folders"
        } else {
            "All tidy"
        }
        let help: String = if looked, totals.measured {
            "Your agents have left \(WorktreeFormat.size(totals.total)) on this Mac. \(WorktreeFormat.size(safe)) of it is safe to clear."
                + (unchecked.isEmpty ? "" : " \(DiskAccess.list(unchecked)) not checked yet.")
        } else {
            "See what your coding agents have left on this Mac, and clear what is safe"
        }
        LauncherRow(glyph: LauncherGlyphs.cleanUp, title: "Clean up", fact: fact, hot: looked && totals.measured && safe > 0,
                     loading: !looked || !totals.measured, help: help, open: open)
    }
}
