import Foundation
import Testing
@testable import LobsterOne

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let log = "/Users/me/.claude/projects/-Users-me-code-shop/abc.jsonl"

private func stamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}

private func prompt(at date: Date) -> Data {
    Data(#"{"type":"user","cwd":"/Users/me/code/shop","timestamp":"\#(stamp(date))","message":{"role":"user","content":"go"}}"#.utf8)
}

private func turnEnd(at date: Date) -> Data {
    Data(#"{"type":"assistant","timestamp":"\#(stamp(date))","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"done"}]}}"#.utf8)
}

/// Stands in for the Mac: the time, the battery, what is open, and whether it is being held awake.
@MainActor
private final class FakeMac {
    var now = start
    var power = AwakePower(onPower: true, battery: 80)
    var hot = false
    var lowPower = false
    var running: Set<String> = []
    var others: [AwakeOther] = []
    var holding = false
    var switches = 0
    let defaults = UserDefaults(suiteName: "AwakeEngineTests-\(UUID().uuidString)")!

    var system: AwakeSystem {
        AwakeSystem(setHolding: { on in if on != self.holding { self.switches += 1 }; self.holding = on },
                    power: { self.power }, isHot: { self.hot }, lowPowerMode: { self.lowPower },
                    others: { self.others }, runningPrograms: { self.running })
    }

    /// An engine with the agents rule switched on, as after the setup guide.
    func engine(agents: Bool = true) -> AwakeEngine {
        var settings = AwakeSettings()
        settings.agents = agents
        settings.save(defaults)
        return AwakeEngine(system: system, defaults: defaults, logFile: nil, clock: { self.now })
    }

    func pass(minutes: Double) { now = now.addingTimeInterval(minutes * 60) }
}

@MainActor @Test func awakeEngineHoldsNothingUntilTheRuleIsSwitchedOn() {
    let mac = FakeMac()
    // Nothing saved: an existing Mac that has never seen the setting.
    let engine = AwakeEngine(system: mac.system, defaults: mac.defaults, logFile: nil, clock: { mac.now })
    #expect(!engine.model.settings.agents)
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    #expect(!mac.holding)
    #expect(engine.model.hold == .none)
    // The session is still listed, so the window can show what it would be waiting for.
    #expect(engine.model.sessions.count == 1)
}

@MainActor @Test func awakeEngineHoldsThroughATurnThenWaitsThenLetsGo() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    #expect(mac.holding)
    #expect(engine.model.hold == .agents)

    // Forty silent minutes: still a turn, still held.
    mac.pass(minutes: 40)
    engine.evaluate()
    #expect(mac.holding)

    let ended = mac.now
    engine.read([turnEnd(at: ended)], path: log)
    engine.evaluate()
    #expect(engine.model.hold == .quiet(since: ended, until: ended.addingTimeInterval(600)))
    #expect(mac.holding)

    mac.pass(minutes: 9)
    engine.evaluate()
    #expect(mac.holding)

    mac.pass(minutes: 2)
    engine.evaluate()
    #expect(!mac.holding)
    #expect(engine.model.hold == .none)
    // Held once and let go once, however many times it looked.
    #expect(mac.switches == 2)
    #expect(engine.model.log.map(\.kind) == [.slept, .stayed])
    #expect(engine.model.log.first?.detail == "10 quiet minutes after the last agent finished")
}

@MainActor @Test func awakeEngineStartsTheWaitAgainOnALateToken() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.read([prompt(at: mac.now), turnEnd(at: mac.now)], path: log)
    mac.pass(minutes: 8)
    // A background agent writes a reply eight minutes in.
    let agent = "/Users/me/.claude/projects/-Users-me-code-shop/abc/subagents/agent-1.jsonl"
    engine.read([turnEnd(at: mac.now)], path: agent)
    mac.pass(minutes: 8)
    engine.evaluate()
    // Sixteen minutes after the turn, but only eight after the last token.
    #expect(mac.holding)
    mac.pass(minutes: 3)
    engine.evaluate()
    #expect(!mac.holding)
}

@MainActor @Test func awakeEngineLetsGoWhenToldAndTakesNewWorkBack() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    #expect(mac.holding)

    engine.model.act(.letSleep)
    #expect(!mac.holding)
    #expect(engine.model.sessions.first?.ignored == true)
    #expect(engine.model.log.first?.detail == "You said so")

    // The same turn carrying on does not take the Mac back, nor does its end start a wait.
    mac.pass(minutes: 5)
    engine.read([turnEnd(at: mac.now)], path: log)
    engine.evaluate()
    #expect(!mac.holding)

    // A new prompt does.
    mac.pass(minutes: 1)
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    #expect(mac.holding)
    #expect(engine.model.sessions.first?.ignored == false)
}

@MainActor @Test func awakeEngineSkipsOneSessionAndWaitsForAnother() {
    let mac = FakeMac()
    let engine = mac.engine()
    let other = "/Users/me/.claude/projects/-Users-me-code-site/def.jsonl"
    engine.read([prompt(at: mac.now)], path: log)
    engine.read([prompt(at: mac.now)], path: other)
    engine.evaluate()
    engine.model.act(.skip(sessionID: log, true))
    #expect(mac.holding)
    engine.model.act(.skip(sessionID: other, true))
    #expect(!mac.holding)
    engine.model.act(.skip(sessionID: other, false))
    #expect(mac.holding)
}

