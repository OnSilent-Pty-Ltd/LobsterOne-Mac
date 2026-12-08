import Foundation

/// A push about the bell: someone reacted to the person's leaderboard row or gave kudos on their
/// feed post. The alert `{ "aps": { "alert", "thread-id": "reactions" }, "type": "reaction",
/// "notification_id", "unread", "url" }` shows as sent; the silent
/// `{ "aps": { "content-available": 1 }, "type": "bell", "unread" }` follows a reaction that got
/// no banner, or notifications marked read elsewhere. Both carry the bell's new total.
enum ReactionAlert {
    nonisolated static let type = "reaction"
    nonisolated static let bellType = "bell"
    /// The banner group macOS files reaction alerts under.
    nonisolated static let bannerThread = "reactions"

    nonisolated static func isReaction(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["type"] as? String == type
    }

    /// What a `reaction` or `bell` push says about the bell.
    struct BellSync: Equatable {
        enum Kind: Equatable { case reaction, bell }
        let kind: Kind
        /// Nil when missing or not a whole number of zero or more: then only the count call runs.
        let unread: Int?
    }

    /// Nil for anything that isn't a `reaction` or `bell` push.
    nonisolated static func bellSync(_ userInfo: [AnyHashable: Any]) -> BellSync? {
        let kind: BellSync.Kind
        switch userInfo["type"] as? String {
        case type: kind = .reaction
        case bellType: kind = .bell
        default: return nil
        }
        return BellSync(kind: kind, unread: DirectMessageAlert.unreadCount(userInfo["unread"]))
    }

    /// The page a click opens: the payload's `url` when it is https on the app's own host,
    /// otherwise the notifications page.
    nonisolated static func openURL(_ userInfo: [AnyHashable: Any]) -> URL? {
        if let text = userInfo["url"] as? String, let url = URL(string: text), DirectMessageAlert.isAppURL(url) {
            return url
        }
        return URL(string: "\(Constants.appURL)/notifications")
    }

    /// Whether a delivered banner is a reaction alert, by banner group or by payload.
    nonisolated static func isBanner(threadIdentifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        threadIdentifier == bannerThread || isReaction(userInfo)
    }
}

/// The bell badge in the menu bar. Opening the popover counts as seeing what is there, so the
/// badge goes even though the backend still says unread; it comes back only when the count rises
/// past what was seen. Pushes, the poll and a mark-read still in flight can then report the old
/// total as often as they like without the badge fighting the popover.
struct BellBadge: Equatable {
    /// The backend's last total.
    private(set) var unread = 0
    /// The total when the popover last opened, lowered as notifications are read elsewhere.
    private(set) var seen = 0

    /// What the menu bar shows: the whole total once something new arrived, else nothing.
    var shown: Int { unread > seen ? unread : 0 }

    mutating func update(unread count: Int) {
        unread = max(0, count)
        seen = min(seen, unread)
    }

    mutating func popoverOpened() {
        seen = unread
    }
}
