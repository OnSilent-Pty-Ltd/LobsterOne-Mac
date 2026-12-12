import Testing
import Foundation
@testable import LobsterOne

/// A throwaway folder that stands in for a home folder.
private final class FakeHome {
    let base: String
    private let fm = FileManager.default

    init() throws {
        base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("mac-speed-\(UUID().uuidString)").path)
        try fm.createDirectory(atPath: base, withIntermediateDirectories: true)
    }

    deinit { try? fm.removeItem(atPath: base) }

    func folder(_ path: String) throws {
        try fm.createDirectory(atPath: base + "/" + path, withIntermediateDirectories: true)
    }

    func file(_ path: String, _ text: String = "x") throws {
        let url = URL(fileURLWithPath: base + "/" + path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

@Suite struct SimulatorTests {
    let now = Date()

    private func json(_ devices: [[String: Any]], runtime: String = "com.apple.CoreSimulator.SimRuntime.iOS-17-5") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["devices": [runtime: devices]])
    }

    private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    @Test func readsRuntimeNames() {
        #expect(DiskScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-17-5") == "iOS 17.5")
        #expect(DiskScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-0") == "watchOS 11.0")
    }

    @Test func judgesEachSimulator() throws {
        let home = try FakeHome()
        let ids = (0..<5).map { _ in UUID().uuidString }
        for id in ids.dropLast() { try home.folder("Devices/\(id)") }
        let data = try json([
            ["udid": ids[0], "name": "Booted", "state": "Booted", "isAvailable": true, "lastBootedAt": iso(now), "dataPathSize": 100],
            ["udid": ids[1], "name": "Broken", "state": "Shutdown", "isAvailable": false, "dataPathSize": 200, "logPathSize": 5],
            ["udid": ids[2], "name": "Old", "state": "Shutdown", "isAvailable": true, "lastBootedAt": iso(now.addingTimeInterval(-40 * 86_400))],
            ["udid": ids[3], "name": "Fresh", "state": "Shutdown", "isAvailable": true, "lastBootedAt": iso(now.addingTimeInterval(-86_400))],
            // Its folder is not there: never listed, so never deleted.
            ["udid": ids[4], "name": "Gone", "state": "Shutdown", "isAvailable": false],
        ])
        let found = DiskScanner.simulators(json: data, root: home.base + "/Devices", now: now)
        let byName = Dictionary(uniqueKeysWithValues: found.devices.map { ($0.title.components(separatedBy: " \u{00B7} ")[0], $0) })
        #expect(byName.count == 4)
        #expect(byName["Booted"]?.state == .kept("In use"))
        #expect(byName["Broken"]?.state == .clearable)
        #expect(byName["Broken"]?.bytes == 205)
        #expect(byName["Broken"].map(DiskScanner.cannotRun) == true)
        #expect(byName["Old"]?.state == .clearable)
        #expect(byName["Fresh"]?.state == .kept("Recent"))
        #expect(byName["Fresh"]?.title == "Fresh \u{00B7} iOS 17.5")
        #expect(found.runtimes == ["com.apple.CoreSimulator.SimRuntime.iOS-17-5"])
    }

    @Test func aRuntimeNoSimulatorUsesIsClearableButNeverByItself() throws {
        let (used, unused) = (UUID().uuidString, UUID().uuidString)
        let data = try JSONSerialization.data(withJSONObject: [
            used: ["identifier": used, "version": "26.4", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-4", "sizeBytes": 8_000, "deletable": true],
            unused: ["identifier": unused, "version": "18.0", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-0", "sizeBytes": 9_000, "deletable": true],
        ])
        let items = DiskScanner.runtimes(json: data, used: ["com.apple.CoreSimulator.SimRuntime.iOS-26-4"])
        let old = try #require(items.first { $0.title == "iOS 18.0 runtime" })
        #expect(old.state == .clearable)
        #expect(old.bytes == 9_000)
        #expect(DiskScanner.isRuntime(old))
        #expect(items.first { $0.title == "iOS 26.4 runtime" }?.state == .kept("In use"))
        // No date, so the automatic switch never takes it.
        #expect(DiskMonitor.dueForAutoClean([old], days: 7, now: Date()).isEmpty)
    }

    @Test func noXcodeMeansNoSimulators() {
        #expect(DiskScanner.simulators(root: "/nonexistent", simctl: nil).isEmpty)
    }
}

@Suite struct BackupGuardTests {
    @Test func findsRebuildableFoldersOnlyWhereTheirProjectSaysSo() throws {
        let home = try FakeHome()
        let repo = home.base + "/Code/app"
        try home.folder("Code/app/.git")
        try home.folder("Code/app/node_modules/left-pad")
        try home.folder("Code/app/packages/web/node_modules")
        try home.file("Code/app/packages/web/package.json")
        try home.folder("Code/app/packages/web/.next")
        try home.file("Code/app/rust/Cargo.toml")
        try home.folder("Code/app/rust/target")
        // A `target` with no Cargo.toml beside it is someone's own folder.
        try home.folder("Code/app/docs/target")
        try home.file("Code/app/py/.venv/pyvenv.cfg")
        try home.folder("Code/app/.claude/worktrees/feature/node_modules")
        try home.folder(".npm/_cacache")

        let found = BackupGuard.scan(repositories: [repo], home: home.base)
        let paths = Set(found.map { $0.path.replacingOccurrences(of: home.base + "/", with: "") })
        #expect(paths == ["Code/app/node_modules", "Code/app/packages/web/node_modules", "Code/app/packages/web/.next",
                          "Code/app/rust/target", "Code/app/py/.venv", "Code/app/.claude/worktrees/feature/node_modules", ".npm"])
        #expect(found.first { $0.path.hasSuffix("/rust/target") }?.group == .build)
        #expect(found.first { $0.path.hasSuffix("/.npm") }?.group == .caches)
        #expect(found.first { $0.path.hasSuffix("/.npm") }?.repository == nil)
        #expect(found.allSatisfy { !$0.skipped })
    }
}

