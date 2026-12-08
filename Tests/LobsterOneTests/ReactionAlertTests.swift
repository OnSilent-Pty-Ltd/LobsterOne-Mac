import Testing
import Foundation
@testable import LobsterOne

private func reaction(url: String? = nil, unread: Any? = 2) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = ["type": "reaction", "notification_id": "n1",
                                    "aps": ["alert": ["title": "Maya", "body": "🦞 on your row"], "thread-id": "reactions"]]
    if let url { info["url"] = url }
    if let unread { info["unread"] = unread }
    return info
}

private func bell(_ unread: Any?) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = ["aps": ["content-available": 1], "type": "bell"]
    if let unread { info["unread"] = unread }
    return info
}

// MARK: - Parsing

@Test func reactionAndBellPushesParse() {
    #expect(ReactionAlert.bellSync(reaction()) == .init(kind: .reaction, unread: 2))
    #expect(ReactionAlert.bellSync(bell(0)) == .init(kind: .bell, unread: 0))
    let json = (try? JSONSerialization.jsonObject(with: Data(#"{"aps":{"content-available":1},"type":"bell","unread":5}"#.utf8)))
        as? [AnyHashable: Any] ?? [:]
    #expect(ReactionAlert.bellSync(json) == .init(kind: .bell, unread: 5))
}

@Test func otherPushesAreNotBellSyncs() {
    #expect(ReactionAlert.bellSync(["type": "dm", "thread_id": "t1"]) == nil)
    #expect(ReactionAlert.bellSync(["type": "dm_read", "unread": 1]) == nil)
    #expect(ReactionAlert.bellSync(["town_clear": ["a"]]) == nil)
    #expect(ReactionAlert.bellSync([:]) == nil)
}

@Test func oddBellUnreadIsIgnoredButThePushStillCounts() {
    for value: Any? in [nil, -1, "4", 2.5, true, NSNull(), [1]] {
        let sync = ReactionAlert.bellSync(bell(value))
        #expect(sync?.kind == .bell)
        #expect(sync?.unread == nil, "\(String(describing: value))")
    }
    #expect(ReactionAlert.bellSync(reaction(unread: "x"))?.unread == nil)
}

// MARK: - Click

@Test func reactionClickOpensOnlyAppLinks() {
    let link = "https://app.lobsterone.ai/leaderboard?row=me"
    #expect(ReactionAlert.openURL(reaction(url: link))?.absoluteString == link)
    for bad in ["http://app.lobsterone.ai/x", "https://evil.example/x", "https://app.lobsterone.ai.evil.example/",
                "https://someone@app.lobsterone.ai/x", "javascript:alert(1)", "not a url"] {
        #expect(ReactionAlert.openURL(reaction(url: bad))?.absoluteString == "https://app.lobsterone.ai/notifications", "\(bad)")
    }
    #expect(ReactionAlert.openURL(reaction())?.absoluteString == "https://app.lobsterone.ai/notifications")
}

// MARK: - Banners

@Test func reactionBannersMatchByGroupOrPayload() {
    #expect(ReactionAlert.isBanner(threadIdentifier: "reactions", userInfo: [:]))
    #expect(ReactionAlert.isBanner(threadIdentifier: "", userInfo: reaction()))
    #expect(!ReactionAlert.isBanner(threadIdentifier: "dm-t1", userInfo: ["type": "dm"]))
    #expect(!ReactionAlert.isBanner(threadIdentifier: "town", userInfo: ["invite_id": "a"]))
    #expect(!ReactionAlert.isBanner(threadIdentifier: "reactions-old", userInfo: [:]))
}

// MARK: - Bell badge

@Test func openingThePopoverClearsTheBadgeUntilSomethingNewArrives() {
    var badge = BellBadge()
    badge.update(unread: 3)
    #expect(badge.shown == 3)
    badge.popoverOpened()
    #expect(badge.shown == 0)
    // A poll, a push or a late answer repeating the old total doesn't bring it back.
    badge.update(unread: 3)
    #expect(badge.shown == 0)
    // A new reaction does, with the whole total.
    badge.update(unread: 4)
    #expect(badge.shown == 4)
}

@Test func readingElsewhereLowersWhatWasSeen() {
    var badge = BellBadge()
    badge.update(unread: 3)
    badge.popoverOpened()
    badge.update(unread: 0)
    #expect(badge.shown == 0)
    // After all were read on the web, the next one shows.
    badge.update(unread: 1)
    #expect(badge.shown == 1)
    badge.update(unread: -2)
    #expect(badge.shown == 0)
}

@Test func bellAnswersOverlappingAMarkReadAreDroppedUnlessZero() {
    #expect(PollingService.bellAnswerUsable(3, markReadOverlapped: false))
    #expect(!PollingService.bellAnswerUsable(3, markReadOverlapped: true))
    #expect(PollingService.bellAnswerUsable(0, markReadOverlapped: true))
}

@MainActor @Test func pushedBellCountShowsAndZeroClearsReactionBanners() {
    let polling = PollingService(activityMonitor: ActivityMonitor(idleThreshold: 1800))
    var cleared = 0
    polling.onNoUnreadNotifications = { cleared += 1 }
    polling.applyPushedNotificationsUnread(2)
    #expect(polling.unreadNotificationCount == 2)
    #expect(cleared == 0)
    polling.applyPushedNotificationsUnread(0)
    #expect(polling.unreadNotificationCount == 0)
    #expect(cleared == 1)
    polling.applyPushedNotificationsUnread(0)
    #expect(cleared == 2)
}
