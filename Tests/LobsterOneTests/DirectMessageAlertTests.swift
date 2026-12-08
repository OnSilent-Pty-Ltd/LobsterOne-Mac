import Testing
import Foundation
@testable import LobsterOne

private func dm(url: String? = nil, thread: String? = nil) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = ["type": "dm", "aps": ["alert": ["title": "Maya", "body": "hi"], "thread-id": "dm-t1"]]
    if let url { info["url"] = url }
    if let thread { info["thread_id"] = thread }
    return info
}

// MARK: - Count

@Test func countDecodesUnreadMessages() throws {
    let json = #"{"unread": 2, "messages_unread": 4}"#.data(using: .utf8)!
    let response = try JSONDecoder().decode(NotificationCountResponse.self, from: json)
    #expect(response.unread == 2)
    #expect(response.messagesUnread == 4)
}

@Test func countWithoutUnreadMessagesStillParses() throws {
    // Older backends send no messages_unread; a wrong type must not sink the whole count either.
    let old = try JSONDecoder().decode(NotificationCountResponse.self, from: #"{"unread": 5}"#.data(using: .utf8)!)
    #expect(old.unread == 5)
    #expect(old.messagesUnread == nil)
    let odd = try JSONDecoder().decode(NotificationCountResponse.self, from: #"{"unread": 1, "messages_unread": "x"}"#.data(using: .utf8)!)
    #expect(odd.unread == 1)
    #expect(odd.messagesUnread == nil)
    let null = try JSONDecoder().decode(NotificationCountResponse.self, from: #"{"unread": 1, "messages_unread": null}"#.data(using: .utf8)!)
    #expect(null.messagesUnread == nil)
}

@Test func unreadMessagesWording() {
    #expect(DirectMessageAlert.unreadText(1) == "1 unread message")
    #expect(DirectMessageAlert.unreadText(3) == "3 unread messages")
}

// MARK: - Push

@Test func onlyDmPushesAreMessages() {
    #expect(DirectMessageAlert.isDirectMessage(dm()))
    #expect(!DirectMessageAlert.isDirectMessage(["invite_id": "abc"]))
    #expect(!DirectMessageAlert.isDirectMessage(["type": "town"]))
    #expect(!DirectMessageAlert.isDirectMessage([:]))
}

@Test func clickOpensThePayloadLink() {
    let link = "https://app.lobsterone.ai/messages?thread=t1"
    #expect(DirectMessageAlert.openURL(dm(url: link, thread: "t1"))?.absoluteString == link)
    #expect(DirectMessageAlert.openURL(dm(url: "https://APP.lobsterone.ai/messages?thread=t1"))?.host == "APP.lobsterone.ai")
}

@Test func linksOffTheAppHostAreNeverOpened() {
    let bad = [
        "http://app.lobsterone.ai/messages?thread=t1",
        "https://evil.example/messages?thread=t1",
        "https://app.lobsterone.ai.evil.example/messages",
        "https://lobsterone.ai/messages",
        "https://api.lobsterone.ai/messages",
        "https://someone@app.lobsterone.ai/messages",
        "https://app.lobsterone.ai:8443/messages",
        "javascript:alert(1)",
        "file:///etc/passwd",
        "not a url",
    ]
    for text in bad {
        #expect(DirectMessageAlert.openURL(dm(url: text)) == nil, "\(text)")
    }
}

@Test func badLinkFallsBackToTheThreadBuiltHere() {
    let url = DirectMessageAlert.openURL(dm(url: "https://evil.example/x", thread: "t1"))
    #expect(url?.absoluteString == "https://app.lobsterone.ai/messages?thread=t1")
    #expect(DirectMessageAlert.openURL(dm(thread: "t1"))?.absoluteString == "https://app.lobsterone.ai/messages?thread=t1")
    // An odd id can't break out of the query.
    #expect(DirectMessageAlert.threadURL(threadId: "a&b=c#d")?.absoluteString
            == "https://app.lobsterone.ai/messages?thread=a%26b%3Dc%23d")
    #expect(DirectMessageAlert.openURL(dm(thread: "  ")) == nil)
    #expect(DirectMessageAlert.openURL(dm()) == nil)
}

// MARK: - Silent pushes

private func silent(_ type: String, thread: Any? = "t1", unread: Any? = 3) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = ["aps": ["content-available": 1], "type": type]
    if let thread { info["thread_id"] = thread }
    if let unread { info["unread"] = unread }
    return info
}

/// As APNs hands it over: parsed from JSON, so numbers are NSNumber.
private func fromJSON(_ json: String) -> [AnyHashable: Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [AnyHashable: Any] ?? [:]
}

@Test func readAndCountPushesParse() {
    #expect(DirectMessageAlert.sync(silent("dm_read")) == .init(kind: .read, threadId: "t1", unread: 3))
    #expect(DirectMessageAlert.sync(silent("dm_count", unread: 0)) == .init(kind: .count, threadId: "t1", unread: 0))
    let json = fromJSON(#"{"aps":{"content-available":1},"type":"dm_read","thread_id":"t9","unread":2}"#)
    #expect(DirectMessageAlert.sync(json) == .init(kind: .read, threadId: "t9", unread: 2))
}

@Test func otherPushesAreNotSyncs() {
    #expect(DirectMessageAlert.sync(dm(thread: "t1")) == nil)
    #expect(DirectMessageAlert.sync(["town_clear": ["a"]]) == nil)
    #expect(DirectMessageAlert.sync(["invite_id": "abc"]) == nil)
    #expect(DirectMessageAlert.sync([:]) == nil)
}

@Test func oddUnreadIsIgnoredButThePushStillCounts() {
    for value: Any? in [nil, -1, "4", 2.5, true, NSNull(), [1], 1 << 40] {
        let sync = DirectMessageAlert.sync(silent("dm_count", unread: value))
        #expect(sync?.kind == .count)
        #expect(sync?.unread == nil, "\(String(describing: value))")
    }
    for json in [#"{"type":"dm_count","unread":true}"#, #"{"type":"dm_count","unread":1.5}"#,
                 #"{"type":"dm_count","unread":-2}"#, #"{"type":"dm_count","unread":"3"}"#] {
        #expect(DirectMessageAlert.sync(fromJSON(json))?.unread == nil, "\(json)")
    }
    #expect(DirectMessageAlert.sync(fromJSON(#"{"type":"dm_count","unread":7}"#))?.unread == 7)
}

@Test func missingOrBlankThreadIsNil() {
    #expect(DirectMessageAlert.sync(silent("dm_read", thread: nil))?.threadId == nil)
    #expect(DirectMessageAlert.sync(silent("dm_read", thread: "  "))?.threadId == nil)
    #expect(DirectMessageAlert.sync(silent("dm_read", thread: 42))?.threadId == nil)
}

@Test func bannersMatchByThreadGroupOrPayload() {
    #expect(DirectMessageAlert.isBanner(threadIdentifier: "dm-t1", userInfo: [:], threadId: "t1"))
    #expect(!DirectMessageAlert.isBanner(threadIdentifier: "dm-t12", userInfo: [:], threadId: "t1"))
    #expect(!DirectMessageAlert.isBanner(threadIdentifier: "dm-t2", userInfo: dm(thread: "t2"), threadId: "t1"))
    #expect(DirectMessageAlert.isBanner(threadIdentifier: "", userInfo: dm(thread: "t1"), threadId: "t1"))
    // A town invite or a pace alert is never a message banner.
    #expect(!DirectMessageAlert.isBanner(threadIdentifier: "town", userInfo: ["invite_id": "t1"], threadId: "t1"))
    #expect(!DirectMessageAlert.isBanner(threadIdentifier: "town", userInfo: ["invite_id": "t1"], threadId: nil))
    // With no thread given, every message banner matches.
    #expect(DirectMessageAlert.isBanner(threadIdentifier: "dm-t1", userInfo: [:], threadId: nil))
    #expect(DirectMessageAlert.isBanner(threadIdentifier: "", userInfo: dm(), threadId: nil))
}
