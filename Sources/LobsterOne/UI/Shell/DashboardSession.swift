import SwiftUI

/// The live session as the Dashboard leads with it: how much of the 5-hour window is used, when
/// it resets, the pace, and the week's cap. The same figures the menu bar shows.
struct DashboardSession: Equatable {
    /// 0 to 100.
    var percent: Double
    /// False when the percentage is the backend's estimate, shown with a "~".
    var isReal: Bool
    var plan: String
    var resetsAt: Date?
    var tokensPerMinute: Double
    var weekPercent: Double?

    /// Nil while there is no session to show: offline, or no plan figures yet.
    static func from(_ quota: QuotaState?) -> DashboardSession? {
        guard let quota, !quota.isOffline, quota.hasQuota else { return nil }
        return DashboardSession(percent: min(max(quota.percentUsed, 0), 100), isReal: quota.isRealQuota,
                                plan: quota.displayPlanTier, resetsAt: quota.anthropicState?.fiveHourResetsAt,
                                tokensPerMinute: quota.tokensPerMinute, weekPercent: quota.anthropicState?.sevenDayPct)
    }

    var percentText: String { "\(isReal ? "" : "~")\(Int(percent.rounded()))%" }

    /// The scene's two lines: the pace, then what happens next.
    func headline(now: Date = Date()) -> (top: String, accent: String) {
        if let resetsAt, let warning = SessionPace.warning(percent: percent, resetsAt: resetsAt, now: now) {
            return ("Fast pace.", "Capped in \(MenuPopoverView.duration(minutes: warning.minutesToCap)).")
        }
        let next = resetsAt.flatMap { Self.until($0, now: now) }.map { "Resets in \($0)." } ?? "\(percentText) used."
        if percent >= 100 { return ("Session used up.", next) }
        if percent >= 85 { return ("Nearly used up.", next) }
        return ("On pace.", next)
    }

    /// "10.4K tokens a minute", or nil when nothing is running.
    var rateText: String? {
        tokensPerMinute > 0 ? "\(SevenDayBurn.formatTokens(Int(tokensPerMinute))) tokens a minute" : nil
    }

    static func until(_ date: Date, now: Date) -> String? {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        guard minutes > 0 else { return nil }
        return MenuPopoverView.duration(minutes: minutes)
    }
}

/// Today against the rest of the week, from the seven days of tokens and cost the app keeps.
enum DashboardCompare {
    /// Today's share above or below the average of the days before it: 0.18 is 18% up. Nil without
    /// enough history to say.
    static func change(_ values: [Double]) -> Double? {
        guard values.count >= 3, let today = values.last else { return nil }
        let before = values.dropLast().filter { $0 > 0 }
        guard before.count >= 2 else { return nil }
        let average = before.reduce(0, +) / Double(before.count)
        guard average > 0 else { return nil }
        return today / average - 1
    }

    /// "18% up on your week", for the chip: whole percent, no sign words.
    static func chip(_ change: Double) -> String {
        let percent = Int((abs(change) * 100).rounded())
        return percent == 0 ? "same as usual" : "\(percent)%"
    }
}

/// The ring at the head of the Dashboard: how much of the session is used.
struct DashboardSessionRing: View {
    let session: DashboardSession
    var size: CGFloat = 84

