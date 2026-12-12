#if DEBUG
import Foundation

/// The made-up account sample mode shows: Pierre, on Max 5x, eight days into a streak. The
/// figures follow the website's sample story where it has one; the rest is invented to agree
/// with it. Every name, path and figure here is fictional.
@MainActor
enum SampleFixtures {
    static let email = "pierre@example.com"
    static let plan = "Max 5x"
    /// Pierre's handle on the boards.
    static let handle = "pierre"
    /// The projects his agents work in. Nothing is ever there; the paths only have to read well.
    static let app = "/Users/pierre/Code/tidewater-app"
    static let api = "/Users/pierre/Code/tidewater-api"
    static let site = "/Users/pierre/Code/tidewater-site"

    // MARK: - Usage

    static let today = DashboardToday(tokens: 319_500, costUsd: 32.72, activeSeconds: 49 * 60, linesNet: 3_300,
                                      sessions: 2, commits: 3, prs: 1)

    /// Session 23%, resetting in 2h 14m; the week at 33%.
    static func quota(now: Date = Date()) -> QuotaState {
        var real = AnthropicQuotaState()
        real.source = .oauthAPI
        real.fiveHourPct = 23
        real.fiveHourResetsAt = now.addingTimeInterval(2 * 3600 + 14 * 60 + 30)
        real.sevenDayPct = 33
        real.sevenDayResetsAt = now.addingTimeInterval(4 * 86_400 + 6 * 3600)
        real.sonnetPct = 12
        real.subscriptionType = "claude_max"
        real.rateLimitTier = "default_claude_max_5x"
        real.lastUpdated = now
        let estimate = QuotaState(usedTokens: today.tokens, usedRequests: 0, limitRequests: 0, planTier: "max5",
                                  percentUsed: 23, lastUpdated: now.addingTimeInterval(-40), isOffline: false,
                                  offlineReason: "", hasQuota: true, tokensPerMinute: 6_500)
        return estimate.merging(anthropic: real)
    }

    /// Claude Code active, Codex connected and waiting, Mistral Vibe off.
    static func sources(now: Date = Date()) -> [SourceStatus] {
        [
            SourceStatus(id: "claude-code", displayName: "Claude Code", keyPrefix: "rc_7f3a92c1", lastSeenAt: now.addingTimeInterval(-40),
                         todayTokens: today.tokens, backendStatus: "active", isConfigured: true, percentUsed: 23),
            SourceStatus(id: "codex", displayName: "Codex", keyPrefix: "rc_c40e18b6", lastSeenAt: nil, todayTokens: 0,
                         backendStatus: "connected_no_data", isConfigured: true, percentUsed: 0),
            SourceStatus(id: "mistral-vibe", displayName: "Mistral Vibe", keyPrefix: nil, lastSeenAt: nil, todayTokens: 0,
                         backendStatus: nil, isConfigured: false, percentUsed: 0),
        ]
    }

    /// The last seven days, the same as the web app's sample data (lib/sample-data/fixtures.ts) on a
    /// Tuesday: 9.62M tokens and $981.27, about $0.10 per 1K tokens, today last.
    static func burn(now: Date = Date()) -> SevenDayBurn {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        let tokens = [1_925_387, 1_810_941, 1_758_066, 923_406, 760_278, 2_121_385, today.tokens]
        let costs = [196.39, 184.72, 179.32, 94.19, 77.55, 216.38, today.costUsd]
        let days = tokens.indices.map { i in
            SevenDayBurn.Day(date: formatter.string(from: now.addingTimeInterval(Double(i - 6) * 86_400)),
                             tokens: tokens[i], costUsd: costs[i])
        }
        return SevenDayBurn(bars: tokens, totalTokens: tokens.reduce(0, +), costUsd: costs.reduce(0, +), days: days)
    }

    // MARK: - Boards

    static let players = 2_034

    static func race(_ rows: [(rank: Int, name: String, value: Double)]) -> DashboardRace {
        let you = rows.first { $0.name == handle }?.rank
        return DashboardRace(yourRank: you, rows: rows.map { .init(rank: $0.rank, name: $0.name, value: $0.value, isYou: $0.name == handle) })
    }

