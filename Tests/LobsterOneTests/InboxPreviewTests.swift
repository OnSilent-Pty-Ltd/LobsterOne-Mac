import Foundation
import Testing
@testable import LobsterOne

@MainActor
@Test func reactionRowsPutThePersonFirst() throws {
    let json = """
    {"notifications":[
      {"id":"n1","type":"leaderboard_kudos","title":"Dev Patel gave you 🔥","description":"On the Everyone today leaderboard",
       "data":{"from_name":"Dev Patel","from_avatar_url":"https://cdn.example/dev.png","emoji":"🔥"},"read":false,
       "created_at":"2026-12-11T03:00:00.000Z"},
      {"id":"n2","type":"achievement","title":"Achievement Unlocked: Night Owl","description":"Five nights running",
       "data":{"achievement_slug":"night-owl"},"read":false,"created_at":"2026-12-11T02:00:00Z"},
      {"id":"n3","type":"mystery","title":"Something new","description":"","data":null,"created_at":"2026-12-11T01:00:00Z"},
      {"id":"bad"}
    ],"unread_count":3}
    """
    let items = try JSONDecoder().decode(NotificationListResponse.self, from: Data(json.utf8)).items
    #expect(items.count == 3)
    #expect(items[0].kind == .reaction)
    #expect(items[0].person == "Dev Patel")
    #expect(items[0].action == "gave you 🔥")
    #expect(items[0].emoji == "🔥")
    #expect(items[0].avatarURL?.absoluteString == "https://cdn.example/dev.png")
    #expect(items[1].kind == .achievement)
    #expect(items[1].action == "Achievement unlocked: Night Owl")
    #expect(items[1].person == nil)
    #expect(items[2].kind == .other)
    #expect(items[2].detail == nil)
}

@MainActor
@Test func onlyUnreadThreadsBecomeRows() throws {
    let json = """
    {"threads":[
      {"id":"t1","other":{"id":"u1","name":"Maya Okafor","avatar_url":null,"level":3},
       "last":{"body":"How do you keep cost that low\\non Opus?","at":"2026-12-11T03:10:00.000Z","from_me":false},"unread":1,"blocked":false},
      {"id":"t2","other":{"id":"u2","name":"Aiko","avatar_url":"http://insecure/a.png"},
       "last":{"body":"ok","at":"2026-12-11T03:11:00.000Z","from_me":false},"unread":0,"blocked":false},
      {"id":"t3","other":{"id":"u3","name":"Lena","avatar_url":"http://insecure/a.png"},
       "last":{"body":"see you","at":"2026-12-11T03:12:00.000Z","from_me":true},"unread":2,"blocked":false}
    ]}
    """
    let items = try JSONDecoder().decode(MessageThreadsResponse.self, from: Data(json.utf8)).items
    #expect(items.map(\.id) == ["dm-t1", "dm-t3"])
    #expect(items[0].kind == .message(threadId: "t1"))
    #expect(items[0].action == "sent you a message")
    #expect(items[0].detail == "\u{201C}How do you keep cost that low on Opus?\u{201D}")
    #expect(items[1].action == "sent you 2 messages")
    #expect(items[1].detail == nil) // my own last line is not quoted back
    #expect(items[1].avatarURL == nil) // http is not loaded
}

@MainActor
@Test func messagesComeFirstThenNewest() {
    func item(_ id: String, _ message: Bool, _ minutesAgo: Double) -> InboxItem {
        InboxItem(id: id, kind: message ? .message(threadId: id) : .reaction, person: "P", avatarURL: nil,
                  action: "x", detail: nil, emoji: nil, at: Date(timeIntervalSince1970: 10_000 - minutesAgo * 60))
    }
    let merged = InboxItem.merge(messages: [item("m-old", true, 50), item("m-new", true, 5)],
                                 notifications: [item("n-old", false, 40), item("n-new", false, 1), item("n-x", false, 90)],
                                 limit: 4)
    #expect(merged.map(\.id) == ["m-new", "m-old", "n-new", "n-old"])
}

