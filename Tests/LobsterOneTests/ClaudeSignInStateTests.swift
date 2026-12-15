import Testing
import Foundation
@testable import LobsterOne

// Fixed zone so "today", "tomorrow" and 07:00 don't depend on the machine running the tests.
private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Paris")!
    return c
}()

/// 15 Dec 2026 at the given local time in Paris.
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

private func credentials(_ json: String) throws -> ClaudeOAuthCredentials? {
    try JSONDecoder().decode(ClaudeCredentialsFile.self, from: Data(json.utf8)).claudeAiOauth
}

private let now = at(10)

// MARK: - State from the Keychain JSON

@Test func blankedLoginIsEnded() throws {
    // What the CLI writes when the login hits its time limit: tokens blanked, the rest kept.
    let ended = at(9)
    let json = """
    {"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"loginEnded":"time_limit",
     "refreshTokenExpiresAt":\(ms(ended)),"scopes":["user:inference"],"subscriptionType":"max","rateLimitTier":"default_claude_max_5x"}}
    """
    let creds = try #require(try credentials(json))
    #expect(!creds.hasTokens)
    #expect(creds.loginEnded == "time_limit")
    let state = ClaudeSignInState(creds, now: now)
    #expect(state == .ended(since: Date(timeIntervalSince1970: Double(ms(ended)) / 1000)))
    #expect(state.isEnded)
    #expect(state.reportValue == "ended")
}

@Test func blankedLoginWithoutEndDateIsStillEnded() throws {
    let json = #"{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"loginEnded":"time_limit"}}"#
    #expect(ClaudeSignInState(try credentials(json), now: now) == .ended(since: nil))
}

@Test func loginDroppedEarlyKeepsItsEndDate() throws {
    let end = at(10, day: 30)
    let json = """
    {"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"loginEnded":"revoked","refreshTokenExpiresAt":\(ms(end))}}
    """
    #expect(ClaudeSignInState(try credentials(json), now: now) == .ended(since: end))
}

@Test func pastEndIsEndedEvenBeforeTheCLIBlanksTheTokens() throws {
    let json = """
    {"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":\(ms(at(11))),"refreshTokenExpiresAt":\(ms(at(9, 30)))}}
    """
    #expect(ClaudeSignInState(try credentials(json), now: now).isEnded)
}

@Test func nearEndIsEndingSoon() throws {
    let end = at(15)
    let json = """
    {"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":\(ms(at(18))),"refreshTokenExpiresAt":\(ms(end)),"subscriptionType":"max"}}
    """
    let state = ClaudeSignInState(try credentials(json), now: now)
    #expect(state == .endingSoon(endsAt: Date(timeIntervalSince1970: Double(ms(end)) / 1000)))
    #expect(state.reportValue == "ending_soon")
}

@Test func healthyLoginIsOk() throws {
    let end = at(10, day: 30)
    let json = """
    {"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":\(ms(at(18))),"refreshTokenExpiresAt":\(ms(end)),"subscriptionType":"max"}}
    """
    let state = ClaudeSignInState(try credentials(json), now: now)
    #expect(state == .ok(endsAt: Date(timeIntervalSince1970: Double(ms(end)) / 1000)))
    #expect(state.reportValue == "ok")
}

@Test func olderCLIWithoutEndDateIsOk() throws {
    // Credentials written before the CLI recorded the login's end.
    let json = #"{"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1,"subscriptionType":"pro"}}"#
    #expect(ClaudeSignInState(try credentials(json), now: now) == .ok(endsAt: nil))
}

@Test func noCredentialsIsUnknownAndNeverReported() throws {
    #expect(ClaudeSignInState(nil, now: now) == .unknown)
    #expect(ClaudeSignInState(try credentials(#"{"mcpOAuth":{}}"#), now: now) == .unknown)
    // Blank tokens without the CLI's marker: not a login we can explain, so say nothing.
    let json = #"{"claudeAiOauth":{"accessToken":"","expiresAt":0}}"#
    #expect(ClaudeSignInState(try credentials(json), now: now) == .unknown)
    #expect(ClaudeSignInState.unknown.reportValue == nil)
}

// MARK: - Backend report

@Test func reportBodyHasStateAndUTCEndOnly() throws {
    let end = Date(timeIntervalSince1970: 1_797_000_000)
    let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ClaudeLoginPayload(state: "ending_soon", endsAt: end))) as? [String: Any]
    #expect(body?.keys.sorted() == ["ends_at", "state"])
    #expect(body?["state"] as? String == "ending_soon")
    #expect(body?["ends_at"] as? String == "2026-12-11T14:40:00Z")
}

@Test func reportBodyWithoutEndSendsNull() throws {
    let data = try JSONEncoder().encode(ClaudeLoginPayload(state: "ended", endsAt: nil))
    #expect(String(decoding: data, as: UTF8.self).contains(#""ends_at":null"#))
}