    /// #1 in Active Time, ahead of sarah_codes; Lines Shipped #61, top 3%; Commits #152, top 7%.
    static let boards = DashboardBoards(
        todayRanks: [
            DashboardRank(metric: "active_seconds", value: today.activeSeconds, rank: 1, totalUsers: players, percentile: 1),
            DashboardRank(metric: "lines_net", value: Double(today.linesNet), rank: 61, totalUsers: players, percentile: 0.97),
            DashboardRank(metric: "commits", value: Double(today.commits), rank: 152, totalUsers: players, percentile: 0.93),
            DashboardRank(metric: "prs", value: Double(today.prs), rank: 418, totalUsers: players, percentile: 0.79),
        ],
        race: race([(1, "kai_builds", 9_870), (2, "sarah_codes", 8_440), (3, "dev_marco", 7_910), (4, "lena_r", 7_200),
                    (5, "tomasz", 6_950), (61, handle, Double(today.linesNet))]),
        weekRanks: [
            DashboardRank(metric: "lines_net", value: 14_200, rank: 88, totalUsers: 3_412, percentile: 0.97),
            DashboardRank(metric: "prs", value: 6, rank: 301, totalUsers: 3_412, percentile: 0.91),
            DashboardRank(metric: "commits", value: 19, rank: 140, totalUsers: 3_412, percentile: 0.96),
            DashboardRank(metric: "active_seconds", value: 61_200, rank: 12, totalUsers: 3_412, percentile: 0.99),
        ],
        personal: DashboardPersonal(currentStreak: 8, longestStreak: 21, bestLines: 6_420, bestPRs: 4,
                                    bestCommits: 17, bestActiveSeconds: 19_800))

    static let otherRaces: [String: DashboardRace] = [
        "active_seconds": race([(1, handle, today.activeSeconds), (2, "sarah_codes", 2_700), (3, "dev_marco", 2_280),
                                (4, "alex_k", 1_860), (5, "jun_w", 1_500)]),
        "commits": race([(1, "dev_marco", 31), (2, "kai_builds", 27), (3, "alex_k", 24), (4, "sarah_codes", 22),
                         (5, "noor_dev", 20), (152, handle, Double(today.commits))]),
        "prs": race([(1, "sarah_codes", 9), (2, "jun_w", 7), (3, "kai_builds", 6), (4, "lena_r", 6), (5, "tomasz", 5),
                     (418, handle, Double(today.prs))]),
    ]

    /// The popover's departure board: the people around you on each of today's boards,
    /// three above and three below, as the backend's /v1/leaderboard/daily is cut for it.
    static let nearYou: [String: DashboardRace] = [
        "active_seconds": DashboardRace(yourRank: 1, rows: DashboardRace.window(otherRaces["active_seconds"]!.rows + [
            .init(rank: 6, name: "noor_dev", value: 1_380, isYou: false),
            .init(rank: 7, name: "kai_builds", value: 1_260, isYou: false),
        ], span: DashboardDecode.nearYouSpan)),
        "lines_net": around(rank: 61, value: Double(today.linesNet), step: 40,
                            names: ["mika_s", "oskar_dev", "priya.n", "leo_ships", "hana_k", "felix_r"]),
        "commits": around(rank: 152, value: Double(today.commits), step: 1,
                          names: ["ana_b", "rui_codes", "sam_t", "ines_d", "yuki_m", "omar_h"]),
        "prs": around(rank: 418, value: Double(today.prs), step: 0,
                      names: ["jo_west", "elif_k", "marta_p", "ben_o", "zoe_l", "arjun_v"]),
    ]

    /// Seven rows with you in the middle: three names above you and three below, `step` apart.
    private static func around(rank: Int, value: Double, step: Double, names: [String]) -> DashboardRace {
        let above = (1...3).map { i in DashboardRace.Row(rank: rank - i, name: names[3 - i], value: value + Double(i) * step, isYou: false) }.reversed()
        let below = (1...3).map { i in DashboardRace.Row(rank: rank + i, name: names[2 + i], value: max(value - Double(i) * step, 0), isYou: false) }
        return DashboardRace(yourRank: rank, rows: Array(above) + [.init(rank: rank, name: handle, value: value, isYou: true)] + below)
    }

    /// The Dashboard and Leaderboard, with the race on Active Time.
    static func dashboard() -> DashboardService {
        DashboardService(today: today, burn: burn(), state: .ready(boards), raceMetric: "active_seconds", otherRaces: otherRaces,
                         nearYou: nearYou)
    }

