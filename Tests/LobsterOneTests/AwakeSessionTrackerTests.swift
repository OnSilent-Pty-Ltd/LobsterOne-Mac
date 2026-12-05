import Foundation
import Testing
@testable import LobsterOne

private let claudeLog = "/Users/me/.claude/projects/-Users-me-code-shop/abc.jsonl"
private let codexLog = "/Users/me/.codex/sessions/2026/12/02/rollout-1.jsonl"
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func stamp(_ minutes: Double) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: start.addingTimeInterval(minutes * 60))
}

private func line(_ json: String) -> Data { Data(json.utf8) }

private func prompt(_ text: String, at minutes: Double) -> Data {
    line(#"{"type":"user","cwd":"/Users/me/code/shop","timestamp":"\#(stamp(minutes))","message":{"role":"user","content":"\#(text)"}}"#)
}

private func assistant(stop: String?, tool: String? = nil, at minutes: Double) -> Data {
    let content = tool.map { #"[{"type":"tool_use","name":"\#($0)","id":"t1","input":{}}]"# } ?? #"[{"type":"text","text":"ok"}]"#
    let reason = stop.map { "\"\($0)\"" } ?? "null"
    return line(#"{"type":"assistant","timestamp":"\#(stamp(minutes))","message":{"id":"m","stop_reason":\#(reason),"content":\#(content),"usage":{"input_tokens":3,"output_tokens":5}}}"#)
}

private let toolResult = line(#"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"t1","type":"tool_result","content":"done"}]}}"#)

@Test func awakeTrackerFollowsAClaudeTurnFromPromptToEnd() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("fix the tests", at: 0), path: claudeLog, receivedAt: start)
    var session = tracker.sessions(now: start)[0]
    #expect(session.state == .working)
    #expect(session.project == "shop")
    #expect(session.tool == .claude)

    tracker.read(assistant(stop: "tool_use", tool: "Bash", at: 1), path: claudeLog, receivedAt: start)
    session = tracker.sessions(now: start)[0]
    #expect(session.state == .working)
    #expect(session.doing == "Running a command")

    tracker.read(assistant(stop: "end_turn", at: 5), path: claudeLog, receivedAt: start)
    session = tracker.sessions(now: start.addingTimeInterval(300))[0]
    #expect(session.state == .finished)
    #expect(session.since == start.addingTimeInterval(300))
    #expect(session.lastToken == start.addingTimeInterval(300))
}

@Test func awakeTrackerKeepsALongSilentToolRunAsWork() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("run everything", at: 0), path: claudeLog, receivedAt: start)
    tracker.read(assistant(stop: "tool_use", tool: "Bash", at: 1), path: claudeLog, receivedAt: start)
    // Forty minutes with nothing written: the tests are running.
    #expect(tracker.sessions(now: start.addingTimeInterval(41 * 60))[0].state == .working)
    // The tool comes back and the turn carries on.
    tracker.read(toolResult, path: claudeLog, receivedAt: start.addingTimeInterval(41 * 60))
    #expect(tracker.sessions(now: start.addingTimeInterval(42 * 60))[0].state == .working)
}

@Test func awakeTrackerCallsATurnStalledOnlyAfterALongSilence() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("go", at: 0), path: claudeLog, receivedAt: start)
    let late = start.addingTimeInterval(AwakeSessionTracker.stallAfter + 60)
    let session = tracker.sessions(now: late)[0]
    #expect(session.state == .ended)
    #expect(!session.holds)
}

