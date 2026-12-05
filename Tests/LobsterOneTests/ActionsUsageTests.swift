import Testing
import Foundation
@testable import LobsterOne

private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

private func line(_ repo: String, _ sku: String, minutes: Double, gross: Double, net: Double,
                  unit: String = "Minutes") -> ActionsUsageLine {
    ActionsUsageLine(product: "actions", sku: sku, quantity: minutes, unitType: unit,
                     grossAmount: gross, discountAmount: gross - net, netAmount: net, repositoryName: repo)
}

/// A month where the free $12 ran out: one public repository, and private ones billed past it.
private let overLines = [
    line("mac-app", "Actions macOS 3-core", minutes: 425, gross: 26.35, net: 23.66),
    line("open-source", "Actions macOS 3-core", minutes: 197, gross: 12.21, net: 0),
    line("open-source", "Actions Linux", minutes: 8, gross: 0.05, net: 0),
    line("backend", "Actions Linux", minutes: 277, gross: 1.66, net: 0.53),
    line("site", "Actions Linux", minutes: 131, gross: 0.79, net: 0.61),
    line("backend", "Actions storage", minutes: 3, gross: 0.4, net: 0.4, unit: "GigabyteHours"),
]

private func org(_ lines: [ActionsUsageLine], plan: String? = "free", budget: ActionsBudget? = nil,
                 lastMonth: Double = 0) -> ActionsOrgUsage {
    ActionsOrgUsage(org: "acme", plan: plan, repos: ActionsMath.repos(lines, publicRepos: ["open-source"]),
                    lastMonthBilled: lastMonth, budget: budget)
}

private let money: (Double) -> String = { CostFormat.money($0, currency: "USD") }

// MARK: - The figures

@Test func repositoriesAreSummedAndTheBiggestComesFirst() {
    let repos = ActionsMath.repos(overLines, publicRepos: ["open-source"])
    #expect(repos.map(\.name) == ["mac-app", "open-source", "backend", "site"])
    let open = repos[1]
    #expect(open.isPublic)
    #expect(open.minutes == 205)
    #expect(open.runner == "macOS")
    #expect(repos[2].runner == "Linux")
    // Storage is not minutes and stays out.
    #expect(repos[2].minutes == 277)
}

@Test func publicRepositoriesNeverDrawOnTheAllowance() {
    let usage = org(overLines)
    #expect(abs(usage.billed - 24.80) < 0.001)
    #expect(abs(usage.allowanceUsed - 4.0) < 0.001)
    #expect(usage.allowance == 12)
}

@Test func theAllowanceFollowsThePlan() {
    #expect(org([], plan: "free").allowance == 12)
    #expect(org([], plan: "Team").allowance == 18)
    #expect(org([], plan: "enterprise").allowance == nil)
    #expect(org([], plan: nil).allowance == nil)
}

@Test func insideTheAllowanceTheBarIsTheAllowance() throws {
    let usage = org([line("backend", "Actions Linux", minutes: 100, gross: 3, net: 0)])
    let meter = try #require(usage.meter(forecast: 6))
    #expect(meter == ActionsMeter(spent: 0.25, pace: 0.5, allowanceMark: nil))
    // Heading past it, the bar stretches and a tick marks where the free part ends.
    let past = try #require(usage.meter(forecast: 24))
    #expect(past == ActionsMeter(spent: 0.125, pace: 1, allowanceMark: 0.5))
}

@Test func onceBilledTheBarRunsOnToTheBudget() throws {
    let lines = [line("mac-app", "Actions macOS 3-core", minutes: 600, gross: 36, net: 24)]
    let usage = org(lines, budget: ActionsBudget(amount: 36, stopsUsage: true))
    let meter = try #require(usage.meter(forecast: nil))
    #expect(meter == ActionsMeter(spent: 0.75, pace: 0.75, allowanceMark: 0.25))
    #expect(abs(usage.budgetFraction! - 2.0 / 3) < 0.0001)
}