    // MARK: - Settings

    static var account: SettingsAccount {
        SettingsAccount(email: email, claudePlan: plan, keyPrefix: "rc_7f3a92c1")
    }

    // MARK: - Awake

    static func awake(now: Date = Date()) -> AwakeModel {
        var settings = AwakeSettings()
        settings.agents = true
        settings.apps = AwakeSettings.programs
        let sessions = [
            AwakeSession(id: "s1", tool: .claude, project: app, state: .working, doing: "Running the test suite",
                         since: now.addingTimeInterval(-6 * 60), lastToken: now.addingTimeInterval(-4)),
            AwakeSession(id: "s2", tool: .claude, project: api, state: .working, doing: "Editing RateLimiter.swift",
                         since: now.addingTimeInterval(-2 * 60), lastToken: now.addingTimeInterval(-11)),
            AwakeSession(id: "s3", tool: .codex, project: site, state: .waiting, doing: "Wants to run npm install",
                         since: now.addingTimeInterval(-3 * 60), lastToken: now.addingTimeInterval(-3 * 60)),
        ]
        let log = [
            AwakeLogEntry(date: now.addingTimeInterval(-38 * 60), kind: .stayed, title: "Stayed awake",
                          detail: "Claude Code was working in tidewater-app"),
            AwakeLogEntry(date: now.addingTimeInterval(-3 * 3600), kind: .slept, title: "Slept",
                          detail: "10 quiet minutes after the last agent finished"),
            AwakeLogEntry(date: now.addingTimeInterval(-5 * 3600), kind: .stayed, title: "Stayed awake",
                          detail: "Codex was working in tidewater-site"),
            AwakeLogEntry(date: now.addingTimeInterval(-26 * 3600), kind: .stopped, title: "Battery at 20%",
                          detail: "Let the Mac sleep to save the battery"),
        ]
        let model = AwakeModel(sessions: sessions, hold: .agents, settings: settings,
                               power: AwakePower(onPower: true, battery: 82, lidClosed: false), log: log, now: now)
        model.lidAvailable = false
        return model
    }

    // MARK: - Clean up

    static func diskItems(now: Date = Date()) -> [DiskItem] {
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        let mb = 1_000_000
        let scratch = "/private/tmp/claude-501"
        return [
            DiskItem(path: scratch + "/tidewater-app/4b1e9c2a-7d0f-4a8e-9f61-0c2d5e8a3b17", kind: .scratch, title: "Fix the flaky checkout test",
                     detail: "tidewater-app", state: .clearable, lastUsed: ago(3), bytes: 1_140 * mb),
            DiskItem(path: scratch + "/tidewater-api/9a7c3e51-2b84-4f0d-a6e2-71c9d0b4f385", kind: .scratch, title: "Rate limits per API key",
                     detail: "tidewater-api", state: .clearable, lastUsed: ago(5), bytes: 412 * mb),
            DiskItem(path: scratch + "/tidewater-app/e2d48f60-15a3-4c7b-8e9d-3f6a2b1c0d94", kind: .scratch, title: "Dark mode for settings",
                     detail: "tidewater-app", state: .kept("In use"), lastUsed: now.addingTimeInterval(-300), bytes: 86 * mb),
            DiskItem(path: "/Users/pierre/.local/share/claude/versions/2.1.29", kind: .version, title: "Claude Code 2.1.29",
                     detail: "Command line", state: .clearable, lastUsed: ago(19), bytes: 214 * mb),
            DiskItem(path: "/Users/pierre/.local/share/claude/versions/2.1.31", kind: .version, title: "Claude Code 2.1.31",
                     detail: "Command line", state: .clearable, lastUsed: ago(9), bytes: 216 * mb),
            DiskItem(path: "/Users/pierre/.local/share/claude/versions/2.1.34", kind: .version, title: "Claude Code 2.1.34",
                     detail: "Command line", state: .kept("Current"), lastUsed: ago(1), bytes: 218 * mb),
            DiskItem(path: "/Users/pierre/Library/Developer/Xcode/DerivedData/TidewaterApp-bqzkxnvhdtwomfcglrjayseupiqn", kind: .build,
                     title: "TidewaterApp", detail: "~/Code/tidewater-app/.claude/worktrees/onboarding-copy", state: .clearable,
                     lastUsed: ago(6), bytes: 1_930 * mb),
            DiskItem(path: "/Users/pierre/Library/Developer/Xcode/DerivedData/TidewaterApp-fmrlwqzpxnhbtydkcsoajgveiu", kind: .build,
                     title: "TidewaterApp", detail: "~/Code/tidewater-app/.claude/worktrees/billing-retry", state: .clearable,
                     lastUsed: ago(12), bytes: 1_270 * mb),
            DiskItem(path: "/Users/pierre/.npm/_npx/6f2a1c9e0b3d4e87", kind: .npx, title: "create-next-app", detail: nil,
                     state: .clearable, lastUsed: ago(41), bytes: 182 * mb),
            DiskItem(path: "/Users/pierre/.npm/_npx/a90d3b7f12c4e655", kind: .npx, title: "prisma, typescript", detail: nil,
                     state: .clearable, lastUsed: ago(33), bytes: 96 * mb),
        ]
    }