    var body: some View {
        let fraction = session.percent / 100
        let line = size * 0.11
        ZStack {
            Circle().stroke(LanternPalette.actions, lineWidth: line)
            Circle()
                .trim(from: 0, to: max(0.005, fraction))
                .stroke(fraction >= 0.85 ? PopoverPalette.critical : PopoverPalette.brand,
                        style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(session.percentText)
                    .font(BrandFonts.sans(size * 0.23, weight: .heavy))
                    .tracking(-0.8)
                if size >= 110 {
                    Text("of this session")
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(LanternPalette.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.percentText) of this session used")
    }
}

/// The Dashboard's head: a band of the scene's cream on its ink horizon. The session ring on the
/// left; beside it what it is, the pace and the reset over two lines, the rate, and chips for the
/// streak and the week's cap. Shorter than a feature's scene, so the figures start high.
struct DashboardHeader: View {
    var session: DashboardSession?
    /// Drawn where the ring goes when there is no session: the Leaderboard's podium.
    var leading: AnyView?
    /// "SESSION · MAX 5X", "TODAY".
    let overline: String
    let top: String
    let accent: String
    var detail: String?
    /// Under the detail: a countdown, chips of facts.
    var extra: AnyView?
    var streak: Int = 0
    var weekPercent: Double?

    var body: some View {
        HStack(alignment: .center, spacing: 26) {
            if let session {
                DashboardSessionRing(session: session, size: 132)
            } else if let leading {
                leading
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(overline)
                    .font(BrandFonts.mono(11, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(PopoverPalette.brandText)
                (Text(top + "\n") + Text(accent).foregroundColor(PopoverPalette.brand))
                    .font(BrandFonts.sans(30, weight: .heavy))
                    .tracking(-0.9)
                    .lineSpacing(-2)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .lineLimit(1)
                }
                if let extra { extra.padding(.top, 2) }
                if streak > 0 || weekPercent != nil {
                    HStack(spacing: 6) {
                        if streak > 0 { chip("Day \(streak)", flame: true) }
                        if let weekPercent { chip("Week \(Int(weekPercent.rounded()))% used") }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .padding(.top, 44)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LanternPalette.ground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LanternPalette.ink).frame(height: 1.5).accessibilityHidden(true)
        }
        .foregroundStyle(LanternPalette.text)
    }

    private func chip(_ text: String, flame: Bool = false) -> some View {
        HStack(spacing: 5) {
            if flame {
                Image(systemName: "flame.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brand)
                    .accessibilityHidden(true)
            }
            Text(text).font(BrandFonts.sans(12.5, weight: .semibold))
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(LanternPalette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(LanternPalette.cardLine))
    }
}

/// Today's figures in one card: four columns split by hairlines, each with its figure, its name
/// and one line of context in the same place; the rest of the day along the foot.
struct DashboardTodayPanel: View {
    struct Column: Identifiable {
        var id: String { label }
        let label: String
        let value: String?
        /// How today compares with the week, as a share (0.05 is 5% up); shown in place of `note`.
        var change: Double?
        var note: String?
    }

    let columns: [Column]
    /// "3h 7m active", "6 sessions", ...; empty leaves the foot out.
    let tallies: [(figure: String, word: String)]
    var rate: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    if index > 0 {
                        Rectangle().fill(LanternPalette.cardLine).frame(width: 1).padding(.vertical, 2)
                    }
                    cell(column)
                        .padding(.leading, index > 0 ? 16 : 0)
                        .padding(.trailing, 8)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .fixedSize(horizontal: false, vertical: true)

            if !tallies.isEmpty || rate != nil {
                Rectangle().fill(LanternPalette.cardLine).frame(height: 1)
                HStack(spacing: 16) {
                    ForEach(tallies, id: \.word) { tally in
                        Text("\(Text(tally.figure).font(BrandFonts.sans(13, weight: .bold)).foregroundColor(LanternPalette.text)) \(tally.word)")
                    }
                    Spacer(minLength: 0)
                    if let rate { Text(rate) }
                }
                .font(BrandFonts.sans(13))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
            }
        }
        .lanternGroup()
    }

    private func cell(_ column: Column) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(column.label)
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
            if let value = column.value {
                DashboardFigure(value: value, label: "").fixedSize(horizontal: false, vertical: true)
                    .frame(height: 30, alignment: .topLeading)
            } else {
                LanternSkeleton(width: 58, height: 22).padding(.vertical, 4)
            }
            context(column)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(column))
    }

    @ViewBuilder
    private func context(_ column: Column) -> some View {
        if let change = column.change {
            HStack(spacing: 4) {
                if abs(change) >= 0.005 {
                    Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(abs(change) >= 0.005 ? "\(DashboardCompare.chip(change)) on your week" : "as usual")
            }
            .font(BrandFonts.sans(12, weight: .semibold))
            .foregroundStyle(LanternPalette.text)
            .lineLimit(1)
            .help("Today against your average over the days before it this week")
        } else {
            Text(column.note ?? " ")
                .font(BrandFonts.sans(12))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
        }
    }

    private func spoken(_ column: Column) -> String {
        var text = "\(column.label), \(column.value ?? "loading")"
        if let change = column.change, abs(change) >= 0.005 {
            text += ", \(DashboardCompare.chip(change)) \(change > 0 ? "up" : "down") on your week"
        } else if let note = column.note {
            text += ", \(note)"
        }
        return text
    }
}

/// The week's tokens across the card's whole width: a bar a day, today in the brand colour, the
/// daily average as a dashed line, each day named underneath, the figure over today and the peak.
struct DashboardWeekBars: View {
    let days: [SevenDayBurn.Day]
    static let height: CGFloat = 132
    /// The other days: quiet on the light card, and light enough to see on the dark one.
    static let bar = Color(nsColor: PopoverPalette.dynamic(light: 0xE8E0D6, dark: 0x4A4039))

    var body: some View {
        let values = days.map(\.tokens)
        let fractions = DashboardWeek.fractions(values)
        let todayIndex = days.lastIndex { $0.isToday() } ?? days.count - 1
        let peak = values.max() ?? 0
        let peakIndex = peak > 0 ? values.lastIndex(of: peak) : nil
        let chart = Self.height - 34
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(days.indices, id: \.self) { i in
                        VStack(spacing: 4) {
                            Text(i == todayIndex || i == peakIndex ? SevenDayBurn.formatTokens(days[i].tokens) : " ")
                                .font(BrandFonts.mono(10.5, weight: i == todayIndex ? .bold : .regular))
                                .foregroundStyle(i == todayIndex ? PopoverPalette.brandText : LanternPalette.secondary)
                                .lineLimit(1)
                                .fixedSize()
                            RoundedRectangle(cornerRadius: 5)
                                .fill(i == todayIndex ? PopoverPalette.brand : Self.bar)
                                .frame(height: max(4, chart * fractions[i]))
                        }
                        .frame(maxWidth: .infinity, alignment: .bottom)
                        .help("\(days[i].longLabel): \(SevenDayBurn.formatTokens(days[i].tokens)) tokens")
                    }
                }
                if let average = DashboardWeek.averageFraction(values) {
                    Line()
                        .stroke(LanternPalette.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .frame(height: 1)
                        .padding(.bottom, chart * average)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: chart + 18, alignment: .bottom)
            HStack(spacing: 10) {
                ForEach(days.indices, id: \.self) { i in
                    Text(days[i].weekdayInitial)
                        .font(BrandFonts.mono(10.5, weight: i == todayIndex ? .bold : .regular))
                        .foregroundStyle(i == todayIndex ? PopoverPalette.brandText : LanternPalette.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map { "\($0.longLabel) \(SevenDayBurn.formatTokens($0.tokens))" }.joined(separator: ", "))
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}
