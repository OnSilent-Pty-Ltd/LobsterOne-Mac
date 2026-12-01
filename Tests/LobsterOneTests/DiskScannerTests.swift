import Testing
import Foundation
@testable import LobsterOne

/// A throwaway scratch root, `~/.claude` and version stores.
private final class FakeDisk {
    let base: String
    var scratch: String { base + "/tmp/claude-501" }
    var claude: URL { URL(fileURLWithPath: base + "/claude") }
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
        try DiskScanner.remove(try #require(items.first { $0.path == idle }), scratchRoot: disk.scratch, claudeDirectory: disk.claude, now: now)
        #expect(!FileManager.default.fileExists(atPath: idle))
        // The other came back into use after the scan.
        try disk.write("new\n", to: other + "/scratchpad/new.txt")
        #expect(throws: DiskScanner.Failure.changed) {
            try DiskScanner.remove(try #require(items.first { $0.path == other }), scratchRoot: disk.scratch, claudeDirectory: disk.claude, now: now)
        }
        #expect(FileManager.default.fileExists(atPath: other + "/scratchpad/out.txt"))
    }

    @Test func aPathTheScannerWouldNotListIsRefused() throws {
        let disk = try FakeDisk()
        try disk.write("keep\n", to: disk.base + "/documents/thesis.txt", modified: old)
        let outside = DiskItem(path: disk.base + "/documents", kind: .scratch, title: "x", detail: nil, state: .clearable, lastUsed: old)
        #expect(throws: DiskScanner.Failure.notKnown) {
            try DiskScanner.remove(outside, scratchRoot: disk.scratch, claudeDirectory: disk.claude, now: now)
        }
        let project = DiskItem(path: disk.scratch, kind: .scratch, title: "x", detail: nil, state: .clearable, lastUsed: old)
        #expect(throws: DiskScanner.Failure.notKnown) {
            try DiskScanner.remove(project, scratchRoot: disk.scratch, claudeDirectory: disk.claude, now: now)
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
        let items = DiskScanner.versions(stores: stores, running: running)
        #expect(items.map(\.title) == ["Claude Code 2.1.2", "Claude Code 2.1.9", "Claude Code 2.1.10",
                                       "Claude Code 2.1.5", "Claude Code 2.1.7", "Claude Code 2.1.8"])
        #expect(items.map(\.state) == [.clearable, .kept("Current"), .kept("Current"), .clearable, .kept("In use"), .kept("Current")])

        try DiskScanner.remove(items[0], stores: stores, running: running)
        #expect(!FileManager.default.fileExists(atPath: "\(cli)/2.1.2"))
        #expect(throws: DiskScanner.Failure.changed) { try DiskScanner.remove(items[4], stores: stores, running: running) }
        // It was old when scanned, and has been started since.
        #expect(throws: DiskScanner.Failure.changed) {
            try DiskScanner.remove(items[3], stores: stores, running: ["\(app)/2.1.5/abc/claude.app/Contents/MacOS/claude"])
        }
        #expect(FileManager.default.fileExists(atPath: "\(app)/2.1.5"))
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