@MainActor @Test func awakeEngineRunsATimerWhateverTheAgentsDo() {
    let mac = FakeMac()
    let engine = mac.engine(agents: false)
    let until = mac.now.addingTimeInterval(3600)
    engine.model.act(.keepAwake(until: until))
    #expect(mac.holding)
    #expect(engine.model.hold == .timer(until: until))
    mac.pass(minutes: 61)
    engine.evaluate()
    #expect(!mac.holding)
    #expect(engine.model.log.first?.detail == "The timer ran out")

    engine.model.act(.keepAwake(until: nil))
    mac.pass(minutes: 300)
    engine.evaluate()
    #expect(mac.holding)
    engine.model.act(.letSleep)
    #expect(!mac.holding)
}

@MainActor @Test func awakeEngineHoldsWhileAWatchedProgramIsOpen() {
    let mac = FakeMac()
    let engine = mac.engine(agents: false)
    engine.model.settings.apps[0].on = true   // Claude
    mac.running = ["app.claude", "cli.codex"]
    engine.evaluate()
    #expect(mac.holding)
    #expect(engine.model.hold == .apps(["Claude"]))
    #expect(engine.model.settings.apps.map(\.running) == [true, false, true])

    // Told to let go: stays let go while the same program is open, and holds again after it is reopened.
    engine.model.act(.letSleep)
    engine.evaluate()
    #expect(!mac.holding)
    mac.running = []
    engine.evaluate()
    mac.running = ["app.claude"]
    engine.evaluate()
    #expect(mac.holding)
}

@MainActor @Test func awakeEngineLetsGoAtALimitAndSaysWhichOnce() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    #expect(mac.holding)

    mac.power = AwakePower(onPower: false, battery: 19)
    engine.evaluate()
    engine.evaluate()
    #expect(!mac.holding)
    #expect(engine.model.log.filter { $0.kind == .stopped }.map(\.title) == ["Let go at 20% battery"])

    // Plugged in again: the agent is still working, so the Mac is held again.
    mac.power = AwakePower(onPower: true, battery: 19)
    engine.evaluate()
    #expect(mac.holding)

    mac.hot = true
    engine.evaluate()
    #expect(!mac.holding)
    mac.hot = false
    mac.lowPower = true
    engine.evaluate()
    #expect(!mac.holding)
}

@MainActor @Test func awakeEngineGivesUpAfterTheLongestStretch() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.read([prompt(at: mac.now)], path: log)
    engine.evaluate()
    // Lines keep coming, so the turn never looks stalled.
    for _ in 0..<13 {
        mac.pass(minutes: 60)
        engine.read([Data(#"{"type":"user","message":{"content":[{"tool_use_id":"t","type":"tool_result"}]}}"#.utf8)], path: log)
        engine.evaluate()
    }
    #expect(!mac.holding)
    #expect(engine.model.log.contains { $0.title == "Let go after 12 hours awake" })
    // And it stays let go until there is new work.
    mac.pass(minutes: 1)
    engine.evaluate()
    #expect(!mac.holding)
}

@MainActor @Test func awakeEngineSavesSettingsAndReportsOtherApps() {
    let mac = FakeMac()
    let engine = mac.engine()
    engine.model.settings.quietMinutes = 30
    #expect(AwakeSettings.load(mac.defaults).quietMinutes == 30)
    #expect(AwakeSettings.load(mac.defaults).agents)

    mac.others = [AwakeOther(id: "com.if.Amphetamine", name: "Amphetamine", reason: "Session running", since: start)]
    engine.evaluate()
    #expect(engine.model.others.map(\.name) == ["Amphetamine"])
    #expect(!engine.model.lidAvailable)
}

@Test func awakeDecisionPutsATimerFirstAndTheAppsRuleLast() {
    var settings = AwakeSettings()
    settings.apps = AwakeSettings.programs
    settings.apps[0].on = true
    let working = AwakeSession(id: "a", tool: .claude, project: "shop", state: .working, doing: "", since: start)
    var facts = AwakeFacts(now: start, settings: settings, sessions: [working], lastActivity: start,
                           power: AwakePower(), running: ["app.claude"])
    #expect(AwakeEngine.decide(facts).hold == .agents)
    facts.timer = .some(nil)
    #expect(AwakeEngine.decide(facts).hold == .timer(until: nil))
    facts.timer = nil
    facts.sessions = []
    facts.lastActivity = start.addingTimeInterval(-3600)
    #expect(AwakeEngine.decide(facts).hold == .apps(["Claude"]))
    facts.running = []
    #expect(AwakeEngine.decide(facts) == (.none, nil))
}

@MainActor @Test func awakeEngineDoesNotTakeAnOldLogForFreshWork() {
    let mac = FakeMac()
    let engine = mac.engine()
    // Read at launch: a turn that ended three hours ago.
    let then = mac.now.addingTimeInterval(-3 * 3600)
    engine.read([prompt(at: then), Data(#"{"type":"user","message":{"content":[{"tool_use_id":"t","type":"tool_result"}]}}"#.utf8), turnEnd(at: then)],
                path: log, written: then)
    engine.evaluate()
    #expect(!mac.holding)
    #expect(engine.model.hold == .none)
}