@Suite struct ICloudCheckTests {
    @Test func readsSyncedFoldersFromFinderSettings() {
        let roots = ICloudCheck.syncedRoots(home: "/Users/me") { $0 == "FXICloudDriveEnabled" || $0 == "FXICloudDriveDesktop" }
        #expect(roots == ["/Users/me/Library/Mobile Documents/com~apple~CloudDocs", "/Users/me/Desktop"])
        #expect(ICloudCheck.syncedRoots(home: "/Users/me") { _ in false }.isEmpty)
    }

    @Test func groupsSessionFoldersByRepositoryAndCountsWorktrees() {
        let folders = ["/Users/me/Desktop/LobsterOne", "/Users/me/Desktop/LobsterOne/api",
                       "/Users/me/Desktop/LobsterOne/.claude/worktrees/a", "/Users/me/Desktop/LobsterOne/.claude/worktrees/b/web",
                       "/Users/me/Code/other", "/Users/me/Documents/site"]
        let synced = ICloudCheck.synced(sessionFolders: folders, roots: ["/Users/me/Desktop"])
        #expect(synced.map(\.path) == ["/Users/me/Desktop/LobsterOne"])
        #expect(synced.first?.worktrees == 2)
        #expect(synced.first?.place == "Desktop")
    }

    @Test func findsTheRepositoryAboveASessionFolder() throws {
        let home = try FakeHome()
        try home.folder("Code/app/.git")
        try home.folder("Code/app/api/src")
        try home.folder("Code/loose")
        let roots = ICloudCheck.repositories(sessionFolders: [home.base + "/Code/app/api/src", home.base + "/Code/app/.claude/worktrees/x",
                                                              home.base + "/Code/loose"],
                                             access: .open, home: home.base)
        #expect(roots == [home.base + "/Code/app"])
    }
}

@Suite struct SpotlightGuardTests {
    @Test func groupsRepositoriesThatShareAFolder() {
        let home = "/Users/me"
        let folders = SpotlightGuard.codeFolders(repositories: ["/Users/me/Code/a", "/Users/me/Code/b", "/Users/me/Desktop/LobsterOne",
                                                               "/Users/me/Desktop/pxCream", "/Users/me/solo/app"], home: home)
        // Two repos on the Desktop stay apart: the Desktop itself is never offered.
        #expect(folders.map(\.path) == ["/Users/me/Code", "/Users/me/Desktop/LobsterOne", "/Users/me/Desktop/pxCream", "/Users/me/solo/app"])
        #expect(folders.first?.count == 2)
    }

    @Test func offersOnlyToolFoldersThatExist() throws {
        let home = try FakeHome()
        try home.folder(".claude")
        try home.folder("Library/pnpm")
        let folders = SpotlightGuard.folders(repositories: [], home: home.base)
        #expect(folders.map(\.kind) == [.packages, .claude])
        #expect(folders.first?.detail == "~/Library/pnpm")
    }

    @Test func formatsShortCounts() {
        #expect(SpeedFormat.short(412_860) == "412K")
        #expect(SpeedFormat.short(1_240_000) == "1.2M")
        #expect(SpeedFormat.short(900) == "900")
    }
}
