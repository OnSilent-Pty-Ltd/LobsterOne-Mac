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

/// The ring on the scene's horizon: how much of the session is used.
struct DashboardSessionRing: View {
    let session: DashboardSession
    var size: CGFloat = 150

    var body: some View {
        let fraction = session.percent / 100
        ZStack {
            Circle().stroke(LanternPalette.actions, lineWidth: 14)
            Circle()
                .trim(from: 0, to: max(0.005, fraction))
                .stroke(fraction >= 0.85 ? PopoverPalette.critical : PopoverPalette.brand,
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(session.percentText)
                    .font(BrandFonts.sans(34, weight: .heavy))
                    .tracking(-1)
                Text("of this session")
                    .font(BrandFonts.sans(11.5))
                    .foregroundStyle(LanternPalette.secondary)
            }
        }
        .frame(width: size, height: size)
        .padding(.bottom, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.percentText) of this session used")
    }
}

/// A chip on the scene: the streak, the weekly cap.
struct DashboardChip: View {
    let text: String
    var flame = false

    var body: some View {
        HStack(spacing: 5) {
            if flame {
                Image(systemName: "flame.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brand)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(BrandFonts.sans(12.5, weight: .semibold))
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(LanternPalette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(LanternPalette.cardLine))
    }
}

/// One of today's figures: its name, how it compares with the week, the figure, and its last
/// seven days as a line.
struct DashboardStat: View {
    let label: String
    let value: String
    var change: Double?
    var note: String?
    var trend: [Double] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let change {
                    HStack(spacing: 3) {
                        if abs(change) >= 0.005 {
                            Image(systemName: change > 0 ? "arrow.up" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text(DashboardCompare.chip(change))
                    }
                    .font(BrandFonts.sans(11.5, weight: .bold))
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(LanternPalette.actions, in: Capsule())
                    .help("Today against your average over the days before it this week")
                }
            }
            DashboardFigure(value: value, label: "")
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if trend.count >= 2 {
                    DashboardSparkline(values: trend)
                } else if let note {
                    Text(note)
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .lineLimit(1)
                } else {
                    Color.clear
                }
            }
            .frame(height: 22)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = "\(label), \(value)"
        if let change, abs(change) >= 0.005 {
            text += ", \(DashboardCompare.chip(change)) \(change > 0 ? "up" : "down") on your week"
        }
        if let note { text += ", \(note)" }
        return text
    }
}

/// Seven days as a line, today's end marked.
struct DashboardSparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let top = values.max() ?? 0
            let points = values.enumerated().map { i, v in
                CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
                        y: geo.size.height - 3 - (top > 0 ? CGFloat(v / top) * (geo.size.height - 6) : 0))
            }
            ZStack(alignment: .topLeading) {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(PopoverPalette.brand, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(PopoverPalette.brand).frame(width: 6, height: 6)
                        .position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
