import Testing
import Foundation
@testable import LobsterOne

/// Which program ran a session: Claude Code writes `entrypoint` on each line, Codex writes
/// `originator` once in `session_meta`. T3 Code sets them to "t3-code" and "T3 Code".
private func writeLines(_ lines: [String]) throws -> (URL, URL) {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("OriginTest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let file = tmp.appendingPathComponent("session.jsonl")
    try lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
    return (tmp, file)
}

private func resourceAttributes(_ payload: [String: Any]) -> [[String: String]] {
    (payload["resourceMetrics"] as! [[String: Any]]).map { block in
        let attributes = (block["resource"] as! [String: Any])["attributes"] as! [[String: Any]]
        return Dictionary(uniqueKeysWithValues: attributes.map {
            ($0["key"] as! String, ($0["value"] as! [String: Any])["stringValue"] as! String)
        })
    }
}

// MARK: - Claude Code

@Test func claudeEntrypointIsReadAndSent() throws {
    let (tmp, file) = try writeLines([
        #"{"type":"user","sessionId":"s1","entrypoint":"t3-code","timestamp":"2026-12-05T02:03:00.000Z","message":{"role":"user","content":"hello"}}"#,
        #"{"type":"assistant","sessionId":"s1","entrypoint":"t3-code","timestamp":"2026-12-05T02:03:02.000Z","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":10,"output_tokens":2}}}"#,
    ])
    defer { try? FileManager.default.removeItem(at: tmp) }

    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseFile(url: file, state: &state)
    #expect(state.entrypoint == "t3-code")

    let sent = ClaudeSessionScanner.buildImportItem(state: state, sessionId: "s1", parentSessionId: nil, isSubagent: false,
                                                    projectName: "work", subagentCount: 0, subagentTokens: 0, includeDetails: false)
    #expect(sent.entrypoint == "t3-code")
}

@Test func aTranscriptWithoutEntrypointSendsNone() throws {
    let (tmp, file) = try writeLines([
        #"{"type":"user","sessionId":"s1","timestamp":"2026-12-05T02:03:00.000Z","message":{"role":"user","content":"hello"}}"#,
    ])
    defer { try? FileManager.default.removeItem(at: tmp) }

    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseFile(url: file, state: &state)
    let sent = ClaudeSessionScanner.buildImportItem(state: state, sessionId: "s1", parentSessionId: nil, isSubagent: false,
                                                    projectName: "work", subagentCount: 0, subagentTokens: 0)
    #expect(sent.entrypoint == nil)
    let json = String(decoding: try JSONEncoder().encode(sent), as: UTF8.self)
    #expect(!json.contains("entrypoint"))
}

// MARK: - Codex

@Test func parseSessionMetaExtractsOriginator() {
    let json = #"{"timestamp":"2026-12-05T02:06:27.000Z","type":"session_meta","payload":{"id":"sess_t3","originator":"T3 Code","cli_version":"0.174.0"}}"#
    #expect(CodexJSONLParser.parseLine(Data(json.utf8)) == .sessionMeta(sessionId: "sess_t3", historyMode: nil, originator: "T3 Code"))
}

@Test func codexOriginatorSurvivesIncrementalScansAndIsSent() throws {
    // session_meta is only in the first chunk; tokens counted later still belong to its originator.
    let (tmp, file) = try writeLines([
        #"{"timestamp":"2026-12-05T02:06:27.000Z","type":"session_meta","payload":{"id":"sess_t3","originator":"T3 Code"}}"#,
        #"{"timestamp":"2026-12-05T02:06:27.100Z","type":"turn_context","payload":{"model":"gpt-5.5"}}"#,
    ])
    defer { try? FileManager.default.removeItem(at: tmp) }

    var state = CodexFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    _ = CodexSessionScanner.parseFile(url: file, state: &state)
    #expect(state.originator == "T3 Code")

    let handle = try FileHandle(forWritingTo: file)
    handle.seekToEndOfFile()
    handle.write(Data((#"{"timestamp":"2026-12-05T02:06:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":20,"reasoning_output_tokens":0,"total_tokens":120}}}}"# + "\n").utf8))
    handle.closeFile()

    let tokens = CodexSessionScanner.parseFile(url: file, state: &state).tokens
    #expect(tokens.count == 1)
    #expect(tokens.first?.originator == "T3 Code")

    let attributes = resourceAttributes(OTelPayloadBuilder.buildMetricsPayload(events: tokens))
    #expect(attributes == [["service.name": "codex", "session.id": "sess_t3", "originator": "T3 Code"]])
}

@Test func codexPayloadLeavesOriginatorOutWhenTheSessionNamesNone() {
    let lines = [LineEvent(timestamp: "2026-03-26T08:56:37.618Z", model: "gpt-5.5", sessionId: "sess_x", added: 3, removed: 1)]
    let attributes = resourceAttributes(OTelPayloadBuilder.buildMetricsPayload(events: [], lineEvents: lines))
    #expect(attributes == [["service.name": "codex", "session.id": "sess_x"]])
}
