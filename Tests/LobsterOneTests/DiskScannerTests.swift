import Testing
import Foundation
@testable import LobsterOne

/// A throwaway scratch root, `~/.claude` and version stores.
private final class FakeDisk {
    let base: String
    var scratch: String { base + "/tmp/claude-501" }
    var claude: URL { URL(fileURLWithPath: base + "/claude") }
    /// Every place inside the throwaway folder, so a test can never reach the real ones.
    var places: DiskScanner.Places {
        DiskScanner.Places(scratch: scratch, stores: [], derivedData: base + "/DerivedData", npx: base + "/npx",
                           simulators: base + "/Simulators", simctl: nil)
    }
    private let fm = FileManager.default

    init() throws {
        base = WorktreeScanner.resolved(fm.temporaryDirectory.appendingPathComponent("disk-scanner-\(UUID().uuidString)").path)
        try fm.createDirectory(atPath: scratch, withIntermediateDirectories: true)
    }

    deinit { try? fm.removeItem(atPath: base) }

    func write(_ text: String, to path: String, modified: Date? = nil) throws {
        let url = URL(fileURLWithPath: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if let modified { try age(path, modified) }
    }

    func age(_ path: String, _ date: Date) throws {
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: path)
    }

    /// A session's scratch folder holding one file, with every date in it set to `used`. Returns its path.
    func session(_ id: String = UUID().uuidString, project: String = "-Users-me-app", used: Date, title: String? = nil,
                 transcriptUsed: Date? = nil) throws -> String {
        let path = "\(scratch)/\(project)/\(id)"
        try write("render\n", to: path + "/scratchpad/out.txt", modified: used)
        try age(path + "/scratchpad", used)
        try age(path, used)
        if let title {
            let lines = [#"{"type":"user","cwd":"/Users/me/app","message":"hi"}"#,
                         #"{"type":"custom-title","customTitle":"Draft","sessionId":"x"}"#,
                         #"{"type":"custom-title","customTitle":\#(String(decoding: try JSONEncoder().encode(title), as: UTF8.self)),"sessionId":"x"}"#]
            try write(lines.joined(separator: "\n") + "\n", to: claude.path + "/projects/\(project)/\(id).jsonl", modified: transcriptUsed ?? used)
        }
        return path
    }

    func scan(now: Date) -> [DiskItem] {
        DiskScanner.scratch(root: scratch, claudeDirectory: claude, now: now)
    }
}

@Suite struct DiskScannerTests {
    let now = Date()
    var old: Date { now.addingTimeInterval(-3 * 86_400) }

    @Test func aScratchFolderLeftAloneForADayIsClearable() throws {
        let disk = try FakeDisk()
        let idle = try disk.session(used: old, title: "Reel \"render\"")
        let live = try disk.session(used: now.addingTimeInterval(-600))
        let items = disk.scan(now: now)
        let found = try #require(items.first { $0.path == idle })
        #expect(found.state == .clearable)
        #expect(found.title == "Reel \"render\"")
        #expect(found.detail == "app")
        #expect(items.first { $0.path == live }?.state == .kept("In use"))
        #expect(items.first { $0.path == live }?.title == "Untitled session")
    }

    @Test func aSessionStillWritingKeepsItsOldScratchFolder() throws {
        let disk = try FakeDisk()
        let path = try disk.session(used: old, title: "Long job", transcriptUsed: now.addingTimeInterval(-60))
        #expect(disk.scan(now: now).first { $0.path == path }?.state == .kept("In use"))
    }

    @Test func foldersThatAreNotASessionsAreShownButKept() throws {
        let disk = try FakeDisk()
        try disk.write("x\n", to: disk.scratch + "/my-build/Products/app", modified: old)
        try disk.age(disk.scratch + "/my-build", old)
        // A link named like a session is not followed.
        let target = disk.base + "/elsewhere"
        try disk.write("keep\n", to: target + "/file.txt", modified: old)
        try FileManager.default.createDirectory(atPath: disk.scratch + "/-Users-me-app", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: disk.scratch + "/-Users-me-app/\(UUID().uuidString)", withDestinationPath: target)
        let items = disk.scan(now: now)
        #expect(items.map(\.title) == ["-Users-me-app", "my-build"])
        #expect(items.allSatisfy { $0.state == .kept("Unknown") })
    }

