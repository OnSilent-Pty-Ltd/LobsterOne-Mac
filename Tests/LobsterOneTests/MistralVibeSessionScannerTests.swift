import Foundation
import Testing
@testable import LobsterOne

private func makeSessionsDir() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("VibeTest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@Test func discoverFindsSessionFoldersWithMeta() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let s1 = root.appendingPathComponent("session_20260608_100000_abc")
    try FileManager.default.createDirectory(at: s1, withIntermediateDirectories: true)
    try "{}".write(to: s1.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)

    let s2 = root.appendingPathComponent("session_20260608_110000_def")
    try FileManager.default.createDirectory(at: s2, withIntermediateDirectories: true)

    let found = MistralVibeSessionScanner.discoverSessionFolders(sessionsDir: root)
    #expect(found.map { $0.lastPathComponent } == ["session_20260608_100000_abc"])
}

private func writeMeta(_ dir: URL, prompt: Int, completion: Int, cost: Double, model: String = "devstral-2") throws {
    let json = """
    {"session_id":"\(dir.lastPathComponent)","git_branch":"main",
     "stats":{"session_prompt_tokens":\(prompt),"session_completion_tokens":\(completion),"session_cost":\(cost)},
     "config":{"model":"\(model)"}}
    """
    try json.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
}

@Test func processFolderEmitsCumulativeDeltaAndSessionOnce() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("session_20260608_100000_abc")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    try writeMeta(dir, prompt: 100, completion: 20, cost: 0.01)
    try #"{"role":"assistant","tool_calls":[{"id":"c1","type":"function","function":{"name":"write_file","arguments":"{\"path\":\"a.py\",\"content\":\"l1\\nl2\\n\"}"}}]}"#
        .appending("\n").write(to: dir.appendingPathComponent("messages.jsonl"), atomically: true, encoding: .utf8)

    var state = VibeFolderState()
    let first = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(first.deltas.count == 1)
    #expect(first.deltas[0].inputTokens == 100)
    #expect(first.deltas[0].outputTokens == 20)
    #expect(first.deltas[0].cost == 0.01)
    #expect(first.deltas[0].locAdded == 2)
    #expect(first.deltas[0].isNewSession == true)
    #expect(first.deltas[0].model == "devstral-2")

    try writeMeta(dir, prompt: 250, completion: 45, cost: 0.025)
    let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("messages.jsonl"))
    handle.seekToEndOfFile()
    handle.write((#"{"role":"assistant","tool_calls":[{"id":"c2","type":"function","function":{"name":"edit","arguments":"{\"file_path\":\"a.py\",\"old_string\":\"x\",\"new_string\":\"x\\ny\"}"}}]}"# + "\n").data(using: .utf8)!)
    handle.closeFile()

    let second = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(second.deltas.count == 1)
    #expect(second.deltas[0].inputTokens == 150)
    #expect(second.deltas[0].outputTokens == 25)
    #expect(abs(second.deltas[0].cost - 0.015) < 1e-9)
    #expect(second.deltas[0].locAdded == 2)
    #expect(second.deltas[0].locRemoved == 1)
    #expect(second.deltas[0].isNewSession == false)
}

@Test func processFolderSkipsWhenUnchanged() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("session_x")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try writeMeta(dir, prompt: 10, completion: 5, cost: 0)

    var state = VibeFolderState()
    _ = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    let again = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(again.deltas.isEmpty)
}


// MARK: - Session log folder

@Test func vibeSessionLogDirDefaultsToLogsSession() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(MistralVibeSessionScanner.sessionLogDir(home: home).path
        == home.appendingPathComponent(".vibe/logs/session").path)
}

