import Testing
import Foundation
@testable import LobsterOne

private typealias Source = ConfigService.ConfiguredSource
private let claude = Source(type: "claude-code", displayName: "Claude Code", apiKey: "rc_claude")
private let codex = Source(type: "codex", displayName: "Codex", apiKey: "rc_codex")

private func removed(_ check: @escaping (String) async throws -> Void) async -> [String] {
    var removed: [String] = []
    await RejectedTelemetry(check: check, sources: { [claude, codex] }, remove: { removed.append($0) }).removeAll()
    return removed
}

@Test(arguments: [401, 403]) func refusedKeysLoseTheirSettings(code: Int) async {
    #expect(await removed { _ in throw APIError.httpError(statusCode: code, path: "") } == ["claude-code", "codex"])
}

@Test func onlyTheRefusedKeyLosesItsSettings() async {
    #expect(await removed { if $0 == "rc_codex" { throw APIError.httpError(statusCode: 403, path: "") } } == ["codex"])
}

@Test(arguments: [0, 404, 429, 500, 503]) func serverTroubleRemovesNothing(code: Int) async {
    #expect(await removed { _ in throw APIError.httpError(statusCode: code, path: "") } == [])
}

@Test func beingOfflineRemovesNothing() async {
    #expect(await removed { _ in throw URLError(.notConnectedToInternet) } == [])
}

@Test func aKeyWrittenDuringTheCheckStays() async {
    var current = [claude]
    var removed: [String] = []
    await RejectedTelemetry(
        check: { _ in
            current = [Source(type: "claude-code", displayName: "Claude Code", apiKey: "rc_new")]
            throw APIError.httpError(statusCode: 403, path: "")
        },
        sources: { current },
        remove: { removed.append($0) }
    ).removeAll()
    #expect(removed == [])
}

/// The real files: a refused key takes our settings out and leaves the person's own.
@Test func refusedKeyClearsClaudeSettingsOnDisk() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let settings = home.appendingPathComponent(".claude/settings.json")
    try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try #"{"model": "opus", "env": {"FOO": "bar"}}"#.write(to: settings, atomically: true, encoding: .utf8)

    let config = ConfigService(homeDirectory: home)
    try config.writeConfig(apiKey: "rc_gone")
    await RejectedTelemetry(
        check: { _ in throw APIError.httpError(statusCode: 403, path: "") },
        sources: { config.configuredSources() },
        remove: { _ in try? config.removeConfig() }
    ).removeAll()

    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
    #expect(json["env"] as? [String: String] == ["FOO": "bar"])
    #expect(json["model"] as? String == "opus")
    #expect(config.readAPIKey() == nil)
}