@Test func awakeTrackerIgnoresCommandsAndCopiesOfRequests() {
    var tracker = AwakeSessionTracker()
    // /clear and friends start no turn.
    tracker.read(prompt("<command-name>/clear</command-name>", at: 0), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start).isEmpty)
    // A copy of what was sent to the API quotes the conversation.
    tracker.read(line(#"{"type":"api-request-blob","content":[{"type":"user","text":"hello"}]}"#), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start).isEmpty)
    // Meta lines are the tool talking to itself.
    tracker.read(line(#"{"type":"user","isMeta":true,"message":{"role":"user","content":"caveat"}}"#), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start).isEmpty)
}

@Test func awakeTrackerEndsATurnTheUserInterrupted() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("go", at: 0), path: claudeLog, receivedAt: start)
    tracker.read(line(#"{"type":"user","timestamp":"\#(stamp(2))","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#),
                 path: claudeLog, receivedAt: start)
    let session = tracker.sessions(now: start.addingTimeInterval(180))[0]
    #expect(session.state == .finished)
    #expect(session.doing == "Stopped by you")
}

@Test func awakeTrackerGoesBackToWorkWhenAStopHookSendsItBack() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("go", at: 0), path: claudeLog, receivedAt: start)
    tracker.read(line(#"{"type":"system","subtype":"stop_hook_summary","preventedContinuation":true,"timestamp":"\#(stamp(1))"}"#), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start)[0].state == .working)
    tracker.read(line(#"{"type":"system","subtype":"stop_hook_summary","timestamp":"\#(stamp(2))"}"#), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start.addingTimeInterval(120))[0].state == .finished)
}

@Test func awakeTrackerFollowsACodexTurn() {
    var tracker = AwakeSessionTracker()
    tracker.read(line(#"{"timestamp":"\#(stamp(0))","type":"session_meta","payload":{"cwd":"/Users/me/code/game"}}"#), path: codexLog, receivedAt: start)
    tracker.read(line(#"{"timestamp":"\#(stamp(0))","type":"event_msg","payload":{"type":"task_started"}}"#), path: codexLog, receivedAt: start)
    var session = tracker.sessions(now: start)[0]
    #expect(session.tool == .codex)
    #expect(session.project == "game")
    #expect(session.state == .working)

    tracker.read(line(#"{"timestamp":"\#(stamp(3))","type":"event_msg","payload":{"type":"token_count","info":{}}}"#), path: codexLog, receivedAt: start)
    tracker.read(line(#"{"timestamp":"\#(stamp(4))","type":"event_msg","payload":{"type":"task_complete"}}"#), path: codexLog, receivedAt: start)
    session = tracker.sessions(now: start.addingTimeInterval(240))[0]
    #expect(session.state == .finished)
    #expect(session.lastToken == start.addingTimeInterval(180))
    #expect(tracker.lastActivity() == start.addingTimeInterval(240))
}

@Test func awakeTrackerGivesABackgroundAgentItsOwnEntry() {
    var tracker = AwakeSessionTracker()
    let agentLog = "/Users/me/.claude/projects/-Users-me-code-shop/abc/subagents/agent-1.jsonl"
    tracker.read(prompt("main", at: 0), path: claudeLog, receivedAt: start)
    tracker.read(prompt("side job", at: 0), path: agentLog, receivedAt: start)
    tracker.read(assistant(stop: "end_turn", at: 1), path: claudeLog, receivedAt: start)
    let sessions = tracker.sessions(now: start.addingTimeInterval(60))
    #expect(sessions.count == 2)
    // The main turn is over; the agent it started is not.
    #expect(sessions.first { $0.id == claudeLog }?.state == .finished)
    let agent = sessions.first { $0.id == agentLog }
    #expect(agent?.state == .working)
    #expect(agent?.doing.hasPrefix("Background agent") == true)
}

@Test func awakeTrackerDropsFinishedSessionsFromTheListAfterAWhile() {
    var tracker = AwakeSessionTracker()
    tracker.read(prompt("go", at: 0), path: claudeLog, receivedAt: start)
    tracker.read(assistant(stop: "end_turn", at: 1), path: claudeLog, receivedAt: start)
    #expect(tracker.sessions(now: start.addingTimeInterval(3600)).count == 1)
    #expect(tracker.sessions(now: start.addingTimeInterval(3 * 3600)).isEmpty)
    tracker.prune(now: start.addingTimeInterval(25 * 3600))
    #expect(tracker.entries.isEmpty)
}

@Test func awakeTrackerDoesNotLeaveAFinishedBackgroundAgentWorking() {
    var tracker = AwakeSessionTracker()
    let agentLog = "/Users/me/.claude/projects/-Users-me-code-shop/abc/subagents/agent-1.jsonl"
    tracker.read(prompt("side job", at: 0), path: agentLog, receivedAt: start)
    // A long tool run inside the agent is still work.
    tracker.read(assistant(stop: "tool_use", tool: "Bash", at: 1), path: agentLog, receivedAt: start)
    #expect(tracker.sessions(now: start.addingTimeInterval(30 * 60))[0].state == .working)
    // Its last act hands the work back; the log ends on that tool's result.
    tracker.read(toolResult, path: agentLog, receivedAt: start.addingTimeInterval(31 * 60))
    #expect(tracker.sessions(now: start.addingTimeInterval(32 * 60)).isEmpty)
    #expect(tracker.entries[agentLog]?.working == false)
}