    static let historyBytes = 640_000_000

    static func worktrees(now: Date = Date()) -> WorktreeSnapshot {
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        let mb = 1_000_000
        func tree(_ repo: String, _ name: String, _ branch: String, _ state: Worktree.State, _ hours: Double, _ megabytes: Int,
                  tool: String? = nil, dependencies: [String] = []) -> Worktree {
            Worktree(path: repo + "/.claude/worktrees/" + name, repository: repo, branch: branch, state: state, lastUsed: ago(hours),
                     dependencies: dependencies, bytes: megabytes * mb, tool: tool)
        }
        return WorktreeSnapshot(scannedAt: now, repositories: [
            .init(root: api, trees: [
                tree(api, "rate-limit", "feat/rate-limit", .merged, 50, 310, dependencies: ["node_modules"]),
                tree(api, "webhook-retries", "fix/webhook-retries", .unmerged, 20, 290, dependencies: ["node_modules"]),
            ], shareable: ["node_modules"], shareableBytes: 280 * mb),
            .init(root: app, trees: [
                tree(app, "onboarding-copy", "feat/onboarding-copy", .merged, 140, 820, dependencies: ["node_modules"]),
                tree(app, "billing-retry", "feat/billing-retry", .merged, 75, 640, dependencies: ["node_modules"]),
                tree(app, "dark-mode", "feat/dark-mode", .inUse, 0.1, 1_210, dependencies: ["node_modules"]),
                tree(app, "search-filters", "feat/search-filters", .unsaved(["Sources/Search/FilterBar.swift", "Sources/Search/Query.swift"]),
                     30, 760, dependencies: ["node_modules"]),
            ], shareable: ["node_modules"], shared: [], shareableBytes: 540 * mb),
        ])
    }

    // MARK: - Infra costs

    static let awsLogin = AWSConnection.profile(name: "tidewater-root")
    static let awsAccounts = ["482190375516": "tidewater-prod", "731604928842": "tidewater-staging", "209573318460": "tidewater-sandbox"]

    static func awsCosts(now: Date = Date()) -> CostSnapshot {
        CostSnapshot(fetchedAt: now.addingTimeInterval(-2 * 3600), currency: "USD", month: CostMath.month(now),
                     thisMonth: ["482190375516": 1_284.17, "731604928842": 312.40, "209573318460": 46.88],
                     lastMonth: ["482190375516": 5_420.80, "731604928842": 1_356.40, "209573318460": 198.75],
                     estimated: true, accountNames: awsAccounts)
    }

    static func actions(now: Date = Date()) -> ActionsSnapshot {
        ActionsSnapshot(fetchedAt: now.addingTimeInterval(-40 * 60), month: CostMath.month(now), orgs: [
            ActionsOrgUsage(org: "tidewater-labs", plan: "team", repos: [
                ActionsRepoUsage(name: "tidewater-app", runner: "macOS", isPublic: false, minutes: 310, gross: 24.80, discount: 3.44, net: 21.36),
                ActionsRepoUsage(name: "tidewater-api", runner: "Linux", isPublic: false, minutes: 1_820, gross: 14.56, discount: 14.56, net: 0),
                ActionsRepoUsage(name: "tidewater-site", runner: "Linux", isPublic: true, minutes: 640, gross: 5.12, discount: 5.12, net: 0),
            ], lastMonthBilled: 17.90, budget: ActionsBudget(amount: 50, stopsUsage: false)),
        ])
    }

