import Foundation

nonisolated enum ActionsError: Error, Equatable, Sendable {
    /// The GitHub CLI isn't installed; it is the only way LobsterOne reads GitHub.
    case cliMissing
    /// `gh` has no login, or GitHub no longer accepts it.
    case needsSignIn
    /// The login works, but owns or manages the billing of no organization.
    case noOrganizations
    case network
    case other(String)
}

/// A read of one GitHub API path, as JSON.
nonisolated protocol GitHubReading: Sendable {
    func get(_ path: String) async throws -> Data
}

/// Reads GitHub through the `gh` CLI the person is already signed in to, so LobsterOne never
/// holds a GitHub token. Only ever sends GET requests.
nonisolated struct GitHubCLI: GitHubReading {
    /// Where Homebrew (Apple silicon, then Intel) and the official installer put it.
    static let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]

    let runner: any AWSProcessRunning
    var locate: (@Sendable () async -> String?)? = nil

    func get(_ path: String) async throws -> Data {
        guard let gh = await (locate ?? { await Self.locate(runner: runner) })() else { throw ActionsError.cliMissing }
        let result: AWSProcessResult
        do {
            result = try await runner.run(
                executable: gh,
                arguments: ["api", "--method", "GET", "-H", "X-GitHub-Api-Version: 2022-11-28", path],
                environment: Self.environment(), timeout: 20)
        } catch {
            throw ActionsError.cliMissing
        }
        if result.timedOut { throw ActionsError.network }
        guard result.exitCode == 0 else { throw Self.explain(exitCode: result.exitCode, stderr: result.stderr) }
        return result.stdout
    }

    /// GUI apps don't inherit the shell PATH, so check the usual places first, then ask a
    /// login shell. The shell command is a constant; no user input goes into it.
    static func locate(runner: any AWSProcessRunning,
                       isExecutable: @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                       shell: String? = ProcessInfo.processInfo.environment["SHELL"]) async -> String? {
        if let found = candidates.first(where: isExecutable) { return found }
        let shellPath = shell.flatMap { $0.hasPrefix("/") && isExecutable($0) ? $0 : nil } ?? "/bin/zsh"
        guard let result = try? await runner.run(executable: shellPath, arguments: ["-l", "-c", "command -v gh"],
                                                 environment: nil, timeout: 5),
              result.exitCode == 0, !result.timedOut else { return nil }
        let lines = String(decoding: result.stdout, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let last = lines.last.map({ $0.trimmingCharacters(in: .whitespaces) }),
              last.hasPrefix("/"), isExecutable(last) else { return nil }
        return last
    }

    /// The app's environment, set so `gh` can never stop to ask something or print colour.
    static func environment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        return env
    }

    /// `gh api` exits 4 with no login, and otherwise says "(HTTP 404)" on stderr.
    static func explain(exitCode: Int32, stderr: String) -> ActionsError {
        let lower = stderr.lowercased()
        if exitCode == 4 || lower.contains("gh auth login") || lower.contains("http 401") { return .needsSignIn }
        if lower.contains("http 403") || lower.contains("http 404") { return .noOrganizations }
        if ["error connecting", "dial tcp", "no such host", "timeout", "http 5"].contains(where: lower.contains) {
            return .network
        }
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .other(trimmed.count > 200 ? String(trimmed.prefix(200)) + "\u{2026}" : trimmed)
    }
}