@Test func reportGoesOnChangeAndHourly() {
    let ok = ClaudeLoginPayload(state: "ok", endsAt: at(10, day: 30))
    let soon = ClaudeLoginPayload(state: "ending_soon", endsAt: at(10, day: 30))
    #expect(AnthropicQuotaService.loginReportDue(ok, last: nil, lastAt: nil, now: now))
    #expect(!AnthropicQuotaService.loginReportDue(ok, last: ok, lastAt: now.addingTimeInterval(-59 * 60), now: now))
    #expect(AnthropicQuotaService.loginReportDue(ok, last: ok, lastAt: now.addingTimeInterval(-60 * 60), now: now))
    #expect(AnthropicQuotaService.loginReportDue(soon, last: ok, lastAt: now.addingTimeInterval(-60), now: now))
}

// MARK: - Notification timeline

private typealias Notifier = ClaudeSignInNotifier

private func ledger(_ sent: Set<Notifier.Stage> = [], endedNoticeAt: Date? = nil) -> Notifier.Ledger {
    Notifier.Ledger(episode: 0, sent: sent, endedNoticeAt: endedNoticeAt)
}

@Test func dayBeforeThenTwoHoursThenEnded() {
    let end = at(18, day: 16)
    #expect(Notifier.due(.ok(endsAt: end), ledger: ledger(), now: at(17), active: true, calendar: calendar) == nil)
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger(), now: at(19), active: false, calendar: calendar) == .dayBefore)
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger([.dayBefore]), now: at(12, day: 16), active: false, calendar: calendar) == nil)
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger([.dayBefore]), now: at(16, day: 16), active: false, calendar: calendar) == .twoHours)
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger([.dayBefore, .twoHours]), now: at(17, day: 16), active: false, calendar: calendar) == nil)
    #expect(Notifier.due(.ended(since: end), ledger: ledger([.dayBefore, .twoHours]), now: at(18, 5, day: 16), active: false, calendar: calendar) == .ended)
}

@Test func lateStartSkipsStraightToTheCurrentStep() {
    let end = at(11)
    // Launched with 1 hour left: only the two-hour warning, never "tomorrow" after it.
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger(), now: now, active: true, calendar: calendar) == .twoHours)
    #expect(Notifier.due(.endingSoon(endsAt: end), ledger: ledger([.dayBefore, .twoHours]), now: now, active: true, calendar: calendar) == nil)
}

@Test func morningReminderWaitsForANewDayAfterSevenAndThePerson() {
    let state = ClaudeSignInState.ended(since: at(18))
    let sent = ledger([.dayBefore, .twoHours, .ended], endedNoticeAt: at(18, 5))
    // Same evening: nothing more.
    #expect(Notifier.due(state, ledger: sent, now: at(22), active: true, calendar: calendar) == nil)
    // Next day, before seven.
    #expect(Notifier.due(state, ledger: sent, now: at(6, 30, day: 16), active: true, calendar: calendar) == nil)
    // After seven but away from the Mac.
    #expect(Notifier.due(state, ledger: sent, now: at(8, day: 16), active: false, calendar: calendar) == nil)
    #expect(Notifier.due(state, ledger: sent, now: at(8, day: 16), active: true, calendar: calendar) == .nextMorning)
    // Once only.
    var done = sent
    done.sent.insert(.nextMorning)
    #expect(Notifier.due(state, ledger: done, now: at(8, day: 17), active: true, calendar: calendar) == nil)
}

@Test func unknownAndOkNeverNotify() {
    #expect(Notifier.due(.unknown, ledger: ledger(), now: now, active: true, calendar: calendar) == nil)
    #expect(Notifier.due(.ok(endsAt: nil), ledger: ledger(), now: now, active: true, calendar: calendar) == nil)
}

@Test func notificationText() {
    let tomorrow = Notifier.text(.dayBefore, endsAt: at(9, day: 16), now: at(9), calendar: calendar)
    #expect(tomorrow.title == "Claude Code sign-in ends tomorrow")
    #expect(tomorrow.body.contains("usage limits"))
    #expect(Notifier.text(.dayBefore, endsAt: at(22), now: at(9), calendar: calendar).title == "Claude Code sign-in ends today")
    #expect(Notifier.text(.twoHours, endsAt: at(12), now: at(10, 1), calendar: calendar).title == "Claude Code sign-in ends in 2 hours")
    #expect(Notifier.text(.twoHours, endsAt: at(11), now: at(10, 20), calendar: calendar).title == "Claude Code sign-in ends in 40 minutes")
    let ended = Notifier.text(.ended, endsAt: nil, now: now, calendar: calendar)
    #expect(ended.title == "Claude Code signed out")
    #expect(ended.body == "Sign in again to keep your usage limits in LobsterOne.")
}

@Test func loginOutputLinksStayOutOfTheLog() {
    #expect(ClaudeSignIn.withoutLinks("Open https://claude.ai/oauth/authorize?code=true&state=abc to sign in")
        == "Open <link> to sign in")
}