    // MARK: - Crew

    static let hired: [CrewRole] = [.wren, .ivy, .finn, .bram]

    /// The crew with a week of work each. Read from the sample home, so their files open.
    nonisolated static func crewWithUsage(now: Date = Date()) -> [TeamMember] {
        let usage: [String: (runs: Int, tokens: Int, hoursAgo: Double, project: String)] = [
            CrewRole.wren.id: (6, 1_240_000, 20, "tidewater-api"),
            CrewRole.ivy.id: (3, 410_000, 50, "tidewater-app"),
            CrewRole.finn.id: (4, 380_000, 0.01, "tidewater-site"),
            CrewRole.bram.id: (2, 290_000, 26, "tidewater-app"),
        ]
        return TeamScanner.crew(claudeDirectory: SampleData.home.appendingPathComponent(".claude")).map { member in
            var member = member
            if let use = usage[member.name] {
                member.usage = AgentUsage(runs: use.runs, tokens: use.tokens, lastRun: now.addingTimeInterval(-use.hoursAgo * 3600),
                                          lastProject: use.project, lastModel: "claude-sonnet-4-6")
            }
            return member
        }
    }

    static func team() -> TeamMonitor {
        TeamMonitor(scan: { date in
            TeamSnapshot(scannedAt: date, members: crewWithUsage(now: date).sorted { $0.usage.tokens > $1.usage.tokens })
        }, crew: { TeamScanner.crew(claudeDirectory: SampleData.home.appendingPathComponent(".claude")) }, keeper: CrewKeeper())
    }

    /// Jobs never reach Claude Code: each "runs" at once and comes back with a short report.
    static func calendar() -> CrewCalendarMonitor {
        CrewCalendarMonitor(run: { job in
            CrewJobRunner.Outcome(state: .done, findings: 1, note: nil,
                                  report: "Sample run for \(job.task.lowercased()). One finding, added to the ledger.", fixed: nil)
        })
    }

    // MARK: - The sample home

