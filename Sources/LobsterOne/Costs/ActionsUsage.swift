import Foundation

/// One repository's GitHub Actions minutes for the month. Amounts are GitHub's own: `gross`
/// at list price, `discount` what GitHub took off (the free allowance, or all of it for a
/// public repository), `net` what is billed.
nonisolated struct ActionsRepoUsage: Codable, Equatable, Identifiable, Sendable {
    let name: String
    /// The runner most of the money went on: "macOS", "Linux", "Windows", or nil when unknown.
    let runner: String?
    let isPublic: Bool
    let minutes: Double
    let gross: Double
    let discount: Double
    let net: Double

    var id: String { name }
}

/// The organization's own spending limit on Actions, when it has set one.
nonisolated struct ActionsBudget: Codable, Equatable, Sendable {
    let amount: Double
    /// GitHub stops runs at the amount, rather than only sending an alert.
    let stopsUsage: Bool
}

/// One organization's Actions usage this month, with last month's bill to compare.
nonisolated struct ActionsOrgUsage: Codable, Equatable, Identifiable, Sendable {
    let org: String
    /// The organization's GitHub plan ("free", "team", ...), which sets the free allowance.
    let plan: String?
    /// Biggest first.
    let repos: [ActionsRepoUsage]
    let lastMonthBilled: Double
    let budget: ActionsBudget?

    var id: String { org }

    var billed: Double { repos.reduce(0) { $0 + $1.net } }
    var minutes: Double { repos.reduce(0) { $0 + $1.minutes } }

    /// What GitHub includes each month, in dollars at list price. Nil where it isn't a fixed
    /// amount per organization: an enterprise pools its allowance across organizations.
    var allowance: Double? {
        switch plan?.lowercased() {
        case "free": 12
        case "team": 18
        default: nil
        }
    }

    /// How much of the allowance is gone. Public repositories run free and never draw on it.
    var allowanceUsed: Double {
        let used = repos.filter { !$0.isPublic }.reduce(0) { $0 + $1.discount }
        return allowance.map { min($0, used) } ?? used
    }

    /// Everything that counts: the allowance used plus what is billed on top.
    var counted: Double { allowanceUsed + billed }

    /// How much of the budget is spent (0.86 is 86%). Nil without a budget.
    var budgetFraction: Double? {
        guard let budget, budget.amount > 0 else { return nil }
        return billed / budget.amount
    }

    /// Where the card's bar is filled, where the pace reaches, and where the allowance ends.
    /// Inside the allowance the bar is the allowance; past it, the bar runs on to the budget.
    func meter(forecast: Double?) -> ActionsMeter? {
        let pace = max(forecast ?? counted, counted)
        if billed <= 0, let allowance {
            let scale = max(allowance, pace)
            return ActionsMeter(spent: counted / scale, pace: pace / scale,
                                allowanceMark: scale > allowance ? allowance / scale : nil)
        }
        let allowance = allowance ?? allowanceUsed
        let scale = max(allowance + (budget?.amount ?? 0), pace)
        guard scale > 0 else { return nil }
        return ActionsMeter(spent: counted / scale, pace: pace / scale,
                            allowanceMark: allowance > 0 && allowance < scale ? allowance / scale : nil)
    }
}

/// Fractions of the card's bar.
nonisolated struct ActionsMeter: Equatable, Sendable {
    let spent: Double
    let pace: Double
    let allowanceMark: Double?
}

/// One reading of every organization the GitHub login can see billing for. Cached on disk.
nonisolated struct ActionsSnapshot: Codable, Equatable, Sendable {
    let fetchedAt: Date
    /// The UTC month the figures cover, as "YYYY-MM".
    let month: String
    /// Only organizations that ran Actions this month or last.
    let orgs: [ActionsOrgUsage]
}

/// One line of GitHub's billing usage report.
nonisolated struct ActionsUsageLine: Decodable, Equatable, Sendable {
    let product: String
    let sku: String
    let quantity: Double
    let unitType: String
    let grossAmount: Double
    let discountAmount: Double
    let netAmount: Double
    let repositoryName: String?

    /// Storage is billed in gigabyte-hours and has its own allowance; the card is about minutes.
    var isActionsMinutes: Bool {
        product.lowercased() == "actions" && unitType.lowercased() == "minutes"
    }
}

nonisolated enum ActionsMath {
    /// "Actions macOS 3-core" reads "macOS".
    static func runner(sku: String) -> String? {
        let lower = sku.lowercased()
        if lower.contains("macos") { return "macOS" }
        if lower.contains("windows") { return "Windows" }
        if lower.contains("linux") { return "Linux" }
        return nil
    }

    /// The report's lines summed per repository, biggest spender first.
    static func repos(_ lines: [ActionsUsageLine], publicRepos: Set<String>) -> [ActionsRepoUsage] {
        let minutes = lines.filter(\.isActionsMinutes)
        return Dictionary(grouping: minutes) { $0.repositoryName ?? "" }
            .map { name, lines in
                let bySKU = Dictionary(grouping: lines, by: \.sku).mapValues { $0.reduce(0) { $0 + $1.grossAmount } }
                let top = bySKU.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
                return ActionsRepoUsage(
                    name: name.isEmpty ? "Other" : name,
                    runner: top.flatMap(runner(sku:)),
                    isPublic: publicRepos.contains(name),
                    minutes: lines.reduce(0) { $0 + $1.quantity },
                    gross: lines.reduce(0) { $0 + $1.grossAmount },
                    discount: lines.reduce(0) { $0 + $1.discountAmount },
                    net: lines.reduce(0) { $0 + $1.netAmount })
            }
            .sorted { ($0.gross, $0.minutes, $1.name) > ($1.gross, $1.minutes, $0.name) }
    }

    /// Whole minutes, as GitHub bills them: "401 min".
    static func minutes(_ value: Double) -> String {
        "\(Int(value.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))) min"
    }

    /// The first of next month, when the allowance starts again: "Jan 1".
    static func resetDay(month: String, locale: Locale = .current) -> String? {
        CostFormat.monthName(month, offset: 1, short: true, locale: locale).map { "\($0) 1" }
    }
}
