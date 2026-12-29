import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders the Dashboard and the Leaderboard to PNG files from sample data, at the window's size
/// less the sidebar. Runs only when DASHBOARD_SHOTS names a folder.
@MainActor
final class DashboardShotsTests: XCTestCase {
    static var burn: SevenDayBurn {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let tokens = [800_000, 700_000, 700_000, 500_000, 2_200_000, 3_100_000, 1_400_000]
        let days = tokens.enumerated().map { i, n in
            SevenDayBurn.Day(date: formatter.string(from: Date().addingTimeInterval(Double(i - 6) * 86_400)), tokens: n, costUsd: Double(n) / 10_000)
        }
        return SevenDayBurn(bars: tokens, totalTokens: tokens.reduce(0, +), costUsd: 0, days: days)
    }

    static let today = DashboardToday(tokens: 1_400_000, costUsd: 142, activeSeconds: 11_220, linesNet: 2216,
                                      sessions: 6, commits: 19, prs: 15)

    static func race(_ values: [(String, Double)], you: Int) -> DashboardRace {
        DashboardRace(yourRank: you, rows: values.enumerated().map { i, entry in
            .init(rank: i + 1, name: entry.0, value: entry.1, isYou: i + 1 == you)
        })
    }

    static var boards: DashboardBoards {
        DashboardBoards(
            todayRanks: [DashboardRank(metric: "active_seconds", value: 11_220, rank: 1, totalUsers: 5, percentile: 1),
                         DashboardRank(metric: "lines_net", value: 2216, rank: 1, totalUsers: 5, percentile: 1),
                         DashboardRank(metric: "prs", value: 15, rank: 2, totalUsers: 5, percentile: 0.8),
                         DashboardRank(metric: "commits", value: 19, rank: 2, totalUsers: 5, percentile: 0.8)],
            race: race([("You", 2216), ("Marta K.", 1730), ("Dev R.", 1128), ("Sam O.", 664), ("Lee W.", 205)], you: 1),
            weekRanks: [DashboardRank(metric: "lines_net", value: 9000, rank: 2, totalUsers: 15, percentile: 0.87),
                        DashboardRank(metric: "prs", value: 60, rank: 2, totalUsers: 15, percentile: 0.67),
                        DashboardRank(metric: "commits", value: 90, rank: 2, totalUsers: 15, percentile: 0.67),
                        DashboardRank(metric: "active_seconds", value: 70_000, rank: 2, totalUsers: 15, percentile: 0.9)],
            personal: DashboardPersonal(currentStreak: 29, longestStreak: 38, bestLines: 36_783, bestPRs: 40,
                                        bestCommits: 90, bestActiveSeconds: 50_520))
    }

    func testShots() throws {
        guard let folder = ProcessInfo.processInfo.environment["DASHBOARD_SHOTS"] else { throw XCTSkip("DASHBOARD_SHOTS not set") }
        _ = BrandFonts.registered
        let ready = DashboardService(today: Self.today, burn: Self.burn, state: .ready(Self.boards))
        var live = QuotaState.empty
        live.isOffline = false
        live.isRealQuota = true
        live.percentUsed = 41
        live.planTier = "max_5x"
        live.tokensPerMinute = 10_400
        var anthropic = AnthropicQuotaState()
        anthropic.fiveHourResetsAt = Date().addingTimeInterval(2 * 3600 + 13 * 60)
        anthropic.sevenDayPct = 58
        live.anthropicState = anthropic
        let session = DashboardService(today: Self.today, burn: Self.burn, quota: live, state: .ready(Self.boards))
        let prs = DashboardService(today: Self.today, burn: Self.burn, state: .ready(Self.boards), raceMetric: "prs",
                                   otherRaces: ["prs": Self.race([("Marta K.", 18), ("You", 15), ("Dev R.", 9), ("Sam O.", 4), ("Lee W.", 1)], you: 2)])
        let alone = DashboardBoards(todayRanks: [], race: Self.race([("You", 2216)], you: 1), weekRanks: [], personal: Self.boards.personal)
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            shot("01-dashboard" + suffix, DashboardView(service: ready), folder, dark: dark)
            shot("02-leaderboard" + suffix, LeaderboardView(service: ready), folder, dark: dark)
            for (name, folders) in [("asks", CommitFolders(waiting: ["Desktop"])), ("blocked", CommitFolders(blocked: ["Desktop"]))] {
                let service = DashboardService(today: Self.today, burn: Self.burn, state: .ready(Self.boards), commitFolders: folders)
                shot("07-leaderboard-commits-" + name + suffix, LeaderboardView(service: service), folder, dark: dark)
            }
            // Nothing of yours counted, so the board has no row for you.
            var unlisted = Self.boards
            unlisted.race = DashboardRace(yourRank: nil, rows: Self.race([("Marta K.", 730), ("Dev R.", 468), ("Sam O.", 205)], you: 0).rows)
            let uncounted = DashboardService(today: Self.today, burn: Self.burn, state: .ready(unlisted),
                                             commitFolders: CommitFolders(waiting: ["Desktop", "Documents"]))
            shot("13-dashboard-commits" + suffix, DashboardView(service: uncounted), folder, dark: dark)
            shot("14-leaderboard-commits-unlisted" + suffix, LeaderboardView(service: uncounted), folder, dark: dark, tall: true)
            UserDefaults.standard.set(true, forKey: CommitFolders.declinedKey)
            shot("15-leaderboard-commits-declined" + suffix, LeaderboardView(service: uncounted), folder, dark: dark)
            shot("16-dashboard-commits-declined" + suffix, DashboardView(service: uncounted), folder, dark: dark)
            UserDefaults.standard.removeObject(forKey: CommitFolders.declinedKey)
        }
        shot("07-dashboard-session", DashboardView(service: session), folder, dark: false)
        shot("08-dashboard-session-dark", DashboardView(service: session), folder, dark: true)
        shot("09-dashboard-session-whole", DashboardView(service: session), folder, dark: false, tall: true)
        shot("03-leaderboard-prs", LeaderboardView(service: prs), folder, dark: false)
        shot("04-dashboard-waiting", DashboardView(service: DashboardService(today: nil, burn: nil, state: .loading, awaitingFirstPoll: true)), folder, dark: false)
        shot("12-dashboard-reading-history", DashboardView(service: DashboardService(today: Self.today, burn: Self.burn, state: .ready(Self.boards), historyProgress: 0.43)), folder, dark: false)
        shot("05-leaderboard-alone", LeaderboardView(service: DashboardService(today: Self.today, burn: Self.burn, state: .ready(alone))), folder, dark: false)
        let signedOut = DashboardService(today: nil, burn: nil, state: .signedOut, signedIn: false)
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            shot("06-leaderboard-signed-out" + suffix, LeaderboardView(service: signedOut), folder, dark: dark)
            shot("10-dashboard-signed-out" + suffix, DashboardView(service: signedOut), folder, dark: dark)
        }
        shot("11-dashboard-session-ended", DashboardView(service: DashboardService(today: Self.today, burn: Self.burn, state: .signedOut)), folder, dark: false)
    }

    /// `tall` draws the whole of a page that scrolls, to check what sits below the window's fold.
    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool, tall: Bool = false) {
        let size = CGSize(width: AppWindow.size.width - AppShellView.sidebarWidth - 1, height: tall ? 1150 : AppWindow.size.height)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(LanternPalette.canvas))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}
