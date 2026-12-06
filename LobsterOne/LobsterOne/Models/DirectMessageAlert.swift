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

    /// "1 unread message", "3 unread messages".
    nonisolated static func unreadText(_ count: Int) -> String {
        count == 1 ? "1 unread message" : "\(count) unread messages"
    }
}
