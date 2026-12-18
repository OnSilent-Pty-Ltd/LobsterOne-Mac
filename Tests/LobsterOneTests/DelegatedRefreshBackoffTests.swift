import Testing
import Foundation
@testable import LobsterOne

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private func minutes(_ m: Double) -> Date { start.addingTimeInterval(m * 60) }

@Suite struct DelegatedRefreshBackoffTests {
    @Test func firstTryRunsAndTheNextWaitsTwentyMinutes() {
        var b = DelegatedRefreshBackoff()
        #expect(b.mayTry(login: "file:1", now: start))
        b.attempted(login: "file:1", now: start)
        #expect(b.wait == 20 * 60)
        #expect(!b.mayTry(login: "file:1", now: minutes(19)))
        #expect(b.mayTry(login: "file:1", now: minutes(20)))
    }

    @Test func aDeadLoginBacksOffToOnceADay() {
        var b = DelegatedRefreshBackoff()
        var now = start
        var tries = 0
        // Poll every 15 minutes for three days, as the app does when idle.
        while now < start.addingTimeInterval(3 * 24 * 3600) {
            if b.mayTry(login: "file:1", now: now) {
                b.attempted(login: "file:1", now: now)
                tries += 1
            }
            now = now.addingTimeInterval(15 * 60)
        }
        #expect(b.wait == DelegatedRefreshBackoff.cap)
        // 288 polls; the old 10-minute cooldown ran on every one of them.
        #expect(tries < 12)
    }

    @Test func aNewLoginStartsOver() {
        var b = DelegatedRefreshBackoff()
        for i in 0..<6 { b.attempted(login: "file:1", now: minutes(Double(i) * 600)) }
        let last = minutes(5 * 600)
        #expect(!b.mayTry(login: "file:1", now: last.addingTimeInterval(3600)))
        // Signed in again: a different stored login only needs the base wait.
        #expect(b.mayTry(login: "file:2", now: last.addingTimeInterval(10 * 60)))
        b.attempted(login: "file:2", now: last.addingTimeInterval(10 * 60))
        #expect(b.failures == 1)
    }

    @Test func aSuccessStartsOver() {
        var b = DelegatedRefreshBackoff()
        for i in 0..<5 { b.attempted(login: "file:1", now: minutes(Double(i) * 600)) }
        b.succeeded()
        #expect(b.failures == 0)
        #expect(b.wait == DelegatedRefreshBackoff.base)
        #expect(b.mayTry(login: "file:1", now: minutes(4 * 600 + 10)))
    }
}