    @Test func clearingRemovesOnlyWhatIsStillIdle() throws {
        let disk = try FakeDisk()
        let idle = try disk.session(used: old)
        let other = try disk.session(used: old)
        let items = disk.scan(now: now)
        try DiskScanner.remove(try #require(items.first { $0.path == idle }), places: disk.places, claudeDirectory: disk.claude, now: now)
        #expect(!FileManager.default.fileExists(atPath: idle))
        // The other came back into use after the scan.
        try disk.write("new\n", to: other + "/scratchpad/new.txt")
        #expect(throws: DiskScanner.Failure.changed) {
            try DiskScanner.remove(try #require(items.first { $0.path == other }), places: disk.places, claudeDirectory: disk.claude, now: now)
        }
        #expect(FileManager.default.fileExists(atPath: other + "/scratchpad/out.txt"))
    }

    @Test func aFolderWithAGitCheckoutInItIsKept() throws {
        let disk = try FakeDisk()
        let clone = try disk.session(used: old), linked = try disk.session(used: old), plain = try disk.session(used: old)
        try disk.write("ref: refs/heads/main\n", to: clone + "/scratchpad/deep/down/app/.git/HEAD")
        try disk.write("gitdir: /somewhere\n", to: linked + "/scratchpad/app/.git")
        for path in [clone, linked] {
            for part in ["/scratchpad/deep/down/app/.git", "/scratchpad/deep/down/app", "/scratchpad/deep/down", "/scratchpad/deep",
                         "/scratchpad/app/.git", "/scratchpad/app", "/scratchpad", ""] where FileManager.default.fileExists(atPath: path + part) {
                try disk.age(path + part, old)
            }
        }
        let items = disk.scan(now: now)
        #expect(items.first { $0.path == clone }?.state == .checkout)
        #expect(items.first { $0.path == linked }?.state == .checkout)
        #expect(items.first { $0.path == plain }?.state == .clearable)
        #expect(throws: DiskScanner.Failure.changed) {
            try DiskScanner.remove(try #require(items.first { $0.path == clone }), places: disk.places, claudeDirectory: disk.claude, now: now)
        }
        #expect(FileManager.default.fileExists(atPath: clone + "/scratchpad/deep/down/app/.git/HEAD"))
    }

    @Test func aScratchRootThatIsALinkOrSomeoneElsesIsNotRead() throws {
        let disk = try FakeDisk()
        _ = try disk.session(used: old)
        #expect(disk.scan(now: now).count == 1)
        let link = disk.base + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: disk.scratch)
        #expect(DiskScanner.scratch(root: link, claudeDirectory: disk.claude, now: now).isEmpty)
        // Root's folder, whoever runs this.
        #expect(DiskScanner.scratch(root: "/usr", claudeDirectory: disk.claude, now: now).isEmpty)
    }