@Test func thePaceLineSaysTheMostPressingThing() {
    let small = org([line("backend", "Actions Linux", minutes: 100, gross: 3, net: 0)])
    #expect(ActionsUsageCard.paceLine(small, forecast: 6, money: money)?.text == "On pace for $6.00, inside the free allowance")
    let heading = ActionsUsageCard.paceLine(small, forecast: 20, money: money)
    #expect(heading?.text == "On pace for $20.00, past the free $12.00")
    #expect(heading?.warns == true)
    // Too early in the month for a pace, and nothing billed last month: nothing to say.
    #expect(ActionsUsageCard.paceLine(small, forecast: nil, money: money) == nil)

    let billed = [line("mac-app", "Actions macOS 3-core", minutes: 600, gross: 37.79, net: 25.79)]
    let near = org(billed, budget: ActionsBudget(amount: 30, stopsUsage: true))
    #expect(ActionsUsageCard.paceLine(near, forecast: 40, money: money)?.text == "$4.21 left before runs are blocked")
    // A budget that only alerts blocks nothing.
    let alertOnly = org(billed, budget: ActionsBudget(amount: 30, stopsUsage: false), lastMonth: 9.5)
    #expect(ActionsUsageCard.paceLine(alertOnly, forecast: 40, money: money)?.text == "Last month $9.50 billed")
}

@Test func minutesAndTheResetDayReadPlainly() {
    #expect(ActionsMath.minutes(1401.4) == "1,401 min")
    #expect(ActionsMath.resetDay(month: "2026-12", locale: Locale(identifier: "en_US")) == "Jan 1")
    #expect(ActionsMath.runner(sku: "Actions Windows 4-core") == "Windows")
    #expect(ActionsMath.runner(sku: "Something new") == nil)
}

// MARK: - Reading GitHub

private final class FakeGitHub: GitHubReading, @unchecked Sendable {
    var answers: [String: Result<String, ActionsError>] = [:]
    private(set) var asked: [String] = []
    func get(_ path: String) async throws -> Data {
        asked.append(path)
        guard let answer = answers[path] else { throw ActionsError.noOrganizations }
        return Data(try answer.get().utf8)
    }
}

