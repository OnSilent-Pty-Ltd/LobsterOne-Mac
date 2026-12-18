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
