import Foundation
import Testing
@testable import LobsterOne

private func reply(id: String, cacheCreation: Int, oneHour: Int?, model: String = "claude-opus-5-5") -> String {
    let split = oneHour.map { #","cache_creation":{"ephemeral_5m_input_tokens":\#(cacheCreation - $0),"ephemeral_1h_input_tokens":\#($0)}"# } ?? ""
    return #"{"type":"assistant","sessionId":"s1","timestamp":"2026-12-14T10:00:00.000Z","message":{"id":"\#(id)","model":"\#(model)","role":"assistant","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":10,"output_tokens":5,"cache_creation_input_tokens":\#(cacheCreation)\#(split)}}}"#
}

private func write(_ lines: [String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CacheSplit-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("s1.jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return url
}

@Test func oneHourCacheWritesAreCountedPerSessionAndModel() throws {
    let url = try write([
        reply(id: "m1", cacheCreation: 1000, oneHour: 800),
        reply(id: "m2", cacheCreation: 500, oneHour: 0),
        reply(id: "m3", cacheCreation: 300, oneHour: 300, model: "claude-haiku-5-5"),
    ])
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseSession(url: url, id: "s1", state: &state)
    #expect(state.cacheCreationTokens == 1800)
    #expect(state.cacheCreation1hTokens == 1100)
    #expect(state.modelUsage["claude-opus-5-5"]?.cacheCreation1hTokens == 800)
    #expect(state.modelUsage["claude-haiku-5-5"]?.cacheCreation1hTokens == 300)

    let item = ClaudeSessionScanner.buildImportItem(
        state: state, sessionId: "s1", parentSessionId: nil, isSubagent: false,
        projectName: "p", subagentCount: 0, subagentTokens: 0)
    #expect(item.cache_creation_1h_tokens == 1100)
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
    #expect(json["cache_creation_1h_tokens"] as? Int == 1100)
    let models = json["model_usage"] as! [[String: Any]]
    #expect(models.first { $0["model"] as? String == "claude-opus-5-5" }?["cache_creation_1h_tokens"] as? Int == 800)
}

@Test func aLineWithoutTheSplitCountsAsFiveMinuteWrites() throws {
    let url = try write([reply(id: "m1", cacheCreation: 400, oneHour: nil)])
    var state = ClaudeFileState(mtimeUnixMs: 0, size: 0, parsedBytes: 0)
    ClaudeSessionScanner.parseSession(url: url, id: "s1", state: &state)
    #expect(state.cacheCreationTokens == 400)
    #expect((state.cacheCreation1hTokens ?? 0) == 0)
}

@Test func aCacheFromBeforeTheSplitIsReadAgainOnce() throws {
    // A cache written by an older app: no version key, no 1-hour fields.
    let old = #"{"lastScanUnixMs":1,"files":{"/x.jsonl":{"mtimeUnixMs":1,"size":2,"parsedBytes":2,"inputTokens":5,"outputTokens":1,"cacheReadTokens":0,"cacheCreationTokens":9,"lastUploadedTokens":6,"toolCallCount":0,"toolErrorCount":0,"filesModifiedCount":0,"planModeTurns":0,"executionTurns":1,"toolCalls":[],"modelUsage":{},"filesModified":[]}},"worktreeProjects":{"wt":"repo"}}"#
    let decoded = try JSONDecoder().decode(ClaudeScannerCache.self, from: Data(old.utf8))
    #expect(decoded.version == nil)
    #expect(decoded.files["/x.jsonl"]?.cacheCreation1hTokens == nil)

    let upgraded = ClaudeSessionScanner.upgraded(decoded)
    #expect(upgraded.files.isEmpty)
    #expect(upgraded.worktreeProjects == ["wt": "repo"])
    #expect(upgraded.version == ClaudeScannerCache.currentVersion)

    // Once upgraded, it is left alone.
    var current = upgraded
    current.files["/y.jsonl"] = ClaudeFileState(mtimeUnixMs: 1, size: 1, parsedBytes: 1)
    #expect(ClaudeSessionScanner.upgraded(current).files.count == 1)
}