private let usageJSON = #"""
{"usageItems":[
 {"date":"2026-12-01T06:19:43Z","product":"actions","sku":"Actions macOS 3-core","quantity":71.0,"unitType":"Minutes","pricePerUnit":0.062,"grossAmount":4.402,"discountAmount":4.402,"netAmount":0.0,"organizationName":"acme","repositoryName":"open-source"},
 {"date":"2026-12-01T21:35:04Z","product":"actions","sku":"Actions Linux","quantity":4.0,"unitType":"Minutes","pricePerUnit":0.006,"grossAmount":0.024,"discountAmount":0.024,"netAmount":0.0,"organizationName":"acme","repositoryName":"backend"},
 {"date":"2026-12-01T00:00:00Z","product":"copilot","sku":"Copilot Business","quantity":1.0,"unitType":"UserMonths","pricePerUnit":19,"grossAmount":19,"discountAmount":0,"netAmount":19,"organizationName":"acme"}
]}
"""#

private func github(orgs: String = #"[{"login":"acme"}]"#) -> FakeGitHub {
    let api = FakeGitHub()
    api.answers["/user/orgs?per_page=100"] = .success(orgs)
    api.answers["/organizations/acme/settings/billing/usage?year=2026&month=12"] = .success(usageJSON)
    api.answers["/organizations/acme/settings/billing/usage?year=2026&month=11"] = .success(#"{"usageItems":[]}"#)
    api.answers["/organizations/acme/settings/billing/budgets"] = .success(
        #"{"budgets":[{"budget_product_sku":"ai_credits","budget_scope":"organization","budget_amount":20,"prevent_further_usage":true},{"budget_product_sku":"actions","budget_scope":"organization","budget_amount":30,"prevent_further_usage":true}]}"#)
    api.answers["/orgs/acme"] = .success(#"{"login":"acme","plan":{"name":"free"}}"#)
    api.answers["/orgs/acme/repos?type=public&per_page=100"] = .success(#"[{"name":"open-source"}]"#)
    return api
}

private let december = date("2026-12-05T10:00:00Z")

@Test func oneOrganizationIsReadWithItsBudgetPlanAndPublicRepositories() async throws {
    let snapshot = try await ActionsFetcher(api: github()).fetch(now: december)
    #expect(snapshot.month == "2026-12")
    let acme = try #require(snapshot.orgs.first)
    #expect(acme.budget == ActionsBudget(amount: 30, stopsUsage: true))
    #expect(acme.allowance == 12)
    #expect(acme.repos.map(\.name) == ["open-source", "backend"])
    #expect(acme.repos[0].isPublic)
    #expect(abs(acme.allowanceUsed - 0.024) < 0.0001)
    #expect(acme.billed == 0)
}

@Test func anOrganizationWhoseBillingIsNotOursIsLeftOut() async throws {
    // "partner" answers nothing: the fake refuses it, as GitHub does a plain member.
    let api = github(orgs: #"[{"login":"partner"},{"login":"acme"}]"#)
    let snapshot = try await ActionsFetcher(api: api).fetch(now: december)
    #expect(snapshot.orgs.map(\.org) == ["acme"])
}

@Test func noReadableOrganizationIsSaidAsSuch() async {
    let api = github(orgs: #"[{"login":"partner"}]"#)
    await #expect(throws: ActionsError.noOrganizations) { try await ActionsFetcher(api: api).fetch(now: december) }
    let none = github(orgs: "[]")
    await #expect(throws: ActionsError.noOrganizations) { try await ActionsFetcher(api: none).fetch(now: december) }
}

@Test func anOrganizationThatNeverRanActionsShowsNoCard() async throws {
    let api = github()
    api.answers["/organizations/acme/settings/billing/usage?year=2026&month=12"] = .success(#"{"usageItems":[]}"#)
    let snapshot = try await ActionsFetcher(api: api).fetch(now: december)
    #expect(snapshot.orgs.isEmpty)
    // Nothing more was asked about it.
    #expect(!api.asked.contains("/orgs/acme"))
}

@Test func aRefusedBudgetStillLeavesTheUsage() async throws {
    let api = github()
    api.answers["/organizations/acme/settings/billing/budgets"] = nil
    api.answers["/orgs/acme/repos?type=public&per_page=100"] = nil
    let acme = try #require(try await ActionsFetcher(api: api).fetch(now: december).orgs.first)
    #expect(acme.budget == nil)
    #expect(acme.repos.allSatisfy { !$0.isPublic })
}

@Test func aNameThatIsNotALoginNeverReachesAPath() async {
    let api = github(orgs: #"[{"login":"acme/../../user"},{"login":"a b"},{"login":""}]"#)
    _ = try? await ActionsFetcher(api: api).fetch(now: december)
    #expect(api.asked == ["/user/orgs?per_page=100"])
    #expect(ActionsFetcher.isLogin("OnSilent-Pty-Ltd"))
}

@Test func januaryLooksBackToDecember() async throws {
    let api = FakeGitHub()
    api.answers["/user/orgs?per_page=100"] = .success(#"[{"login":"acme"}]"#)
    api.answers["/organizations/acme/settings/billing/usage?year=2027&month=1"] = .success(#"{"usageItems":[]}"#)
    api.answers["/organizations/acme/settings/billing/usage?year=2026&month=12"] = .success(usageJSON)
    let acme = try #require(try await ActionsFetcher(api: api).fetch(now: date("2027-01-02T00:30:00Z")).orgs.first)
    #expect(acme.repos.isEmpty)
}

// MARK: - The gh command

private final class FakeProcess: AWSProcessRunning, @unchecked Sendable {
    var result = AWSProcessResult(exitCode: 0, stdout: Data("[]".utf8), stderr: "", timedOut: false)
    private(set) var calls: [(executable: String, arguments: [String])] = []
    func run(executable: String, arguments: [String], environment: [String: String]?,
             timeout: TimeInterval) async throws -> AWSProcessResult {
        calls.append((executable, arguments))
        return result
    }
}

@Test func ghIsOnlyEverAskedToRead() async throws {
    let process = FakeProcess()
    let cli = GitHubCLI(runner: process, locate: { "/opt/homebrew/bin/gh" })
    _ = try await cli.get("/user/orgs?per_page=100")
    #expect(process.calls.count == 1)
    #expect(process.calls[0].executable == "/opt/homebrew/bin/gh")
    #expect(process.calls[0].arguments == ["api", "--method", "GET", "-H", "X-GitHub-Api-Version: 2022-11-28", "/user/orgs?per_page=100"])
}

@Test func aMissingGhIsSaidAsSuch() async {
    let cli = GitHubCLI(runner: FakeProcess(), locate: { nil })
    await #expect(throws: ActionsError.cliMissing) { try await cli.get("/user/orgs") }
}

@Test func ghFailuresAreToldApart() {
    #expect(GitHubCLI.explain(exitCode: 4, stderr: "To get started with GitHub CLI, please run:  gh auth login") == .needsSignIn)
    #expect(GitHubCLI.explain(exitCode: 1, stderr: "gh: Bad credentials (HTTP 401)") == .needsSignIn)
    #expect(GitHubCLI.explain(exitCode: 1, stderr: "gh: Not Found (HTTP 404)") == .noOrganizations)
    #expect(GitHubCLI.explain(exitCode: 1, stderr: "error connecting to api.github.com") == .network)
    #expect(GitHubCLI.explain(exitCode: 1, stderr: " odd ") == .other("odd"))
    #expect(GitHubCLI.environment(base: [:])["GH_PROMPT_DISABLED"] == "1")
}

// MARK: - The monitor

private final class Clock: @unchecked Sendable { var now: Date; init(_ now: Date) { self.now = now } }

@MainActor
private struct Rig {
    let api = github()
    let clock = Clock(december)
    let defaults: UserDefaults
    let cache: URL
    let monitor: ActionsMonitor

    init(enabled: Bool = true) {
        let suite = "actions-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.set(enabled, forKey: ActionsMonitor.enabledKey)
        cache = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).json")
        let clock = clock
        monitor = ActionsMonitor(api: api, defaults: defaults, cacheURL: cache, now: { clock.now })
    }

    var usageReads: Int { api.asked.filter { $0 == "/user/orgs?per_page=100" }.count }
}

@MainActor @Test func nothingIsAskedOfGitHubUntilSwitchedOn() async {
    let rig = Rig(enabled: false)
    await rig.monitor.menuOpened()
    await rig.monitor.refreshNow()
    #expect(rig.api.asked.isEmpty)
    #expect(rig.monitor.orgs.isEmpty)
}

@MainActor @Test func openingThePageAsksAtMostEveryQuarterHour() async {
    let rig = Rig()
    await rig.monitor.menuOpened()
    #expect(rig.usageReads == 1)
    #expect(rig.monitor.orgs.map(\.org) == ["acme"])
    rig.clock.now += 14 * 60
    await rig.monitor.menuOpened()
    #expect(rig.usageReads == 1)
    rig.clock.now += 2 * 60
    await rig.monitor.menuOpened()
    #expect(rig.usageReads == 2)
}

@MainActor @Test func theFiguresAreCachedPrivatelyAndForgottenWhenSwitchedOff() async throws {
    let rig = Rig()
    await rig.monitor.refreshNow()
    let attributes = try FileManager.default.attributesOfItem(atPath: rig.cache.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    // A new launch reads them back without asking GitHub.
    let clock = rig.clock
    let again = ActionsMonitor(api: FakeGitHub(), defaults: rig.defaults, cacheURL: rig.cache, now: { clock.now })
    #expect(again.orgs.map(\.org) == ["acme"])

    rig.monitor.isEnabled = false
    #expect(rig.monitor.snapshot == nil)
    #expect(!FileManager.default.fileExists(atPath: rig.cache.path))
    #expect(rig.defaults.bool(forKey: ActionsMonitor.enabledKey) == false)
}

@MainActor @Test func lastMonthsReadingIsNotShownAsThisMonths() async {
    let rig = Rig()
    await rig.monitor.refreshNow()
    rig.clock.now = date("2027-01-01T00:05:00Z")
    #expect(rig.monitor.orgs.isEmpty)
}

@MainActor @Test func aFailureIsKeptForThePageToExplain() async {
    let rig = Rig()
    rig.api.answers["/user/orgs?per_page=100"] = .failure(.needsSignIn)
    await rig.monitor.refreshNow()
    #expect(rig.monitor.error == .needsSignIn)
    #expect(ActionsErrorCopy.describe(.needsSignIn).command == "gh auth login")
}
