import Foundation
import Testing
@testable import LobsterOne

private func reply(session: String, id: String, input: Int, output: Int) -> String {
    #"{"type":"assistant","sessionId":"\#(session)","timestamp":"2026-12-03T10:00:00.000Z","message":{"id":"\#(id)","model":"claude-opus","role":"assistant","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":\#(input),"output_tokens":\#(output)}}}"#
}

private func write(_ lines: [String], named name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ForkTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name + ".jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return url
}

@Test func aForkedSessionIsNamedAfterItsFileAndCountsOnlyItsOwnLines() throws {
    // A fork starts as a copy of its parent: the parent's lines, under the parent's id.
    let url = try write([
        reply(session: "parent", id: "m1", input: 100, output: 50),
        reply(session: "parent", id: "m2", input: 200, output: 70),
        reply(session: "fork", id: "m3", input: 10, output: 5),
    ], named: "fork")
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseSession(url: url, id: "fork", state: &state)
    #expect(state.sessionId == "fork")
    #expect(state.inputTokens == 10)
    #expect(state.outputTokens == 5)

    // And the lines it gains later are counted as before.
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data((reply(session: "fork", id: "m4", input: 1, output: 2) + "\n").utf8))
    try handle.close()
    ClaudeSessionScanner.parseSession(url: url, id: "fork", state: &state)
    #expect(state.inputTokens == 11)
    #expect(state.outputTokens == 7)
}

@Test func anOrdinarySessionIsReadAsBefore() throws {
    let url = try write([reply(session: "plain", id: "m1", input: 100, output: 50)], named: "plain")
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseSession(url: url, id: "plain", state: &state)
    #expect(state.sessionId == "plain")
    #expect(state.inputTokens == 100)
    #expect(state.countsEveryLine == nil)
}

@Test func aFileWithNoLineUnderItsOwnNameIsCountedWhole() throws {
    let url = try write([
        reply(session: "other", id: "m1", input: 100, output: 50),
        reply(session: "other", id: "m2", input: 1, output: 1),
    ], named: "renamed")
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseSession(url: url, id: "renamed", state: &state)
    // Nothing is lost, and it goes up under a name no other file has.
    #expect(state.sessionId == "renamed")
    #expect(state.inputTokens == 101)
    #expect(state.countsEveryLine == true)
}

@Test func aBackgroundAgentsFileStillCountsLinesThatNameItsParent() throws {
    let url = try write([reply(session: "parent", id: "m1", input: 30, output: 3)], named: "agent-1")
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseFile(url: url, state: &state)
    #expect(state.inputTokens == 30)
}

@Test func oneUploadNeverCarriesTheSameSessionTwice() {
    func item(_ id: String, tokens: Int) -> SessionImportItem {
        var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
        state.inputTokens = tokens
        return ClaudeSessionScanner.buildImportItem(state: state, sessionId: id, parentSessionId: nil, isSubagent: false,
                                                    projectName: "p", subagentCount: 0, subagentTokens: 0, includeDetails: false)
    }
    let unique = ClaudeSessionScanner.unique([item("a", tokens: 1), item("b", tokens: 2), item("a", tokens: 3)])
    #expect(unique.map(\.session_id) == ["a", "b"])
    #expect(unique.first?.input_tokens == 3)
}
