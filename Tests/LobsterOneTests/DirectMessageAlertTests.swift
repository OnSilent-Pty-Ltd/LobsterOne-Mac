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