    /// Fills the stand-in home: the crew's charters, notebooks and ledgers, the calendar, a digest,
    /// and the community library the real app already verified, which is the same for everyone.
    static func writeHome(realHome: String) {
        let fm = FileManager.default
        let home = SampleData.home
        let installer = CrewInstaller()
        for role in hired {
            do { try installer.hire(role, model: role.id == CrewRole.wren.id ? .opus : .sonnet) } catch {
                DebugLog.shared.log("Sample mode: could not hire \(role.name): \(error.localizedDescription)")
            }
        }
        let memory = home.appendingPathComponent(".claude/agent-memory")
        func write(_ text: String, _ path: String) {
            let url = memory.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let day = { (ago: Double) -> String in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: Date().addingTimeInterval(-ago * 86_400))
        }
        write("""
        - [fixed] \(day(12)) | tidewater-api | Sources/Auth/Session.swift:88 | The session token is written to the debug log when a refresh fails.
        - [kept] \(day(6)) | tidewater-api | Sources/Webhooks/Verify.swift:41 | Webhook signatures are compared with == rather than in constant time.
        - [open] \(day(1)) | tidewater-api | Sources/Billing/Invoice.swift:132 | The invoice download takes the file name from the query string without checking it.
        - [open] \(day(1)) | tidewater-api | Sources/Keys/Rotate.swift:57 | An API key that was rotated still works for an hour, and nothing says so.
        - [open] \(day(0)) | tidewater-app | Sources/Settings/Export.swift:20 | The data export is written to the shared Downloads folder with read access for everyone.

        """, "\(CrewRole.wren.id)/\(CrewFindings.fileName)")
        write("""
        - [open] \(day(2)) | tidewater-app | package.json | moment is still installed, and nothing imports it any more.

        """, "\(CrewRole.ivy.id)/\(CrewFindings.fileName)")
        write("""
        # Notebook

        - tidewater-api signs webhooks with HMAC-SHA256; the secret lives in the environment, never in the repo.
        - Pierre accepts the hour-long grace on rotated keys for partners on the old SDK. Raise it again after March.
        - Billing code is in Sources/Billing; invoices are rendered on the server.

        """, "\(CrewRole.wren.id)/MEMORY.md")
        write("""
        # Notebook

        - The app pins Node 22 in .nvmrc; the site still builds on 20.
        - Renovate is off on purpose. Pierre updates dependencies by hand on the first Monday of the month.

        """, "\(CrewRole.ivy.id)/MEMORY.md")

        writeCalendar()
        writeAWSConfig()
        writeSounds()
        let digest = """
        # Crew digest · \(CrewJob.format(Date().addingTimeInterval(-2 * 86_400), "d MMMM yyyy", .current))

        ## In short
        A quiet week for the app, a busy one for the API. Wren found three things worth a look in billing and keys; Ivy found one package nobody uses.

        ## Wren
        Six security passes on tidewater-api. The token in the debug log is gone. The webhook comparison is still there and marked to fix.

        ## Ivy
        Three upkeep passes. `moment` can go from the app; nothing imports it.

        ## Finn
        Read the new onboarding copy on tidewater-site. Two buttons said different things for the same step; both now say "Continue".

        ## Decisions
        - [ ] **Wren**: Keep the hour-long grace on rotated API keys, or end it now?
        - [ ] **Ivy**: Remove moment from tidewater-app?
        - [x] **Finn**: Use "Continue" on every onboarding step.

        """
        _ = try? CrewDigestWriter(keeper: CrewKeeper()).save(digest, at: Date().addingTimeInterval(-2 * 86_400))

        let community = "Library/Application Support/LobsterOne/Community"
        let source = URL(fileURLWithPath: realHome).appendingPathComponent(community)
        if fm.fileExists(atPath: source.path) {
            let target = home.appendingPathComponent(community)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: source, to: target)
        }
    }

    /// The profiles Settings lists: SSO logins only, so no key is ever written here.
    private static func writeAWSConfig() {
        let url = SampleData.home.appendingPathComponent(".aws/config")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? """
        [profile tidewater-root]
        sso_session = tidewater
        sso_account_id = 482190375516
        sso_role_name = BillingReadOnly
        region = eu-west-1

        [profile tidewater-staging]
        sso_session = tidewater
        sso_account_id = 731604928842
        sso_role_name = Developer
        region = eu-west-1

        [sso-session tidewater]
        sso_start_url = https://tidewater.awsapps.com/start
        sso_region = eu-west-1

        """.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Garry's pack, on in Claude Code and Codex.
    private static func writeSounds() {
        var sounds = SoundCueSettings()
        sounds.enabled = true
        sounds.tools = [.claude, .codex]
        if let garry = SoundPack.all.first { sounds.apply(garry) }
        sounds.save(SampleData.defaults)
    }

    /// A weekly security pass, a monthly upkeep pass and a daily copy read, with what came of the
    /// last few weeks. Every time a job was due up to now has its run, so nothing starts at launch.
    private static func writeCalendar() {
        let calendar = Calendar.current
        let now = Date()
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let jobs = [
            CrewJob(agent: CrewRole.wren.id, task: "Security pass on what merged this week", folder: api, otherFolders: [app],
                    repeats: .weekly, first: at(27, 16)),
            CrewJob(agent: CrewRole.ivy.id, task: "Look for dependencies we no longer use", folder: app,
                    repeats: .monthly, first: at(40, 9, 30), asksFirst: true),
            CrewJob(agent: CrewRole.finn.id, task: "Read the copy that changed today", folder: site,
                    repeats: .weekdays, first: at(20, 17, 30)),
        ]
        var file = CrewCalendarFile(jobs: jobs, runs: [])
        for (index, job) in jobs.enumerated() {
            for due in job.occurrences(from: job.first, to: now, calendar: calendar) {
                let findings = [2, 0, 1, 0, 3][(index + Int(due.timeIntervalSince1970 / 86_400)) % 5]
                file.runs.append(CrewRun(job: job.id, due: due, state: .done, started: due.addingTimeInterval(20),
                                         finished: due.addingTimeInterval(6 * 60 + 40), findings: findings, note: nil, fixed: nil))
            }
        }
        do { try CrewCalendarStore().save(file) } catch {
            DebugLog.shared.log("Sample mode: could not write the calendar: \(error.localizedDescription)")
        }
    }
}
#endif