@MainActor
@Test func agesAreShort() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(InboxItem.age(now.addingTimeInterval(-20), now: now) == "now")
    #expect(InboxItem.age(now.addingTimeInterval(-4 * 60), now: now) == "4m")
    #expect(InboxItem.age(now.addingTimeInterval(-2 * 3600), now: now) == "2h")
    #expect(InboxItem.age(now.addingTimeInterval(-3 * 86_400), now: now) == "3d")
    #expect(InboxItem.age(now.addingTimeInterval(-15 * 86_400), now: now) == "2w")
    #expect(InboxItem.age(now.addingTimeInterval(60), now: now) == "now")
}

@MainActor
@Test func pruneDropsTheSideThatWasRead() {
    let service = InboxService(items: [
        InboxItem(id: "dm-1", kind: .message(threadId: "1"), person: "A", avatarURL: nil, action: "x", detail: nil, emoji: nil, at: Date()),
        InboxItem(id: "n1", kind: .reaction, person: "B", avatarURL: nil, action: "y", detail: nil, emoji: nil, at: Date()),
    ])
    service.prune(notifications: 0, messages: 1)
    #expect(service.items.map(\.id) == ["dm-1"])
    service.clear()
    #expect(service.items.isEmpty)
}

@MainActor
@Test func aCountArrivingDoesNotDropTheOtherSide() {
    let controller = StatusBarController(dashboard: DashboardService(today: nil, burn: nil, state: .loading), inbox: InboxService(items: [
        InboxItem(id: "dm-1", kind: .message(threadId: "1"), person: "A", avatarURL: nil, action: "x", detail: nil, emoji: nil, at: Date()),
        InboxItem(id: "n1", kind: .reaction, person: "B", avatarURL: nil, action: "y", detail: nil, emoji: nil, at: Date()),
    ]))
    // The bell total lands before the messages total: the message row stays.
    controller.notificationsUnreadChanged(3)
    controller.messagesUnreadChanged(1)
    #expect(controller.inbox.items.map(\.id) == ["dm-1", "n1"])
    // The bell is read: only its rows go.
    controller.notificationsUnreadChanged(0)
    #expect(controller.inbox.items.map(\.id) == ["dm-1"])
    controller.messagesUnreadChanged(0)
    #expect(controller.inbox.items.isEmpty)
}

@MainActor
@Test func aZeroThatWasAlreadyZeroKeepsTheCard() {
    let controller = StatusBarController(dashboard: DashboardService(today: nil, burn: nil, state: .loading), inbox: InboxService(items: [
        InboxItem(id: "n1", kind: .reaction, person: "B", avatarURL: nil, action: "y", detail: nil, emoji: nil, at: Date()),
    ]))
    // The messages total (0) lands before the bell total: nothing was read, so the row stays.
    controller.messagesUnreadChanged(0)
    controller.notificationsUnreadChanged(1)
    #expect(controller.inbox.items.map(\.id) == ["n1"])
}

@MainActor
@Test func followersAndRankClimbsBecomeRows() throws {
    let json = """
    {"notifications":[
      {"id":"f1","type":"new_follower","title":"Maya Okafor started following you",
       "description":"Follow back to race them on your Following board.",
       "data":{"from_user_id":"u1","from_name":"Maya Okafor","from_avatar_url":null,"from_slug":"maya","follows_back":false},
       "created_at":"2026-12-11T03:00:00.000Z"},
      {"id":"f2","type":"new_follower","title":"Dev started following you","description":"","data":{},
       "created_at":"2026-12-11T02:30:00.000Z"},
      {"id":"r1","type":"rank_change","title":"You're #7 on the weekly Lines board",
       "description":"Up 5 places since yesterday. Top 10 now.",
       "data":{"lb_scope":"global","lb_period":"7d","lb_metric":"lines_net","rank":7,"previous_rank":12,"tier":10},
       "created_at":"2026-12-11T00:20:00Z"}
    ],"unread_count":3}
    """
    let items = try JSONDecoder().decode(NotificationListResponse.self, from: Data(json.utf8)).items
    #expect(items[0].kind == .follower)
    #expect(items[0].person == "Maya Okafor")
    #expect(items[0].action == "started following you")
    #expect(items[0].emoji == "👋")
    // An older row without data: the name comes from the title.
    #expect(items[1].person == "Dev")
    #expect(items[1].action == "started following you")
    #expect(items[2].kind == .rank)
    #expect(items[2].person == nil)
    #expect(items[2].action == "You're #7 on the weekly Lines board")
    #expect(items[2].detail == "Up 5 places since yesterday. Top 10 now.")
}