@Test(arguments: [
    ("~/vibe-logs", "vibe-logs"),
    ("/tmp/vibe-abs", nil),
])
func vibeSessionLogDirReadsSaveDir(saveDir: String, homeRelative: String?) throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let toml = "active_model = \"devstral\"\n\n[session_logging]\nsave_dir = \"\(saveDir)\"\n"
    try toml.write(to: home.appendingPathComponent(".vibe/config.toml"), atomically: true, encoding: .utf8)

    let expected = homeRelative.map { home.appendingPathComponent($0).path } ?? saveDir
    #expect(MistralVibeSessionScanner.sessionLogDir(home: home).path == expected)
}

@Test func vibeSessionLogDirIgnoresEmptySaveDir() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try "[session_logging]\nsave_dir = \"\"\n".write(to: home.appendingPathComponent(".vibe/config.toml"), atomically: true, encoding: .utf8)

    #expect(MistralVibeSessionScanner.sessionLogDir(home: home).path
        == home.appendingPathComponent(".vibe/logs/session").path)
}

@Test func vibeDiscoversUnifiedSessionFolders() throws {
    // Vibe 3.x: ~/.vibe/logs/session/unified/<session_id>/meta.json, beside pre-3.0 session_* folders.
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let dir = MistralVibeSessionScanner.sessionLogDir(home: home)
    let fm = FileManager.default

    let legacy = dir.appendingPathComponent("session_20261001_120000_a1b2c3d4")
    let unified = dir.appendingPathComponent("unified/0193f2a4-7c1e-7d3a-9b2e-5f6a7b8c9d0e")
    let notSaved = dir.appendingPathComponent("unified/0193f2a4-0000-7d3a-9b2e-000000000000")
    for folder in [legacy, unified, notSaved] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try "{}".write(to: legacy.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
    try "{}".write(to: unified.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)

    let found = MistralVibeSessionScanner.discoverSessionFolders(sessionsDir: dir)
        .map { "\($0.deletingLastPathComponent().lastPathComponent)/\($0.lastPathComponent)" }
    #expect(found == ["session/session_20261001_120000_a1b2c3d4",
                      "unified/0193f2a4-7c1e-7d3a-9b2e-5f6a7b8c9d0e"])
}

@Test func processFolderEmitsUnifiedSessionTokens() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("unified/0193f2a4-7c1e-7d3a-9b2e-5f6a7b8c9d0e")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func writeUnifiedMeta(input: Int, output: Int) throws {
        let json = """
        {"session_id":"0193f2a4-7c1e-7d3a-9b2e-5f6a7b8c9d0e","config":{"model_name":"devstral-2"},
         "token_usage":{"input_tokens":\(input),"output_tokens":\(output),"total_tokens":\(input + output)}}
        """
        try json.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
    }

    try writeUnifiedMeta(input: 1000, output: 200)
    var state = VibeFolderState()
    let first = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(first.deltas.count == 1)
    #expect(first.deltas[0].inputTokens == 1000)
    #expect(first.deltas[0].outputTokens == 200)
    #expect(first.deltas[0].cost == 0)
    #expect(first.deltas[0].locAdded == 0)
    #expect(first.deltas[0].isNewSession == true)
    #expect(first.deltas[0].model == "devstral-2")

    // meta.json's mtime is in ms; make sure the rewrite is seen as a change.
    state.metaMtimeMs -= 1
    try writeUnifiedMeta(input: 1500, output: 260)
    let second = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(second.deltas.count == 1)
    #expect(second.deltas[0].inputTokens == 500)
    #expect(second.deltas[0].outputTokens == 60)
    #expect(second.deltas[0].isNewSession == false)
}

@Test func vibeDiscoversFoldersInVibesRealLayout() throws {
    // Before Vibe 3.0: ~/.vibe/logs/session/session_<date>_<time>_<id8>/meta.json
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let dir = MistralVibeSessionScanner.sessionLogDir(home: home)
    let folder = dir.appendingPathComponent("session_20261214_120000_a1b2c3d4")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try "{}".write(to: folder.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)

    #expect(MistralVibeSessionScanner.discoverSessionFolders(sessionsDir: dir).map(\.lastPathComponent)
        == [folder.lastPathComponent])
}

// MARK: - Vibe 3.x (Unified) lines of code

