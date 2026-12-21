import Foundation

/// Today's boards for the leaderboard on the screensaver: lines, PRs and active time, the
/// same three the menu bar's departure board cycles through.
///
/// The leaderboard endpoints take the signed-in session token, not the API key the rest of
/// polling uses, so this reads the stored session and refreshes it when it has expired. Only
/// runs while that design is chosen.
@MainActor
final class ScreensaverLeaderboard {
    /// In the order the screensaver shows them. There is no daily token board.
    static let metrics = ["lines_net", "prs", "active_seconds"]

    static func title(_ metric: String) -> String {
        switch metric {
        case "prs": "pull requests"
        case "active_seconds": "active time"
        default: "lines shipped"
        }
    }
    /// Rows shown: the top of the board, plus yours if you are further down.
    static let topRows = 7

    private let keychain: KeychainService
    private let auth: AuthService
    private let session: URLSession
    private var lastFetch: Date?
    /// The backend caches the board for five minutes; asking more often gains nothing.
    private let minimumInterval: TimeInterval = 4 * 60

    init(keychain: KeychainService = KeychainService(), auth: AuthService = AuthService(), session: URLSession = .shared) {
        self.keychain = keychain
        self.auth = auth
        self.session = session
    }

    /// Nil when signed out, offline, or no board could be read. A board that fails is left out.
    func fetch(force: Bool = false) async -> [ScreensaverSnapshot.Leaderboard]? {
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < minimumInterval { return nil }
        guard let tokens = try? keychain.getTokens() else { return nil }
        lastFetch = Date()

        do {
            return try await requestAll(idToken: tokens.idToken)
        } catch LeaderboardError.unauthorized {
            // Session tokens last an hour; refresh once and retry.
            do {
                let refreshed = try await auth.refreshTokens(refreshToken: tokens.refreshToken)
                try? keychain.saveTokens(idToken: refreshed.id_token, refreshToken: tokens.refreshToken)
                return try await requestAll(idToken: refreshed.id_token)
            } catch {
                DebugLog.shared.log("Screensaver leaderboard: session refresh failed: \(error.localizedDescription)")
                return nil
            }
        } catch {
            DebugLog.shared.log("Screensaver leaderboard fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// The three boards at once. An expired session fails them all, so it is thrown for the
    /// caller to refresh; any other failure leaves just that board out.
    private func requestAll(idToken: String) async throws -> [ScreensaverSnapshot.Leaderboard]? {
        var results: [String: Result<ScreensaverSnapshot.Leaderboard, Error>] = [:]
        await withTaskGroup(of: (String, Result<ScreensaverSnapshot.Leaderboard, Error>).self) { group in
            for metric in Self.metrics {
                group.addTask {
                    do { return (metric, .success(try await self.request(metric, idToken: idToken))) }
                    catch { return (metric, .failure(error)) }
                }
            }
            for await (metric, result) in group { results[metric] = result }
        }
        var boards: [ScreensaverSnapshot.Leaderboard] = []
        for metric in Self.metrics {
            switch results[metric] {
            case .success(let board): boards.append(board)
            case .failure(LeaderboardError.unauthorized): throw LeaderboardError.unauthorized
            case .failure(let error): DebugLog.shared.log("Screensaver leaderboard \(metric) failed: \(error.localizedDescription)")
            case nil: break
            }
        }
        return boards.isEmpty ? nil : boards
    }

    private func request(_ metric: String, idToken: String) async throws -> ScreensaverSnapshot.Leaderboard {
        var request = URLRequest(url: URL(string: "\(Constants.apiURL)/v1/leaderboard/daily?metric=\(metric)")!)
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw LeaderboardError.unauthorized }
        guard (200...299).contains(status) else { throw LeaderboardError.http(status) }
        return try Self.parse(data, metric: metric)
    }

    static func parse(_ data: Data, metric: String = "lines_net", now: Date = Date()) throws -> ScreensaverSnapshot.Leaderboard {
        let decoded = try JSONDecoder().decode(DailyResponse.self, from: data)
        let all = decoded.today.entries
        var shown = Array(all.prefix(topRows))
        if let you = all.first(where: { $0.isYou }), !shown.contains(where: { $0.isYou }) {
            shown.append(you)
        }
        return ScreensaverSnapshot.Leaderboard(
            metric: title(metric),
            key: metric,
            fetchedAt: now,
            yourRank: decoded.today.yourRank,
            yourValue: all.first(where: { $0.isYou })?.value,
            totalUsers: decoded.today.totalUsers,
            entries: shown.map { .init(rank: $0.rank, name: $0.name, value: $0.value, isYou: $0.isYou) })
    }

    enum LeaderboardError: Error {
        case unauthorized
        case http(Int)
    }

    private struct DailyResponse: Decodable {
        let today: Today

        struct Today: Decodable {
            let yourRank: Int?
            let totalUsers: Int
            let entries: [Entry]

            enum CodingKeys: String, CodingKey {
                case yourRank = "your_rank"
                case totalUsers = "total_users"
                case entries
            }
        }

        struct Entry: Decodable {
            let rank: Int
            let name: String
            let value: Double
            let isYou: Bool

            enum CodingKeys: String, CodingKey {
                case rank, name, value
                case isYou = "is_you"
            }
        }
    }
}
