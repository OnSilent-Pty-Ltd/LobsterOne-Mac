import Foundation

/// A push for a new direct message:
/// `{ "aps": { "alert": { "title", "body" }, "thread-id": "dm-<id>" }, "type": "dm", "thread_id", "url" }`.
/// The backend has already applied the person's `dm_push` choice, quiet hours and the
/// one-per-thread-every-five-minutes limit, and macOS groups the banners by `thread-id`, so the
/// alert shows as sent. The one thing checked here is where a click goes.
enum DirectMessageAlert {
    nonisolated static let type = "dm"

    nonisolated static func isDirectMessage(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["type"] as? String == type
    }

    /// The page a click opens: the payload's `url` when it is https on the app's own host,
    /// otherwise the thread's page built here from `thread_id`, otherwise nothing.
    nonisolated static func openURL(_ userInfo: [AnyHashable: Any]) -> URL? {
        if let text = userInfo["url"] as? String, let url = URL(string: text), isAppURL(url) {
            return url
        }
        if let threadId = userInfo["thread_id"] as? String {
            return threadURL(threadId: threadId)
        }
        return nil
    }

    /// https://app.lobsterone.ai and nothing else: no other scheme, host, port or user part.
    nonisolated static func isAppURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let app = URLComponents(string: Constants.appURL) else { return false }
        return components.scheme?.lowercased() == "https"
            && components.host?.lowercased() == app.host
            && (components.port == nil || components.port == 443)
            && components.user == nil
            && components.password == nil
    }

    nonisolated static func threadURL(threadId: String) -> URL? {
        let id = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        var components = URLComponents(string: "\(Constants.appURL)/messages")
        components?.queryItems = [URLQueryItem(name: "thread", value: id)]
        return components?.url
    }

    /// Where the popover's messages row leads.
    nonisolated static var inboxURL: URL? { URL(string: "\(Constants.appURL)/messages") }

    // MARK: - Silent pushes

    /// What a background `{ "aps": { "content-available": 1 }, "type", "thread_id", "unread" }`
    /// push says. `read`: the person read, hid or blocked the thread elsewhere, so its banners go.
    /// `count`: a message arrived that sent no alert. Either way `unread`, when usable, is the new
    /// total; these pushes can arrive late, merged or not at all, so the poll stays the backstop.
    struct Sync: Equatable {
        enum Kind: Equatable { case read, count }
        let kind: Kind
        let threadId: String?
        let unread: Int?
    }

    nonisolated static let readType = "dm_read"
    nonisolated static let countType = "dm_count"

    /// Nil for anything that isn't a `dm_read` or `dm_count` push.
    nonisolated static func sync(_ userInfo: [AnyHashable: Any]) -> Sync? {
        let kind: Sync.Kind
        switch userInfo["type"] as? String {
        case readType: kind = .read
        case countType: kind = .count
        default: return nil
        }
        let threadId = (userInfo["thread_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Sync(kind: kind, threadId: threadId?.isEmpty == false ? threadId : nil,
                    unread: unreadCount(userInfo["unread"]))
    }

    /// A whole number of zero or more, else nil. JSON gives NSNumber, which also carries
    /// booleans and fractions; neither counts, and nor does a number sent as text.
    nonisolated static func unreadCount(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number) else { return nil }
        let count = number.int64Value
        guard count >= 0, count <= Int64(Int32.max) else { return nil }
        return Int(count)
    }

    /// The banner group macOS files a thread's alerts under (the push's `thread-id`).
    nonisolated static func bannerThread(_ threadId: String) -> String { "dm-\(threadId)" }

    /// Whether a delivered banner is a message alert, from `threadId` when one is given.
    /// Matches on the banner group, or on the payload's own `thread_id` if the group differs.
    nonisolated static func isBanner(threadIdentifier: String, userInfo: [AnyHashable: Any], threadId: String?) -> Bool {
        guard let threadId else {
            return threadIdentifier.hasPrefix("dm-") || isDirectMessage(userInfo)
        }
        return threadIdentifier == bannerThread(threadId)
            || (isDirectMessage(userInfo) && userInfo["thread_id"] as? String == threadId)
    }

    /// "1 unread message", "3 unread messages".
    nonisolated static func unreadText(_ count: Int) -> String {
        count == 1 ? "1 unread message" : "\(count) unread messages"
    }
}
