import Testing
import Foundation
@testable import LobsterOne

private func quota(percent: Double, resetsIn minutes: Double?, offline: Bool = false, now: Date) -> QuotaState {
    var state = QuotaState.empty
    state.isOffline = offline
    state.percentUsed = percent
    state.isRealQuota = true
    state.tokensPerMinute = 10_400
    var anthropic = AnthropicQuotaState()
    anthropic.fiveHourResetsAt = minutes.map { now.addingTimeInterval($0 * 60) }
    anthropic.sevenDayPct = 58
    state.anthropicState = anthropic
    return state
}

@Test func dashboardSessionIsHiddenWhileOffline() {
    let now = Date()
    #expect(DashboardSession.from(nil) == nil)
    #expect(DashboardSession.from(quota(percent: 40, resetsIn: 120, offline: true, now: now)) == nil)
    #expect(DashboardSession.from(quota(percent: 40, resetsIn: 120, now: now))?.weekPercent == 58)
}

@Test func dashboardSessionHeadlineSaysThePace() throws {
    let now = Date()
    // 41% three hours into a five-hour window: on pace, two hours left.
    let calm = try #require(DashboardSession.from(quota(percent: 41, resetsIn: 120, now: now)))
    #expect(calm.headline(now: now) == ("On pace.", "Resets in 2h."))
    #expect(calm.rateText == "10K tokens a minute")
    // 80% one hour in: the cap alerts' projection says it runs out before the reset.
    let fast = try #require(DashboardSession.from(quota(percent: 80, resetsIn: 240, now: now)))
    #expect(fast.headline(now: now).top == "Fast pace.")
    #expect(fast.headline(now: now).accent.hasPrefix("Capped in "))
    // No reset time: the percentage stands in.
    let unknown = try #require(DashboardSession.from(quota(percent: 92, resetsIn: nil, now: now)))
    #expect(unknown.headline(now: now) == ("Nearly used up.", "92% used."))
}

@Test func dashboardCompareTodayWithTheDaysBefore() {
    #expect(DashboardCompare.change([100, 100, 100, 118]).map { ($0 * 100).rounded() } == 18)
    #expect(DashboardCompare.change([100, 200, 50]).map { ($0 * 100).rounded() } == -67)
    // Empty days don't drag the average down; too little history says nothing.
    #expect(DashboardCompare.change([0, 0, 100, 100, 100]) == 0)
    #expect(DashboardCompare.change([0, 0, 0, 100]) == nil)
    #expect(DashboardCompare.chip(0.181) == "18%")
    #expect(DashboardCompare.chip(0.001) == "same as usual")
}
