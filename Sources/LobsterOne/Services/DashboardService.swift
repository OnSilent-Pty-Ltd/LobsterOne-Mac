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
    /// The menu bar's session figures, for the Dashboard's scene.
    @Published var quota: QuotaState?
    /// True from sign-in until the status poll first answers: today's figures are on their way,
    /// not missing. Set from outside, with the figures.
    @Published var awaitingFirstPoll = false
    /// How much of this Mac's Claude Code history is read, 0 to 1, while the first scan runs; nil
    /// the rest of the time. Set from outside.
    @Published var historyProgress: Double?
    /// Guarded folders whose commits are not counted. Set from outside.
    @Published var commitFolders = CommitFolders()
    /// The look that follows a yes is under way; macOS may be asking.
    @Published private(set) var checkingCommits = false
    /// Records the yes and looks. Set from outside.
    var allowCommitFolders: () async -> Void = {}

    func countCommits() async {
        guard !checkingCommits else { return }
        checkingCommits = true
        await allowCommitFolders()
        checkingCommits = false
    }

    @Published private(set) var state: DashboardState = .loading
    /// False with no account on this Mac: the pages then offer to sign in. Apart from `state`,
    /// which is also `.signedOut` when the account is there but its web session has ended.
    @Published private(set) var signedIn = true
    /// The board the Leaderboard's race shows. Lines comes with the boards; the others are read
    /// when picked, and kept until the boards are next read.
    @Published private(set) var raceMetric = "lines_net"
    @Published private(set) var otherRaces: [String: RaceLoad] = [:]
    /// The popover's boards, cut to the people around you. Kept apart from the page's race so
    /// switching one never switches the other.
    @Published private(set) var nearYou: [String: RaceLoad] = [:]
    /// Today's reactions on each popover board (the web's Everyone boards for today), by metric.
    @Published private(set) var boardReactions: [String: BoardReactions] = [:]
    private var nearYouRead: [String: Date] = [:]

    enum RaceLoad: Equatable {
        case loading
        case ready(DashboardRace)
        case failed
    }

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
    init(today: DashboardToday?, burn: SevenDayBurn?, quota: QuotaState? = nil, state: DashboardState, signedIn: Bool = true, awaitingFirstPoll: Bool = false,
         historyProgress: Double? = nil, raceMetric: String = "lines_net", otherRaces: [String: DashboardRace] = [:],
         nearYou: [String: DashboardRace] = [:], boardReactions: [String: BoardReactions] = [:],
         commitFolders: CommitFolders = CommitFolders()) {
        self.keychain = KeychainService()
        self.auth = AuthService()
        self.session = .shared
        self.today = today
        self.burn = burn
        self.quota = quota
        self.state = state
        self.signedIn = signedIn
        self.awaitingFirstPoll = awaitingFirstPoll
        self.historyProgress = historyProgress
        self.raceMetric = raceMetric
        self.otherRaces = otherRaces.mapValues { .ready($0) }
        self.nearYou = nearYou.mapValues { .ready($0) }
        self.nearYouRead = nearYou.mapValues { _ in .distantFuture }
        self.boardReactions = boardReactions
        self.lastFetch = .distantFuture
        self.commitFolders = commitFolders
    }

    /// The leaderboards need a web session: true with no account, or when its session has ended.
    var boardsNeedSignIn: Bool { !signedIn || state == .signedOut }

    /// Follows the account. Signing out drops the old account's figures; signing in, for the first
    /// time or again, reads the boards, so a page already open fills in.
    func accountChanged(signedIn: Bool) {
        let needed = boardsNeedSignIn
        self.signedIn = signedIn
        if signedIn {
            guard needed else { return }
            state = .loading
            lastFetch = nil
            Task { [weak self] in await self?.refresh(force: true) }
        } else {
            state = .signedOut
            lastFetch = nil
            today = nil
            burn = nil
            quota = nil
            otherRaces = [:]
            nearYou = [:]
            nearYouRead = [:]
            boardReactions = [:]
        }
    }

    /// The race on `metric`: lines from the boards, the others as read so far. Nil while the
    /// boards themselves are not in hand.
    func race(_ metric: String) -> RaceLoad? {
        guard case .ready(let boards) = state else { return nil }
        if metric == "lines_net" { return boards.race.map { .ready($0) } ?? .failed }
        return otherRaces[metric] ?? .loading
    }

    /// Switches the race to `metric`, reading that board if it has not been read since the boards.
    func showRace(_ metric: String) async {
        raceMetric = metric
        guard metric != "lines_net", case .ready = state else { return }
        if case .ready = otherRaces[metric] { return }
        if racesInFlight.contains(metric) { return }
        await readRace(metric)
    }

    private var racesInFlight: Set<String> = []

    private func readRace(_ metric: String) async {
        guard let tokens = try? keychain.getTokens() else { return }
        racesInFlight.insert(metric)
        defer { racesInFlight.remove(metric) }
        otherRaces[metric] = .loading
        let path = "/v1/leaderboard/daily?metric=\(metric)"
        do {
            otherRaces[metric] = .ready(try DashboardDecode.race(try await get(path, idToken: tokens.idToken)))
        } catch Failure.unauthorized where !fetching {
            // The boards' own refresh renews the session and reads this board again after it.
            await refresh(force: true)
        } catch {
            DebugLog.shared.log("Dashboard: race on \(metric) could not be read: \(error.localizedDescription)")
            otherRaces[metric] = .failed
        }
    }

    /// Reads today's `metric` board around you, unless it was read in the last `maxAge` seconds.
    /// A board already in hand stays on show while it is read again, so the flaps only turn
    /// for what changed.
    func readNearYou(_ metric: String, maxAge: TimeInterval = 50) async {
        if let read = nearYouRead[metric], Date().timeIntervalSince(read) < maxAge { return }
        guard let tokens = try? keychain.getTokens() else { return }
        nearYouRead[metric] = Date()
        if nearYou[metric] == nil { nearYou[metric] = .loading }
        // Read in a task of its own: the popover cancels its polling when the tab changes or it
        // closes, and that must not cut a read short and leave the board marked as failed.
        let path = "/v1/leaderboard/daily?metric=\(metric)"
        let read = Task { try await get(path, idToken: tokens.idToken) }
        do {
            nearYou[metric] = .ready(try DashboardDecode.nearYou(try await read.value))
        } catch is CancellationError {
            nearYouRead[metric] = nil
        } catch let error as URLError where error.code == .cancelled {
            nearYouRead[metric] = nil
        } catch Failure.unauthorized where !fetching {
            // The boards' refresh renews the session; the next tick reads this board again.
            nearYouRead[metric] = nil
            await refresh(force: true)
        } catch {
            DebugLog.shared.log("Dashboard: board near you on \(metric) could not be read: \(error.localizedDescription)")
            if case .ready = nearYou[metric] { return }
            nearYou[metric] = .failed
        }
    }

    /// The reaction scope the popover's boards share with the web: everyone, today.
    private static func reactionQuery(_ metric: String) -> String {
        "scope=global&period=today&metric=\(metric)"
    }

    /// Reads today's reactions on `metric`'s board. A failed read keeps what was on show.
    func readReactions(_ metric: String) async {
        guard let tokens = try? keychain.getTokens() else { return }
        let path = "/v1/social/kudos/leaderboard?\(Self.reactionQuery(metric))"
        let read = Task { try await get(path, idToken: tokens.idToken) }
        do {
            boardReactions[metric] = try DashboardDecode.reactions(try await read.value)
        } catch {
            DebugLog.shared.log("Dashboard: reactions on \(metric) could not be read: \(error.localizedDescription)")
        }
    }

    /// Gives `emoji` to `userId` on today's `metric` board, or takes mine back with nil. Shows
    /// at once; a failed request puts the board back as it was.
    func react(_ metric: String, to userId: String, emoji: String?) async {
        guard !userId.isEmpty, let tokens = try? keychain.getTokens() else { return }
        let before = boardReactions[metric] ?? BoardReactions()
        boardReactions[metric] = before.giving(emoji, to: userId)
        var body: [String: String] = ["to_user_id": userId, "scope": "global", "period": "today", "metric": metric]
        if let emoji { body["emoji"] = emoji }
        do {
            try await send(emoji == nil ? "DELETE" : "PUT", "/v1/social/kudos/leaderboard", body: body, idToken: tokens.idToken)
        } catch {
            DebugLog.shared.log("Dashboard: reaction on \(metric) failed: \(error.localizedDescription)")
            boardReactions[metric] = before
        }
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
            await rereadRace()
        } catch Failure.unauthorized {
            // Session tokens last an hour; refresh once and retry.
            do {
                let refreshed = try await auth.refreshTokens(refreshToken: tokens.refreshToken)
                try? keychain.saveTokens(idToken: refreshed.id_token, refreshToken: tokens.refreshToken)
                state = .ready(try await boards(idToken: refreshed.id_token))
                await rereadRace()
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

    /// After the boards are read, the other races are stale: forget them, and read again the one on show.
    private func rereadRace() async {
        otherRaces = [:]
        if raceMetric != "lines_net" { await readRace(raceMetric) }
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

    private func send(_ method: String, _ path: String, body: [String: String], idToken: String) async throws {
        guard let url = URL(string: Constants.apiURL + path) else { throw Failure.http(0) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Failure.unauthorized }
        guard (200...299).contains(status) else { throw Failure.http(status) }
    }

    enum Failure: Error, Equatable {
        case unauthorized
        case http(Int)
    }
}
