import AppKit
import SwiftUI

/// The popover's Code page as a launcher: the limits and the week's spend in one card, then a
/// tile per feature that opens the app window there. Each tile says one live fact.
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

/// Session and week side by side, extra usage when it is on, then the last seven days.
struct LauncherUsageCard: View {
    let quota: AnthropicQuotaState?
    let burn: SevenDayBurn?
    let now: Date
    let resetText: (Date?) -> String?
    @State private var hoveredDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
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
            if let burn, burn.totalTokens > 0 {
                spend(burn)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
    }

    // MARK: Meters

    /// A limit that will run out before it resets says so under its own bar, so warnings never
    /// stack above the card. When it resets is the tooltip.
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
            if let warning {
                let lines = MenuPopoverView.paceLines(warning)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        LineGlyph(data: HorizonGlyphs.warning, size: 12, lineWidth: 2)
                        Text(lines.cap).font(BrandFonts.sans(12, weight: .semibold))
                    }
                    .foregroundStyle(PopoverPalette.criticalText)
                    Text(lines.gap)
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(LanternPalette.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 2)
            }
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

// MARK: - Tiles

/// One feature: its icon, its name, one fact. `hot` tints it Blush when there is something to do;
/// `loading` says the fact is still being found, quietly, with the loading dots after it.
struct LauncherTile: View {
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
            VStack(alignment: .leading, spacing: 10) {
                LauncherGlyph(data: glyph)
                    .foregroundStyle(hot ? PopoverPalette.brandText : LanternPalette.text)
                Text(title)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(hot ? LauncherPalette.hotText : LanternPalette.secondary)
                    .lineLimit(1)
                HStack(alignment: .lastTextBaseline, spacing: 7) {
                    Text(fact)
                        .font(BrandFonts.sans(19, weight: .heavy))
                        .tracking(-0.02 * 19)
                        .foregroundStyle(hot ? LauncherPalette.hotText : loading ? LanternPalette.secondary : LanternPalette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if loading { LanternDots(size: 4.5).padding(.bottom, 4) }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(hot ? PopoverPalette.blush : LanternPalette.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hot ? LauncherPalette.hotLine : hovering ? LanternPalette.cardLineHover : LanternPalette.cardLine))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(LanternPress(depth: 0.97))
        .onHover { hovering = $0 }
        .help(help ?? "Open \(title)")
        .accessibilityLabel(loading ? "\(title): \(fact), loading" : "\(title): \(fact)")
        .accessibilityHint("Opens \(title) in the LobsterOne window")
    }
}

/// Your best place on today's boards, else today's own figures from the status poll.
struct LauncherDashboardTile: View {
    @ObservedObject var service: DashboardService
    /// Tokens so far today from the status poll, for when the boards have not been read.
    let todayTokens: Int
    /// The status poll has not answered yet, so no tokens may only mean none known so far.
    var awaitingFirstPoll = false
    let open: () -> Void

    var body: some View {
        LauncherTile(glyph: LauncherGlyphs.dashboard, title: "Dashboard", fact: reading ? "Reading" : fact, loading: reading,
                     help: "Open the Dashboard", open: open)
    }

    /// Nothing to say yet: the boards are being read, or the poll has not answered, and there is no figure in hand.
    private var reading: Bool {
        if case .ready = service.state { return false }
        if let today = service.today, today.linesNet > 0 || today.tokens > 0 { return false }
        if todayTokens > 0 { return false }
        if case .loading = service.state { return true }
        return awaitingFirstPoll
    }

    private var fact: String {
        if case .ready(let boards) = service.state, let best = boards.best {
            return "#\(best.rank) in \(best.shortTitle)"
        }
        if let today = service.today, today.linesNet > 0 {
            return "\(today.linesNet.formatted()) lines"
        }
        let tokens = service.today?.tokens ?? todayTokens
        if tokens > 0 { return "\(SevenDayBurn.formatTokens(tokens)) tokens" }
        if case .ready = service.state { return "No rank yet" }
        return "Your numbers"
    }
}

/// Today's jobs, or the crew; whatever needs a look comes first and turns the tile Blush.
struct LauncherCrewTile: View {
    @ObservedObject var team: TeamMonitor
    @ObservedObject var calendar: CrewCalendarMonitor
    /// Opens where the first thing needing a look is dealt with.
    let open: (CrewAttention?) -> Void

    var body: some View {
        let attention = team.report.attention
        let jobs = todaysJobs
        let members = team.snapshot?.members.count ?? 0
        // The first read of the crew is under way: "Hire your first" would be a guess.
        let reading = team.snapshot == nil && team.isRefreshing && attention.isEmpty && jobs == 0
        let fact: String = if reading {
            "Looking"
        } else if !attention.isEmpty {
            attention.count == 1 ? "1 needs a look" : "\(attention.count) need a look"
        } else if jobs > 0 {
            jobs == 1 ? "1 job today" : "\(jobs) jobs today"
        } else if members > 0 {
            "\(members) on the crew"
        } else {
            "Hire your first"
        }
        LauncherTile(glyph: LauncherGlyphs.crew, title: "Crew", fact: fact, hot: !attention.isEmpty, loading: reading,
                     help: attention.first.map { "\($0.displayName): \(Self.what($0.kind))" } ?? "Open Crew") {
            open(attention.first)
        }
    }

    private var todaysJobs: Int {
        let cal = calendar.calendar
        return calendar.week(containing: calendar.today).first { cal.isDate($0.date, inSameDayAs: calendar.today) }?.entries.count ?? 0
    }

    private static func what(_ kind: CrewAttention.Kind) -> String {
        switch kind {
        case .guardMissing: "the notebook rule is gone from the charter"
        case .charterEdited: "the charter was changed"
        case .findings: "findings to rule on"
        case .decisions: "decisions waiting in the digest"
        case .notebookFull: "the notebook is full"
        }
    }
}

/// Off, or what is keeping the Mac awake, in Awake's own words.
struct LauncherAwakeTile: View {
    @ObservedObject var model: AwakeModel
    let open: () -> Void

    var body: some View {
        let headline = AwakeHeadline(model)
        LauncherTile(glyph: LauncherGlyphs.awake, title: "Awake", fact: model.hold.isHolding ? headline.big : "Off",
                     help: model.hold.isHolding ? "\(headline.label) \(headline.big). \(headline.short)" : "Awake: your Mac sleeps as usual",
                     open: open)
    }
}

/// What can be freed safely, the same figure the Clean up page offers to clear.
struct LauncherCleanUpTile: View {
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
        LauncherTile(glyph: LauncherGlyphs.cleanUp, title: "Clean up", fact: fact, hot: looked && totals.measured && safe > 0,
                     loading: !looked || !totals.measured, help: help, open: open)
    }
}
