import Combine
import Foundation

/// What the Dashboard page shows. Today's figures and the week's tokens come from the status poll
/// the app already makes (set from outside); the boards are read here, when the page opens.
///
/// The leaderboard routes take the signed-in session token, not the API key, so this reads the
/// stored session and refreshes it once when it has expired, as ScreensaverLeaderboard does.
/// Tokens are never logged.
@MainActor
final class DashboardService: ObservableObject {
    @Published var today: DashboardToday?
    @Published var burn: SevenDayBurn?
    /// True from sign-in until the status poll first answers: today's figures are on their way,
    /// not missing. Set from outside, with the figures.
    @Published var awaitingFirstPoll = false
    @Published private(set) var state: DashboardState = .loading

    private let keychain: KeychainService
    private let auth: AuthService
    private let session: URLSession
    private var lastFetch: Date?
    private var fetching = false
    /// The backend caches the boards for five minutes; asking more often gains nothing.
    static let minimumInterval: TimeInterval = 3 * 60

    init(keychain: KeychainService? = nil, auth: AuthService? = nil, session: URLSession = .shared) {
        self.keychain = keychain ?? KeychainService()
        self.auth = auth ?? AuthService()
        self.session = session
    }

    /// For previews and the render test: a page with figures already in place.
    init(today: DashboardToday?, burn: SevenDayBurn?, state: DashboardState, awaitingFirstPoll: Bool = false) {
        self.keychain = KeychainService()
        self.auth = AuthService()
        self.session = .shared
        self.today = today
        self.burn = burn
        self.state = state
        self.awaitingFirstPoll = awaitingFirstPoll
        self.lastFetch = .distantFuture
    }

    /// Reads the boards unless they were read in the last few minutes.
    func refresh(force: Bool = false) async {
        if fetching { return }
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < Self.minimumInterval { return }
        guard let tokens = try? keychain.getTokens() else {
            state = .signedOut
            return
        }
        fetching = true
        defer { fetching = false }
        lastFetch = Date()

        do {
            state = .ready(try await boards(idToken: tokens.idToken))
        } catch Failure.unauthorized {
            // Session tokens last an hour; refresh once and retry.
            do {
                let refreshed = try await auth.refreshTokens(refreshToken: tokens.refreshToken)
                try? keychain.saveTokens(idToken: refreshed.id_token, refreshToken: tokens.refreshToken)
                state = .ready(try await boards(idToken: refreshed.id_token))
            } catch {
                DebugLog.shared.log("Dashboard: session refresh failed: \(error.localizedDescription)")
                state = .signedOut
            }
        } catch {
            DebugLog.shared.log("Dashboard: boards could not be read: \(error.localizedDescription)")
            // Keep what was read last time rather than blanking the page.
            if case .ready = state { return }
            state = .unavailable
        }
    }

    /// The four boards, side by side. One that fails alone leaves its tile quiet; a refused
    /// session fails the lot so it can be refreshed once.
    private func boards(idToken: String) async throws -> DashboardBoards {
        async let today = part("/v1/leaderboard/global/today-ranks", idToken, DashboardDecode.todayRanks)
        async let race = part("/v1/leaderboard/daily?metric=lines_net", idToken, DashboardDecode.race)
        async let week = part("/v1/leaderboard/global?period=7d", idToken, DashboardDecode.weekRanks)
        async let personal = part("/v1/leaderboard/personal", idToken, DashboardDecode.personal)
        let results = await (today, race, week, personal)

        let all: [Error?] = [results.0.error, results.1.error, results.2.error, results.3.error]
        if all.contains(where: { ($0 as? Failure) == .unauthorized }) { throw Failure.unauthorized }
        if all.allSatisfy({ $0 != nil }), let first = all.compactMap({ $0 }).first { throw first }
        return DashboardBoards(todayRanks: results.0.value ?? [], race: results.1.value,
                               weekRanks: results.2.value ?? [], personal: results.3.value)
    }

    private struct Part<T> {
        var value: T?
        var error: Error?
    }

    private func part<T>(_ path: String, _ idToken: String, _ decode: @MainActor (Data) throws -> T) async -> Part<T> {
        do {
            return Part(value: try decode(try await get(path, idToken: idToken)))
        } catch {
            DebugLog.shared.log("Dashboard: \(path.split(separator: "?").first ?? "") failed: \(error.localizedDescription)")
            return Part(error: error)
        }
    }

    private func get(_ path: String, idToken: String) async throws -> Data {
        guard let url = URL(string: Constants.apiURL + path) else { throw Failure.http(0) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Failure.unauthorized }
        guard (200...299).contains(status) else { throw Failure.http(status) }
        return data
    }

    enum Failure: Error, Equatable {
        case unauthorized
        case http(Int)
    }
}