/// Reads Actions usage for every organization the login may see billing for. Per organization:
/// this month's and last month's usage, then its budget, plan and public repositories. All
/// free, read-only calls.
nonisolated struct ActionsFetcher: Sendable {
    /// Enough for anyone, and a ceiling on how many `gh` runs one refresh can start.
    static let maxOrganizations = 10

    let api: any GitHubReading

    func fetch(now: Date) async throws -> ActionsSnapshot {
        let month = CostMath.month(now)
        let orgs = try await organizations()
        var readable = 0
        var usage: [ActionsOrgUsage] = []
        for org in orgs.prefix(Self.maxOrganizations) {
            do {
                if let found = try await read(org: org, now: now) { usage.append(found) }
                readable += 1
            } catch ActionsError.noOrganizations {
                // A member who isn't an owner or billing manager: not theirs to see.
                continue
            }
        }
        guard readable > 0 else { throw ActionsError.noOrganizations }
        return ActionsSnapshot(fetchedAt: now, month: month,
                               orgs: usage.sorted { ($0.counted, $1.org) > ($1.counted, $0.org) })
    }

    private func organizations() async throws -> [String] {
        struct Org: Decodable { let login: String }
        let data = try await api.get("/user/orgs?per_page=100")
        return ((try? JSONDecoder().decode([Org].self, from: data)) ?? []).map(\.login).filter(Self.isLogin)
    }

    /// GitHub logins are letters, digits and hyphens. Anything else never goes into a path.
    static func isLogin(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 39 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Nil when the organization ran no Actions minutes this month or last.
    private func read(org: String, now: Date) async throws -> ActionsOrgUsage? {
        let thisMonth = try await lines(org: org, date: now)
        let startOfMonth = CostMath.utc.date(from: CostMath.utc.dateComponents([.year, .month], from: now))!
        let lastMonth = try await lines(org: org, date: CostMath.utc.date(byAdding: .month, value: -1, to: startOfMonth)!)
        guard thisMonth.contains(where: \.isActionsMinutes) || lastMonth.contains(where: \.isActionsMinutes) else { return nil }

        // Each of these can be refused on its own; the card then says a little less.
        async let foundBudget = try? budget(org: org)
        async let foundPlan = try? plan(org: org)
        async let foundPublic = try? publicRepos(org: org)
        return ActionsOrgUsage(
            org: org, plan: await foundPlan,
            repos: ActionsMath.repos(thisMonth, publicRepos: await foundPublic ?? []),
            lastMonthBilled: lastMonth.filter(\.isActionsMinutes).reduce(0) { $0 + $1.netAmount },
            budget: await foundBudget)
    }

    private func lines(org: String, date: Date) async throws -> [ActionsUsageLine] {
        struct Report: Decodable { let usageItems: [ActionsUsageLine]? }
        let parts = CostMath.utc.dateComponents([.year, .month], from: date)
        let data = try await api.get("/organizations/\(org)/settings/billing/usage?year=\(parts.year!)&month=\(parts.month!)")
        do { return try JSONDecoder().decode(Report.self, from: data).usageItems ?? [] }
        catch { throw ActionsError.other("GitHub sent a usage report LobsterOne couldn't read.") }
    }

    private func budget(org: String) async throws -> ActionsBudget? {
        struct Page: Decodable {
            struct Budget: Decodable {
                let budget_product_sku: String?
                let budget_scope: String?
                let budget_amount: Double
                let prevent_further_usage: Bool?
            }
            let budgets: [Budget]
        }
        let data = try await api.get("/organizations/\(org)/settings/billing/budgets")
        let found = try JSONDecoder().decode(Page.self, from: data).budgets.first {
            $0.budget_product_sku?.lowercased() == "actions" && $0.budget_scope?.lowercased() == "organization"
        }
        return found.map { ActionsBudget(amount: $0.budget_amount, stopsUsage: $0.prevent_further_usage ?? false) }
    }

    private func plan(org: String) async throws -> String? {
        struct Org: Decodable { struct Plan: Decodable { let name: String }; let plan: Plan? }
        return try JSONDecoder().decode(Org.self, from: try await api.get("/orgs/\(org)")).plan?.name
    }

    /// The first hundred are plenty to tell which of the month's repositories ran free.
    private func publicRepos(org: String) async throws -> Set<String> {
        struct Repo: Decodable { let name: String }
        let data = try await api.get("/orgs/\(org)/repos?type=public&per_page=100")
        return Set(try JSONDecoder().decode([Repo].self, from: data).map(\.name))
    }
}
