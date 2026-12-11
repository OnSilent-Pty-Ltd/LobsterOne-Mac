import Combine
import Foundation

/// What the popover's "What's new" card shows: the newest unread notifications and the
/// unread message threads, read with the signed-in session (both routes take the session
/// token, not the API key), refreshing it once when it has expired, as DashboardService does.
/// The unread counts still come from the poll; this only reads what they are, when the popover
/// opens or a count changes while it is up. Tokens are never logged.
@MainActor
final class InboxService: ObservableObject {
    @Published private(set) var items: [InboxItem] = []

    private let keychain: KeychainService
    private let auth: AuthService
    private let session: URLSession
    private var reading = false
    private var lastRead: Date?
    /// The counts the last read answered for: a read for the same counts within a short while
    /// is skipped.
    private var lastCounts: (notifications: Int, messages: Int)?
    static let minimumInterval: TimeInterval = 15

    init(keychain: KeychainService? = nil, auth: AuthService? = nil, session: URLSession = .shared) {
        self.keychain = keychain ?? KeychainService()
        self.auth = auth ?? AuthService()
        self.session = session
    }

    /// For the render test: a card with rows already in place.
    init(items: [InboxItem]) {
        self.keychain = KeychainService()
        self.auth = AuthService()
        self.session = .shared
        self.items = items
    }

    /// Nothing unread on either side: the card goes without a read.
    func clear() {
        items = []
        lastCounts = (0, 0)
    }

    /// Drops the rows of a side that has nothing unread any more, without a read.
    func prune(notifications: Int, messages: Int) {
        let kept = items.filter { $0.isMessage ? messages > 0 : notifications > 0 }
        if kept != items { items = kept }
    }

    /// Reads the rows for these unread counts. Skips the read when the counts are unchanged and
    /// the last read is recent; with both counts at zero it just clears.
    func refresh(notifications: Int, messages: Int, now: Date = Date()) async {
        if notifications <= 0 && messages <= 0 { clear(); return }
        if reading { return }
        if let lastCounts, lastCounts.notifications == notifications, lastCounts.messages == messages,
           let lastRead, now.timeIntervalSince(lastRead) < Self.minimumInterval, now >= lastRead { return }
        guard let tokens = try? keychain.getTokens() else { return }
        reading = true
        defer { reading = false }
        lastRead = now
        lastCounts = (notifications, messages)

        do {
            items = try await read(notifications: notifications, messages: messages, idToken: tokens.idToken)
        } catch Failure.unauthorized {
            do {
                let refreshed = try await auth.refreshTokens(refreshToken: tokens.refreshToken)
                try? keychain.saveTokens(idToken: refreshed.id_token, refreshToken: tokens.refreshToken)
                items = try await read(notifications: notifications, messages: messages, idToken: refreshed.id_token)
            } catch {
                DebugLog.shared.log("Inbox: session refresh failed: \(error.localizedDescription)")
                lastCounts = nil
            }
        } catch {
            // Keep the last rows; the popover falls back to the plain count rows when there are none.
            DebugLog.shared.log("Inbox: could not read: \(error.localizedDescription)")
            lastCounts = nil
        }
    }

    private func read(notifications: Int, messages: Int, idToken: String) async throws -> [InboxItem] {
        async let bell = bellRows(notifications > 0, idToken: idToken)
        async let dms = messageRows(messages > 0, idToken: idToken)
        let (n, m) = try await (bell, dms)
        return InboxItem.merge(messages: m, notifications: n, limit: Self.rows)
    }

    private func bellRows(_ wanted: Bool, idToken: String) async throws -> [InboxItem] {
        guard wanted else { return [] }
        let data = try await get("/v1/notifications?unread=true&limit=\(Self.rows)", idToken: idToken)
        return try JSONDecoder().decode(NotificationListResponse.self, from: data).items
    }

    private func messageRows(_ wanted: Bool, idToken: String) async throws -> [InboxItem] {
        guard wanted else { return [] }
        let data = try await get("/v1/messages/threads", idToken: idToken)
        return try JSONDecoder().decode(MessageThreadsResponse.self, from: data).items
    }

    static let rows = 4

    enum Failure: Error {
        case unauthorized
        case http(Int)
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
}
