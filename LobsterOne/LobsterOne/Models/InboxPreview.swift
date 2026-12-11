import Foundation

/// One row of the popover's "What's new" card: an unread notification from the bell, or an
/// unread direct message thread. Built from `GET /v1/notifications?unread=true` and
/// `GET /v1/messages/threads`; the card shows the newest few, messages first.
struct InboxItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case message(threadId: String)
        case reaction
        case follower
        case rank
        case achievement
        case town
        case agent
        case other
    }

    let id: String
    let kind: Kind
    /// Who it is from, when a person: drawn bold and as the avatar's initial.
    let person: String?
    let avatarURL: URL?
    /// The line itself, without the person's name in front.
    let action: String
    /// The second line: the message, the post, the board, the badge's blurb.
    let detail: String?
    /// The emoji on the avatar's corner, or the whole avatar when there is no person.
    let emoji: String?
    let at: Date

    var isMessage: Bool {
        if case .message = kind { return true }
        return false
    }

    /// Messages first (they want an answer), then the newest. At most `limit`.
    static func merge(messages: [InboxItem], notifications: [InboxItem], limit: Int = 4) -> [InboxItem] {
        let m = messages.sorted { $0.at > $1.at }
        let n = notifications.sorted { $0.at > $1.at }
        return Array((m + n).prefix(limit))
    }

    /// "now", "4m", "2h", "3d", "5w".
    static func age(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        if s < 7 * 86_400 { return "\(Int(s / 86_400))d" }
        return "\(Int(s / (7 * 86_400)))w"
    }

    /// The first letter of a name, for an avatar without a picture.
    static func initial(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
    }

    /// An https avatar URL, else nil.
    static func avatar(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    nonisolated static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: text) { return d }
        return ISO8601DateFormatter().date(from: text)
    }
}

// MARK: - Wire

/// One row of `GET /v1/notifications`.
struct NotificationListItem: Decodable {
    let id: String
    let type: String?
    let title: String
    let description: String?
    let data: NotificationData?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, type, title, description, data
        case createdAt = "created_at"
    }

    struct NotificationData: Decodable {
        let fromName: String?
        let fromAvatarURL: String?
        let emoji: String?

        enum CodingKeys: String, CodingKey {
            case fromName = "from_name"
            case fromAvatarURL = "from_avatar_url"
            case emoji
        }
    }

    var item: InboxItem? {
        guard let at = InboxItem.parseDate(createdAt) else { return nil }
        let type = self.type ?? ""
        let detail = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detailOrNil = detail?.isEmpty == false ? detail : nil
        let name = data?.fromName?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch type {
        case "leaderboard_kudos", "feed_kudos":
            var action = title
            var person: String?
            if let name, !name.isEmpty, title.hasPrefix(name) {
                person = name
                action = String(title.dropFirst(name.count)).trimmingCharacters(in: .whitespaces)
            }
            return InboxItem(id: id, kind: .reaction, person: person,
                             avatarURL: InboxItem.avatar(data?.fromAvatarURL), action: action,
                             detail: detailOrNil, emoji: data?.emoji ?? "👏", at: at)
        case "new_follower":
            let suffix = " started following you"
            var person = name?.isEmpty == false ? name : nil
            if person == nil, title.hasSuffix(suffix) { person = String(title.dropLast(suffix.count)) }
            let action = person.map { title.hasPrefix($0) ? String(title.dropFirst($0.count)).trimmingCharacters(in: .whitespaces) : "started following you" }
            return InboxItem(id: id, kind: .follower, person: person,
                             avatarURL: InboxItem.avatar(data?.fromAvatarURL), action: action ?? title,
                             detail: detailOrNil, emoji: "👋", at: at)
        case "rank_change":
            return InboxItem(id: id, kind: .rank, person: nil, avatarURL: nil, action: title,
                             detail: detailOrNil, emoji: "📈", at: at)
        case "achievement":
            let prefix = "Achievement Unlocked: "
            let action = title.hasPrefix(prefix) ? "Achievement unlocked: " + title.dropFirst(prefix.count) : title
            return InboxItem(id: id, kind: .achievement, person: nil, avatarURL: nil, action: action,
                             detail: detailOrNil, emoji: "🏆", at: at)
        case "town_invite", "town_visit":
            return InboxItem(id: id, kind: .town, person: nil, avatarURL: nil, action: title,
                             detail: detailOrNil, emoji: "⛵️", at: at)
        case "community_agent":
            return InboxItem(id: id, kind: .agent, person: nil, avatarURL: nil, action: title,
                             detail: detailOrNil, emoji: "🤖", at: at)
        default:
            return InboxItem(id: id, kind: .other, person: nil, avatarURL: nil, action: title,
                             detail: detailOrNil, emoji: type == "system" ? "📣" : "✨", at: at)
        }
    }
}

struct NotificationListResponse: Decodable {
    let notifications: [Lossy<NotificationListItem>]

    var items: [InboxItem] { notifications.compactMap { $0.value?.item } }

    struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

/// `GET /v1/messages/threads`: only what the card needs.
struct MessageThreadsResponse: Decodable {
    let threads: [NotificationListResponse.Lossy<Thread>]

    struct Thread: Decodable {
        let id: String
        let other: Person
        let last: Last
        let unread: Int

        struct Person: Decodable {
            let name: String
            let avatarURL: String?
            enum CodingKeys: String, CodingKey {
                case name
                case avatarURL = "avatar_url"
            }
        }

        struct Last: Decodable {
            let body: String
            let at: String
            let fromMe: Bool
            enum CodingKeys: String, CodingKey {
                case body, at
                case fromMe = "from_me"
            }
        }
    }

    /// Threads with something unread, as card rows.
    var items: [InboxItem] {
        threads.compactMap(\.value).compactMap { t in
            guard t.unread > 0, let at = InboxItem.parseDate(t.last.at) else { return nil }
            let body = t.last.body.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let action = t.unread == 1 ? "sent you a message" : "sent you \(t.unread) messages"
            return InboxItem(id: "dm-\(t.id)", kind: .message(threadId: t.id), person: t.other.name,
                             avatarURL: InboxItem.avatar(t.other.avatarURL), action: action,
                             detail: t.last.fromMe || body.isEmpty ? nil : "\u{201C}\(body)\u{201D}",
                             emoji: "💬", at: at)
        }
    }
}