/// Writes a Unified store the way Vibe 3.2 does: `CURRENT` names the generation, its manifest
/// lists the checkpoint chunks, and each chunk is an array of history items.
private func writeUnifiedHistory(_ dir: URL, generation: String, chunks: [String: [[String: Any]]]) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: dir.appendingPathComponent("chunks"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appendingPathComponent("generations/\(generation)"), withIntermediateDirectories: true)
    for (id, items) in chunks {
        try JSONSerialization.data(withJSONObject: items).write(to: dir.appendingPathComponent("chunks/\(id).json"))
    }
    let manifest: [String: Any] = ["checkpoint": ["chunks": chunks.keys.sorted()], "generation": generation]
    try JSONSerialization.data(withJSONObject: manifest)
        .write(to: dir.appendingPathComponent("generations/\(generation)/manifest.json"))
    try JSONSerialization.data(withJSONObject: ["generation": generation, "session_id": dir.lastPathComponent])
        .write(to: dir.appendingPathComponent("CURRENT"))
}

private func toolCall(turn: String, id: String, name: String, args: [String: Any]) -> [String: Any] {
    let raw = String(data: try! JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
    return ["source": "history", "turn_id": turn, "message": ["role": "assistant", "content": [
        ["type": "tool_call", "id": id, "name": name, "arguments": ["type": "json", "raw": raw, "value": args]],
    ]]]
}

private func toolResult(turn: String, id: String, outcome: String = "success") -> [String: Any] {
    ["source": "history", "turn_id": turn,
     "message": ["role": "tool", "tool_call_id": id, "outcome": outcome, "content": []]]
}

private func writeUnifiedMeta(_ dir: URL, input: Int) throws {
    try #"{"session_id":"\#(dir.lastPathComponent)","config":{"model_name":"devstral-2"},"token_usage":{"input_tokens":\#(input),"output_tokens":10}}"#
        .write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
}

@Test func processFolderCountsUnifiedEditsOnceEach() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("unified/282f944f-b8a0-616b-3387-5f6987779704")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try writeUnifiedMeta(dir, input: 1000)

    let turn1: [[String: Any]] = [
        toolCall(turn: "t1", id: "call_1", name: "write_file", args: ["path": "a.py", "content": "l1\nl2\nl3\n"]),
        toolResult(turn: "t1", id: "call_1"),
        toolCall(turn: "t1", id: "call_2", name: "edit",
                 args: ["file_path": "a.py", "old_string": "l2\n", "new_string": "x\ny\n"]),
        toolResult(turn: "t1", id: "call_2"),
        // A failed edit changes nothing on disk.
        toolCall(turn: "t1", id: "call_3", name: "edit",
                 args: ["file_path": "a.py", "old_string": "nope\n", "new_string": "a\nb\nc\n"]),
        toolResult(turn: "t1", id: "call_3", outcome: "error"),
        toolCall(turn: "t1", id: "call_4", name: "read_file", args: ["path": "a.py"]),
        toolResult(turn: "t1", id: "call_4"),
    ]
    try writeUnifiedHistory(dir, generation: "0000000000000032", chunks: ["c1": turn1])

    var state = VibeFolderState()
    let first = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(first.deltas.count == 1)
    #expect(first.deltas[0].locAdded == 5)    // 3 written + 2 from the edit
    #expect(first.deltas[0].locRemoved == 1)
    #expect(state.unifiedGeneration == "0000000000000032")

    // Resumed: Vibe rewrites the history into a new chunk holding turn 1 again, plus turn 2,
    // whose provider reuses call ids. Meta is unchanged; only the generation moves.
    let turn2: [[String: Any]] = [
        toolCall(turn: "t2", id: "call_1", name: "write_file", args: ["path": "b.py", "content": "one\n"]),
        toolResult(turn: "t2", id: "call_1"),
    ]
    try writeUnifiedHistory(dir, generation: "0000000000000064", chunks: ["c2": turn1 + turn2])
    let second = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(second.deltas.count == 1)
    #expect(second.deltas[0].locAdded == 1)
    #expect(second.deltas[0].locRemoved == 0)
    #expect(second.deltas[0].isNewSession == false)

    let third = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(third.deltas.isEmpty)
}