    @Test func aPathTheScannerWouldNotListIsRefused() throws {
        let disk = try FakeDisk()
        try disk.write("keep\n", to: disk.base + "/documents/thesis.txt", modified: old)
        let outside = DiskItem(path: disk.base + "/documents", kind: .scratch, title: "x", detail: nil, state: .clearable, lastUsed: old)
        #expect(throws: DiskScanner.Failure.notKnown) {
            try DiskScanner.remove(outside, places: disk.places, claudeDirectory: disk.claude, now: now)
        }
        let project = DiskItem(path: disk.scratch, kind: .scratch, title: "x", detail: nil, state: .clearable, lastUsed: old)
        #expect(throws: DiskScanner.Failure.notKnown) {
            try DiskScanner.remove(project, places: disk.places, claudeDirectory: disk.claude, now: now)
        }
        #expect(FileManager.default.fileExists(atPath: disk.base + "/documents/thesis.txt"))
    }

    @Test func oldVersionsAreTheOnesNothingPointsAtOrRuns() throws {
        let disk = try FakeDisk()
        let cli = disk.base + "/versions", app = disk.base + "/claude-code"
        for name in ["2.1.2", "2.1.9", "2.1.10", "notes.txt"] { try disk.write("binary\n", to: "\(cli)/\(name)") }
        for name in ["2.1.5", "2.1.7", "2.1.8"] { try disk.write("binary\n", to: "\(app)/\(name)/abc/claude.app/Contents/MacOS/claude") }
        try FileManager.default.createSymbolicLink(atPath: disk.base + "/claude", withDestinationPath: "\(cli)/2.1.9")
        let stores = [DiskScanner.VersionStore(folder: cli, label: "Command line", current: disk.base + "/claude"),
                      DiskScanner.VersionStore(folder: app, label: "Desktop app", current: nil)]
        let running = ["\(app)/2.1.7/abc/claude.app/Contents/MacOS/claude"]
        var places = disk.places
        places.stores = stores
        let items = DiskScanner.versions(stores: stores, running: running)
        #expect(items.map(\.title) == ["Claude Code 2.1.2", "Claude Code 2.1.9", "Claude Code 2.1.10",
                                       "Claude Code 2.1.5", "Claude Code 2.1.7", "Claude Code 2.1.8"])
        #expect(items.map(\.state) == [.clearable, .kept("Current"), .kept("Current"), .clearable, .kept("In use"), .kept("Current")])

        try DiskScanner.remove(items[0], places: places, running: running)
        #expect(!FileManager.default.fileExists(atPath: "\(cli)/2.1.2"))
        #expect(throws: DiskScanner.Failure.changed) { try DiskScanner.remove(items[4], places: places, running: running) }
        // It was old when scanned, and has been started since.
        #expect(throws: DiskScanner.Failure.changed) {
            try DiskScanner.remove(items[3], places: places, running: ["\(app)/2.1.5/abc/claude.app/Contents/MacOS/claude"])
        }
        #expect(FileManager.default.fileExists(atPath: "\(app)/2.1.5"))
    }

    @Test func buildFoldersAreListedOnlyWhenTheirProjectIsGone() throws {
        let disk = try FakeDisk()
        let derived = disk.places.derivedData
        func build(_ name: String, workspace: String?, used: Date) throws {
            try disk.write("o\n", to: "\(derived)/\(name)/Build/app.o", modified: used)
            if let workspace {
                let plist = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
                try plist.write(to: URL(fileURLWithPath: "\(derived)/\(name)/info.plist"))
            }
            try disk.age("\(derived)/\(name)", used)
        }
        try disk.write("project\n", to: disk.base + "/app/App.xcodeproj/project.pbxproj")
        try build("App-abcdefgh", workspace: disk.base + "/app/App.xcodeproj", used: old)
        try build("App-zyxwvuts", workspace: disk.base + "/app/.claude/worktrees/gone/App.xcodeproj", used: old)
        try build("Fresh-qqqqqqqq", workspace: disk.base + "/removed/Fresh.xcodeproj", used: now.addingTimeInterval(-60))
        try build("NoRecord-pppppppp", workspace: nil, used: old)
        try build("ModuleCache.noindex", workspace: nil, used: old)
        let items = DiskScanner.builds(derivedData: derived, now: now)
        #expect(items.map(\.title) == ["App", "Fresh"])
        #expect(items.map(\.state) == [.clearable, .kept("In use")])
        #expect(items[0].detail?.hasSuffix("/app/.claude/worktrees/gone/App.xcodeproj") == true)

        try DiskScanner.remove(items[0], places: disk.places, now: now)
        #expect(!FileManager.default.fileExists(atPath: "\(derived)/App-zyxwvuts"))
        // The build of a project that is still there is not the scanner's to list, so not its to clear.
        let live = DiskItem(path: "\(derived)/App-abcdefgh", kind: .build, title: "App", detail: nil, state: .clearable, lastUsed: old)
        #expect(throws: DiskScanner.Failure.notKnown) { try DiskScanner.remove(live, places: disk.places, now: now) }
        #expect(FileManager.default.fileExists(atPath: "\(derived)/App-abcdefgh/Build/app.o"))
        #expect(DiskScanner.projectTitle("Robocog---Mac-fioeszqhbcklfoeqblzegqsytosw") == "Robocog---Mac")
        #expect(DiskScanner.isOnMissingVolume("/Volumes/No Such Disk \(UUID().uuidString)/app/App.xcodeproj"))
        #expect(!DiskScanner.isOnMissingVolume(disk.base + "/app/App.xcodeproj"))
    }

    @Test func npxToolsGoStaleAfterAMonthUnlessRunning() throws {
        let disk = try FakeDisk()
        let root = disk.places.npx
        func tool(_ hash: String, packages: [String], used: Date) throws {
            let deps = packages.map { "\"\($0)\": \"^1.0.0\"" }.joined(separator: ", ")
            try disk.write("module.exports = 1\n", to: "\(root)/\(hash)/node_modules/\(packages[0])/index.js", modified: used)
            try disk.write("{ \"dependencies\": { \(deps) } }", to: "\(root)/\(hash)/package.json", modified: used)
            for path in ["\(root)/\(hash)/node_modules", "\(root)/\(hash)"] { try disk.age(path, used) }
        }
        let stale = now.addingTimeInterval(-60 * 86_400)
        try tool("aaa", packages: ["tsx"], used: stale)
        try tool("bbb", packages: ["@scope/server", "zod"], used: stale)
        try tool("ccc", packages: ["recent-tool"], used: now.addingTimeInterval(-86_400))
        try disk.write("x\n", to: "\(root)/not-a-tool/readme.txt", modified: stale)
        let running = ["node \(root)/bbb/node_modules/.bin/server --stdio"]
        let items = DiskScanner.npx(root: root, running: running, now: now)
        #expect(items.map(\.title) == ["tsx", "@scope/server, zod", "recent-tool"])
        #expect(items.map(\.state) == [.clearable, .kept("In use"), .kept("Recent")])

        try DiskScanner.remove(items[0], places: disk.places, running: running, now: now)
        #expect(!FileManager.default.fileExists(atPath: "\(root)/aaa"))
        // Clearable when scanned, then started.
        let started = DiskItem(path: "\(root)/bbb", kind: .npx, title: "x", detail: nil, state: .clearable, lastUsed: stale)
        #expect(throws: DiskScanner.Failure.changed) { try DiskScanner.remove(started, places: disk.places, running: running, now: now) }
        #expect(FileManager.default.fileExists(atPath: "\(root)/bbb/package.json"))
    }

    @Test func theDiskAlertFiresOncePerPileUp() {
        let over = DiskAlert.threshold + 1, under = DiskAlert.threshold - 1
        #expect(DiskAlert.decide(safeBytes: over, enabled: true, notified: false) == (true, true))
        #expect(DiskAlert.decide(safeBytes: over, enabled: true, notified: true) == (false, true))
        // Cleared, so the next pile-up is news again.
        #expect(DiskAlert.decide(safeBytes: under, enabled: true, notified: true) == (false, false))
        // Switched off: silent, and turning it on later still tells about what is already there.
        #expect(DiskAlert.decide(safeBytes: over, enabled: false, notified: false) == (false, false))
    }

    @Test func autoCleanIsOffUntilTurnedOnAndWaitsTheChosenDays() throws {
        let defaults = try #require(UserDefaults(suiteName: "auto-clean-\(UUID().uuidString)"))
        #expect(DiskAutoClean.days(.scratch, defaults: defaults) == nil)
        defaults.set(true, forKey: DiskAutoClean.enabledKey(.scratch))
        #expect(DiskAutoClean.days(.scratch, defaults: defaults) == 30)
        defaults.set(14, forKey: DiskAutoClean.daysKey(.scratch))
        #expect(DiskAutoClean.days(.scratch, defaults: defaults) == 14)
        // A number the menu does not offer falls back to the default, not to "at once".
        defaults.set(0, forKey: DiskAutoClean.daysKey(.scratch))
        #expect(DiskAutoClean.days(.scratch, defaults: defaults) == 30)
        // One kind's switch says nothing about another's.
        #expect(DiskAutoClean.days(.npx, defaults: defaults) == nil)

        #expect(DiskAutoClean.isDue(now.addingTimeInterval(-31 * 86_400), days: 30, now: now))
        #expect(!DiskAutoClean.isDue(now.addingTimeInterval(-29 * 86_400), days: 30, now: now))
        #expect(!DiskAutoClean.isDue(nil, days: 7, now: now))

        func item(_ name: String, _ state: DiskItem.State, days: Double) -> DiskItem {
            DiskItem(path: "/tmp/\(name)", kind: .scratch, title: name, detail: nil, state: state, lastUsed: now.addingTimeInterval(-days * 86_400))
        }
        let items = [item("old", .clearable, days: 40), item("recent", .clearable, days: 3), item("old-in-use", .kept("In use"), days: 40),
                     item("old-unknown", .kept("Unknown"), days: 400)]
        #expect(DiskMonitor.dueForAutoClean(items, days: 30, now: now).map(\.title) == ["old"])
        #expect(DiskMonitor.dueForAutoClean(items, days: 60, now: now).isEmpty)

        #expect(DiskAutoClean.last(.scratch, defaults: defaults) == nil)
        let record = DiskAutoClean.Record(date: Date(timeIntervalSince1970: 1_800_000_000), count: 3, bytes: 12_345)
        DiskAutoClean.record(record, for: .scratch, defaults: defaults)
        #expect(DiskAutoClean.last(.scratch, defaults: defaults) == record)
    }

    @Test func theFirstReleasesWorktreeSwitchCarriesOver() throws {
        let on = try #require(UserDefaults(suiteName: "auto-clean-\(UUID().uuidString)"))
        on.set(true, forKey: "worktreesAutoRemove")
        DiskAutoClean.migrate(defaults: on)
        #expect(DiskAutoClean.days(.worktrees, defaults: on) == 7)
        #expect(on.object(forKey: "worktreesAutoRemove") == nil)
        // Run again after the person has changed their mind: their choice stands.
        on.set(false, forKey: DiskAutoClean.enabledKey(.worktrees))
        DiskAutoClean.migrate(defaults: on)
        #expect(DiskAutoClean.days(.worktrees, defaults: on) == nil)

        let off = try #require(UserDefaults(suiteName: "auto-clean-\(UUID().uuidString)"))
        off.set(false, forKey: "worktreesAutoRemove")
        DiskAutoClean.migrate(defaults: off)
        #expect(DiskAutoClean.days(.worktrees, defaults: off) == nil)
    }

    @Test func versionsCompareByNumber() {
        #expect(DiskScanner.isOlder("2.1.99", than: "2.1.325"))
        #expect(!DiskScanner.isOlder("2.10", than: "2.9.9"))
        #expect(!DiskScanner.isOlder("2.1", than: "2.1.0"))
        #expect(DiskScanner.isVersion("2.1.325"))
        #expect(!DiskScanner.isVersion("2"))
        #expect(!DiskScanner.isVersion("2.1.x"))
        #expect(!DiskScanner.isVersion("../2.1"))
    }

    @Test func sizeCountsAFileOrAFolder() throws {
        let disk = try FakeDisk()
        try disk.write(String(repeating: "x", count: 20_000), to: disk.base + "/one/file.bin")
        #expect(DiskScanner.size(of: disk.base + "/one/file.bin") >= 20_000)
        #expect(DiskScanner.size(of: disk.base + "/one") == DiskScanner.size(of: disk.base + "/one/file.bin"))
        #expect(DiskScanner.size(of: disk.base + "/missing") == 0)
    }
}
