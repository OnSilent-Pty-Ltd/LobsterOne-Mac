import AppKit
import SwiftUI

/// How tall the GitHub Actions section stands, so the AWS list above it can give way.
struct ActionsSectionHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The Infra page's GitHub Actions part: a card per organization that ran Actions this month
/// or last. Shows nothing at all until there is something to say, unless `showsEmpty`.
struct ActionsUsageSection: View {
    @ObservedObject var monitor: ActionsMonitor
    let now: Date
    let perform: (StatusBarController.PopoverAction) -> Void
    /// Say so when there is no usage, for when this is the whole page.
    var showsEmpty = false
    @State private var expandedOrg: String?
    @State private var copiedCommand = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let hPad: CGFloat = 14

    init(monitor: ActionsMonitor, now: Date, perform: @escaping (StatusBarController.PopoverAction) -> Void,
         showsEmpty: Bool = false, expandedOrg: String? = nil) {
        self.monitor = monitor
        self.now = now
        self.perform = perform
        self.showsEmpty = showsEmpty
        self._expandedOrg = State(initialValue: expandedOrg)
    }

    var body: some View {
        let orgs = monitor.orgs
        VStack(alignment: .leading, spacing: 12) {
            ForEach(orgs) { org in
                ActionsUsageCard(usage: org, title: orgs.count > 1 ? org.org : "GitHub Actions",
                                 month: CostMath.month(now), now: now, isRefreshing: monitor.isRefreshing,
                                 isExpanded: expandedOrg == org.id,
                                 toggle: {
                                     withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                         expandedOrg = expandedOrg == org.id ? nil : org.id
                                     }
                                 })
            }
            if let error = monitor.error {
                errorBox(ActionsErrorCopy.describe(error))
            } else if orgs.isEmpty, showsEmpty {
                emptyLine
            }
        }
        .background(GeometryReader { geo in
            Color.clear.preference(key: ActionsSectionHeight.self, value: geo.size.height)
        })
    }

    private var emptyLine: some View {
        Group {
            if monitor.isRefreshing || monitor.snapshot == nil {
                LanternLoader(label: "Fetching GitHub Actions usage")
            } else {
                Text("No GitHub Actions minutes this month or last.")
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .padding(.horizontal, hPad)
    }

    private func errorBox(_ info: ActionsErrorCopy.Info) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(info.title)
                    .font(BrandFonts.sans(14, weight: .semibold))
                Text(info.detail)
                    .font(BrandFonts.sans(12.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let command = info.command {
                HStack(spacing: 8) {
                    Text(command)
                        .font(BrandFonts.mono(11.5))
                        .foregroundStyle(PopoverPalette.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copiedCommand = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedCommand = false
                        }
                    } label: {
                        LineGlyph(data: copiedCommand ? HorizonGlyphs.check : HorizonGlyphs.copy, size: 14, lineWidth: 2)
                            .foregroundStyle(copiedCommand ? PopoverPalette.successText : PopoverPalette.text)
                            .frame(width: 26, height: 26)
                            .background(PopoverPalette.warningBackground, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(copiedCommand ? "Copied" : "Copy the command")
                    .accessibilityLabel(copiedCommand ? "Copied" : "Copy the command")
                }
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .padding(.vertical, 4)
                .frame(minHeight: 32)
                .background(PopoverPalette.background, in: RoundedRectangle(cornerRadius: 8))
            }
            if let link = info.link {
                Button { perform(.openURL(link)) } label: {
                    HStack(spacing: 4) {
                        Text("How to install it")
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(BrandFonts.sans(13, weight: .semibold))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(PopoverPalette.warningText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PopoverPalette.warningBackground, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, hPad)
    }
}

/// One organization's Actions month: what is billed, how much of the free allowance is gone,
/// and on click the repositories behind it.
struct ActionsUsageCard: View {
    let usage: ActionsOrgUsage
    let title: String
    let month: String
    let now: Date
    var isRefreshing = false
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var hovering = false

    /// From this share of the budget on, the card says how little is left.
    static let budgetWarning = 0.8

    private func money(_ amount: Double) -> String { CostFormat.money(amount, currency: "USD") }
    private var monthName: String { CostFormat.monthName(month) ?? "This month" }
    private var forecast: Double? { CostMath.forecast(monthToDate: usage.counted, now: now) }
    private var nearBudget: Bool { (usage.budgetFraction ?? 0) >= Self.budgetWarning }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) { summary }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.spoken(usage, title: title, forecast: forecast))
                .accessibilityHint(isExpanded ? "Hides the repositories" : "Shows the repositories")
            if isExpanded {
                Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                repoList.transition(.opacity)
            }
        }
        .lanternGroup()
        .onHover { hovering = $0 }
        .padding(.horizontal, 14)
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("\(title) · \(monthName)")
                    .font(BrandFonts.sans(14))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                LineGlyph(data: HorizonGlyphs.chevronDown, size: 12, lineWidth: 2.2)
                    .foregroundStyle(PopoverPalette.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .opacity(hovering || isExpanded ? 1 : 0.5)
                Spacer(minLength: 4)
                if isRefreshing { LanternDots(size: 5) }
            }
            .frame(height: 18)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(money(usage.billed))
                    .font(BrandFonts.sans(25, weight: .semibold))
                Text("billed")
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer(minLength: 0)
                if let fraction = usage.budgetFraction, usage.billed > 0 {
                    Text("\(CostFormat.percent(fraction)) of budget")
                        .font(BrandFonts.sans(12, weight: .semibold))
                        .foregroundStyle(nearBudget ? PopoverPalette.brandText : PopoverPalette.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(nearBudget ? PopoverPalette.blush : PopoverPalette.background, in: Capsule())
                }
            }
            .lineLimit(1)
            .padding(.top, 4)

            if let meter = usage.meter(forecast: forecast) {
                ActionsMeterBar(meter: meter)
                    .padding(.top, 10)
            }

            HStack(spacing: 8) {
                Self.allowanceText(usage, money: money)
                Spacer(minLength: 8)
                Self.limitText(usage, month: month, money: money)
            }
            .font(BrandFonts.sans(12.5))
            .foregroundStyle(PopoverPalette.secondary)
            .lineLimit(1)
            .padding(.top, 8)

            if let line = Self.paceLine(usage, forecast: forecast, money: money) {
                Text(line.text)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(line.warns ? PopoverPalette.brandText : PopoverPalette.secondary)
                    .lineLimit(1)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Left under the bar: how much of the free allowance is gone.
    static func allowanceText(_ usage: ActionsOrgUsage, money: (Double) -> String) -> Text {
        let strong = PopoverPalette.text
        guard let allowance = usage.allowance else {
            return Text(ActionsMath.minutes(usage.minutes)).fontWeight(.semibold).foregroundColor(strong) + Text(" this month")
        }
        if usage.billed > 0 { return Text("\(money(allowance)) free used up") }
        return Text(money(usage.allowanceUsed)).fontWeight(.semibold).foregroundColor(strong) + Text(" of \(money(allowance)) free")
    }

    /// Right under the bar: where the money stops once it is being billed, else when the
    /// allowance starts again.
    static func limitText(_ usage: ActionsOrgUsage, month: String, money: (Double) -> String) -> Text {
        if usage.billed > 0, let budget = usage.budget {
            return Text(budget.stopsUsage ? "Runs stop at " : "Budget ")
                + Text(money(budget.amount)).fontWeight(.semibold).foregroundColor(PopoverPalette.text)
        }
        return Text(ActionsMath.resetDay(month: month).map { "Resets \($0)" } ?? "")
    }

    /// The one line under the captions: the most pressing thing about where the month is going.
    static func paceLine(_ usage: ActionsOrgUsage, forecast: Double?,
                         money: (Double) -> String) -> (text: String, warns: Bool)? {
        if let budget = usage.budget, budget.stopsUsage, (usage.budgetFraction ?? 0) >= budgetWarning {
            let left = max(0, budget.amount - usage.billed)
            return ("\(money(left)) left before runs are blocked", true)
        }
        if usage.billed <= 0, let allowance = usage.allowance, let forecast {
            return forecast > allowance
                ? ("On pace for \(money(forecast)), past the free \(money(allowance))", true)
                : ("On pace for \(money(forecast)), inside the free allowance", false)
        }
        if usage.lastMonthBilled > 0 {
            return ("Last month \(money(usage.lastMonthBilled)) billed", false)
        }
        return nil
    }

    static func spoken(_ usage: ActionsOrgUsage, title: String, forecast: Double?) -> String {
        let money = { CostFormat.money($0, currency: "USD") }
        var parts = ["\(title), \(money(usage.billed)) billed"]
        if let allowance = usage.allowance {
            parts.append("\(money(usage.allowanceUsed)) of the free \(money(allowance)) used")
        }
        if let line = paceLine(usage, forecast: forecast, money: money) { parts.append(line.text) }
        return parts.joined(separator: ", ")
    }

    // MARK: Repositories

    private var repoList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(usage.repos.enumerated()), id: \.element.id) { index, repo in
                    if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                    row(repo)
                }
                if usage.repos.isEmpty {
                    Text("No runs yet this month.")
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 150)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ repo: ActionsRepoUsage) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(repo.name)
                .font(BrandFonts.sans(13.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let runner = repo.runner { tag(runner) }
            if repo.isPublic { tag("public") }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(repo.isPublic && repo.net <= 0 ? "Free" : money(repo.gross))
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                    .foregroundStyle(repo.isPublic && repo.net <= 0 ? PopoverPalette.successText : PopoverPalette.text)
                Text(ActionsMath.minutes(repo.minutes))
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(BrandFonts.sans(11))
            .foregroundStyle(PopoverPalette.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(PopoverPalette.lineStrong))
            .fixedSize()
    }
}

/// What counts so far, the pace to month end in a paler tone, and a tick where the free
/// allowance ends when the bar runs past it.
struct ActionsMeterBar: View {
    let meter: ActionsMeter
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(PopoverPalette.track)
                segment(meter.pace, of: width).fill(PopoverPalette.bar)
                segment(meter.spent, of: width).fill(PopoverPalette.brand)
            }
            .frame(height: height)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if let at = meter.allowanceMark {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(PopoverPalette.text)
                        .frame(width: 2, height: height + 6)
                        .offset(x: (width * at - 1).rounded())
                }
            }
        }
        .frame(height: height + 6)
        .accessibilityHidden(true)
    }

    private func segment(_ fraction: Double, of width: CGFloat) -> some Shape {
        let length = fraction > 0 ? max(height, width * min(1, fraction)) : 0
        return Capsule().size(width: length, height: height)
    }
}