@Test func processFolderRetriesUnifiedHistoryWhenAChunkIsMissing() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("unified/0193f2a4-7c1e-7d3a-9b2e-5f6a7b8c9d0e")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try writeUnifiedMeta(dir, input: 1000)
    try writeUnifiedHistory(dir, generation: "0000000000000010", chunks: ["c1": [
        toolCall(turn: "t1", id: "c", name: "write_file", args: ["path": "a.py", "content": "l1\n"]),
        toolResult(turn: "t1", id: "c"),
    ]])
    try FileManager.default.removeItem(at: dir.appendingPathComponent("chunks/c1.json"))

    var state = VibeFolderState()
    let first = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(first.deltas.first?.locAdded == 0)    // tokens and the session still go out
    #expect(state.unifiedGeneration == nil)

    try writeUnifiedHistory(dir, generation: "0000000000000010", chunks: ["c1": [
        toolCall(turn: "t1", id: "c", name: "write_file", args: ["path": "a.py", "content": "l1\n"]),
        toolResult(turn: "t1", id: "c"),
    ]])
    let second = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(second.deltas.first?.locAdded == 1)
}

@Test func vibeFolderStateDecodesCacheWrittenBeforeUnifiedFields() throws {
    let old = #"{"metaMtimeMs":1,"messagesParsedBytes":0,"lastPromptTokens":5,"lastCompletionTokens":1,"lastCost":0,"emittedSession":true}"#
    let state = try JSONDecoder().decode(VibeFolderState.self, from: Data(old.utf8))
    #expect(state.lastPromptTokens == 5)
    #expect(state.unifiedGeneration == nil)
    #expect(state.countedEditCalls == nil)
}

// MARK: - Vibe 3.x cached tokens

private func writeCachedMeta(_ dir: URL, input: Int, cached: Int, output: Int) throws {
    try #"{"session_id":"\#(dir.lastPathComponent)","config":{"model_name":"glm"},"token_usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cached_input_tokens":\#(cached)}}"#
        .write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
}

@Test func processFolderSendsVibeCacheReadsApartFromInput() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("unified/3dce59c4-0000-0000-0000-000000000000")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    // As Vibe 3.2.7 wrote it after three 1000-token prompts, 800 of each from cache.
    try writeCachedMeta(dir, input: 3000, cached: 2400, output: 150)
    var state = VibeFolderState()
    let first = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(first.deltas[0].inputTokens == 600)
    #expect(first.deltas[0].cacheReadTokens == 2400)
    #expect(first.deltas[0].outputTokens == 150)

    state.metaMtimeMs -= 1
    try writeCachedMeta(dir, input: 4000, cached: 3300, output: 200)
    let second = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(second.deltas[0].inputTokens == 100)
    #expect(second.deltas[0].cacheReadTokens == 900)
}

@Test func processFolderDoesNotBackfillCacheReadsForSessionsAlreadySent() throws {
    let root = try makeSessionsDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("unified/3dce59c4-1111-0000-0000-000000000000")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    // Cached by a build that sent input with cache reads included, before this field.
    let old = #"{"metaMtimeMs":1,"messagesParsedBytes":0,"lastPromptTokens":3000,"lastCompletionTokens":150,"lastCost":0,"emittedSession":true}"#
    var state = try JSONDecoder().decode(VibeFolderState.self, from: Data(old.utf8))
    try writeCachedMeta(dir, input: 4000, cached: 3300, output: 200)
    let next = MistralVibeSessionScanner.processFolder(url: dir, state: &state)
    #expect(next.deltas[0].cacheReadTokens == 0)
    #expect(next.deltas[0].inputTokens == 1000)
    #expect(state.lastCachedTokens == 3300)
}
