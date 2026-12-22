import Foundation
import Testing
@testable import LobsterOne

private func makeHome(_ binaries: [String]) throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeBinary-\(UUID().uuidString)")
    for path in binaries {
        let url = home.appendingPathComponent("Library/Application Support/Claude/claude-code/\(path)/claude.app/Contents/MacOS/claude")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(FileManager.default.createFile(atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o755]))
    }
    return home
}

@Test func desktopClaudeIsFoundAtTheNewestVersion() throws {
    let home = try makeHome(["2.1.99/aaa", "2.1.353/aa46899d581d"])
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(ClaudeCredentialService.desktopClaudeBinary(home: home.path)?
        .hasSuffix("claude-code/2.1.353/aa46899d581d/claude.app/Contents/MacOS/claude") == true)
}

@Test func desktopClaudeSkipsAVersionStillDownloading() throws {
    let home = try makeHome(["2.1.353"])
    defer { try? FileManager.default.removeItem(at: home) }
    let half = home.appendingPathComponent("Library/Application Support/Claude/claude-code/2.1.360/bbb")
    try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
    #expect(ClaudeCredentialService.desktopClaudeBinary(home: home.path)?
        .hasSuffix("claude-code/2.1.353/claude.app/Contents/MacOS/claude") == true)
}

@Test func desktopClaudeIsNilWithoutTheApp() {
    #expect(ClaudeCredentialService.desktopClaudeBinary(home: "/nonexistent") == nil)
}
