import Testing
import Foundation
@testable import LobsterOne

@MainActor @Test func pollingIntervalActiveIs300Seconds() {
    let polling = PollingService(activityMonitor: ActivityMonitor(idleThreshold: 1800))
    #expect(polling.activeInterval == 300)
    #expect(polling.idleInterval == 900)
}

@MainActor @Test func pollingServiceCalculatesCorrectInterval() {
    let polling = PollingService(activityMonitor: ActivityMonitor(idleThreshold: 1800))
    #expect(polling.currentInterval(secondsSinceLastInput: 0) == 300)
    #expect(polling.currentInterval(secondsSinceLastInput: 1799) == 300)
    #expect(polling.currentInterval(secondsSinceLastInput: 1800) == 900)
    #expect(polling.currentInterval(secondsSinceLastInput: 7200) == 900)
}

@MainActor @Test func pollingIntervalCollapsesToBlockedCadenceWhenPolicyIsBlock() {
    let activity = ActivityMonitor(idleThreshold: 1800)
    let policy = ClientPolicyService(defaults: UserDefaults(suiteName: "polling-test-\(UUID().uuidString)")!)
    let svc = PollingService(activityMonitor: activity, clientPolicy: policy)

    // Active user, normal policy → activeInterval (300 s).
    #expect(svc.currentInterval(secondsSinceLastInput: 0) == Constants.pollingActiveInterval)

    // Active user, blocked → fast-poll (60 s).
    policy.update(ClientPolicy(level: .block, message: "x", downloadUrl: "y"))
    #expect(svc.currentInterval(secondsSinceLastInput: 0) == Constants.pollingBlockedInterval)

    // Idle user, blocked → still fast-poll (block dominates idle).
    #expect(svc.currentInterval(secondsSinceLastInput: 9999) == Constants.pollingBlockedInterval)

    // Recovery → normal cadence resumes.
    policy.update(ClientPolicy(level: .ok))
    #expect(svc.currentInterval(secondsSinceLastInput: 0) == Constants.pollingActiveInterval)
}

@MainActor
@Test func pollingIntervalIsOneMinuteWhileScreensaverShows() {
    let service = PollingService()
    service.isScreensaverShowing = { true }
    #expect(service.currentInterval(secondsSinceLastInput: 0) == 60)
    #expect(service.currentInterval(secondsSinceLastInput: 3600) == 60)

    service.isScreensaverShowing = { false }
    #expect(service.currentInterval(secondsSinceLastInput: 3600) == 900)
}

@Test func popoverRefreshIsThrottledToFifteenSeconds() {
    let now = Date()
    #expect(PollingService.popoverRefreshDue(last: nil, now: now))
    #expect(!PollingService.popoverRefreshDue(last: now, now: now))
    #expect(!PollingService.popoverRefreshDue(last: now.addingTimeInterval(-14), now: now))
    #expect(PollingService.popoverRefreshDue(last: now.addingTimeInterval(-15), now: now))
    // A clock set back doesn't lock it out.
    #expect(PollingService.popoverRefreshDue(last: now.addingTimeInterval(60), now: now))
}

@MainActor @Test func pushedMessageCountShowsAndZeroClearsBanners() {
    let polling = PollingService(activityMonitor: ActivityMonitor(idleThreshold: 1800))
    var cleared = 0
    polling.onNoUnreadMessages = { cleared += 1 }
    polling.applyPushedMessagesUnread(4)
    #expect(polling.messagesUnread == 4)
    #expect(cleared == 0)
    polling.applyPushedMessagesUnread(0)
    #expect(polling.messagesUnread == 0)
    #expect(cleared == 1)
    // Zero again still clears: a banner may have come in since.
    polling.applyPushedMessagesUnread(0)
    #expect(cleared == 2)
}
