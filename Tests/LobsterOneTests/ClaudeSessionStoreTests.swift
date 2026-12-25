import Foundation
import Testing
@testable import LobsterOne

/// A projects folder in a place of its own, and the cache beside it.
private struct Place {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("StoreTests-\(UUID().uuidString)")
    var projects: URL { root.appendingPathComponent("projects") }
    var cachePath: URL { root.appendingPathComponent("caches/cache.json") }

    init() throws {
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    }

    func log(_ session: String, project: String = "-Users-me-app") -> URL {
        projects.appendingPathComponent("\(project)/\(session).jsonl")
    }

    func store(fullCheckInterval: TimeInterval = 0, saveInterval: TimeInterval = 3600) -> ClaudeSessionStore {
        ClaudeSessionStore(projectsDir: projects, cachePath: cachePath, fullCheckInterval: fullCheckInterval, saveInterval: saveInterval)
    }

    func cache() throws -> ClaudeScannerCache {
        try JSONDecoder().decode(ClaudeScannerCache.self, from: Data(contentsOf: cachePath))
    }
}

private func reply(_ session: String, input: Int, output: Int = 0) -> String {
    #"{"type":"assistant","sessionId":"\#(session)","timestamp":"2026-12-25T10:00:00.000Z","message":{"model":"claude-opus-5-5","usage":{"input_tokens":\#(input),"output_tokens":\#(output)}}}"# + "\n"
}

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
}

/// Old enough that only a report from the file system draws a scan's attention to it.
private func age(_ url: URL) throws {
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: url.path)
}

/// Session id to input tokens.
private func scan(_ store: ClaudeSessionStore, accepted: Bool = true) async -> [String: Int] {
    guard let found = await store.scan(username: "me", stop: .init()) else { return [:] }
    await store.uploaded(found, accepted: accepted)
    return Dictionary(uniqueKeysWithValues: found.sessions.map { ($0.session_id, $0.input_tokens) })
}

// MARK: - Reading in pieces

@Test func aLogReadInPiecesGivesTheSameLines() throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    // Blank lines, a line longer than several pieces, one that ends with its piece, and a half-written end.
    let long = String(repeating: "é long ", count: 40)
    let url = place.log("s")
    try write("one\n\n\ntwo\n\(long)\n12345678901\nthree\n\(long)", to: url)
    for size in [4, 12, 13, 64, 1 << 20] {
        let handle = try FileHandle(forReadingFrom: url)
        var log = ClaudeLogPieces(handle, from: 0, pieceSize: size)
        var lines: [String] = []
        while let piece = log.next() { ClaudeLogPieces.forEachLine(in: piece) { lines.append(String(decoding: $0, as: UTF8.self)) } }
        #expect(lines == ["one", "two", long, "12345678901", "three"], "in pieces of \(size)")
        #expect(Int(log.offset) == "one\n\n\ntwo\n\(long)\n12345678901\nthree\n".utf8.count)
    }
}

@Test func aHalfWrittenLineIsCountedOnceItIsWhole() throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    let url = place.log("s"), second = reply("s", input: 7)
    try write(reply("s", input: 5) + second.prefix(40), to: url)
    var state = ClaudeFileState()
    ClaudeSessionScanner.parseSession(url: url, id: "s", state: &state)
    #expect(state.inputTokens == 5)
    try write(String(second.dropFirst(40)), to: url)
    ClaudeSessionScanner.parseSession(url: url, id: "s", state: &state)
    #expect(state.inputTokens == 12)
}

/// The log's date is taken before it is read. Taken after, a line that lands in between is under a
/// date that says it was read, and waits for the log to change again, which a finished one never does.
@Test func aLineWrittenWhileTheLogIsReadIsFoundNextTime() throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    let url = place.log("s")
    try write(reply("s", input: 5), to: url)
    var state = ClaudeFileState()
    ClaudeSessionScanner.parseSession(url: url, id: "s", state: &state, onPiece: { _ in
        try? write(reply("s", input: 7), to: url)
        return true
    })
    #expect(state.inputTokens == 5)
    let stamp = try #require(ClaudeLogStamp(path: url.path))
    #expect(stamp.size != state.size)
    ClaudeSessionScanner.parseSession(url: url, id: "s", state: &state)
    #expect(state.inputTokens == 12)
}

/// The cache of an older version holds dates as FileManager gives them. One that came out a
/// millisecond off would make an old log look new.
@Test func aLogsDateIsTheOneFileManagerGives() throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    let url = place.log("s")
    try write("x", to: url)
    // Whole milliseconds, where rounding shows.
    for millisecond in 0..<1000 {
        let time = timespec(tv_sec: 1_766_000_000 + millisecond * 7919, tv_nsec: millisecond * 1_000_000)
        #expect(utimensat(AT_FDCWD, url.path, [time, time], 0) == 0)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let date = try #require(attributes[.modificationDate] as? Date)
        #expect(ClaudeLogStamp(path: url.path)?.mtimeUnixMs == Int64(date.timeIntervalSince1970 * 1000))
    }
}

@Test func toolErrorsLandOnTheirCallHoweverLongTheLog() throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    // Several pieces, and more calls than are kept.
    let padding = String(repeating: "x", count: 5000)
    func call(_ n: Int) -> String {
        #"{"type":"assistant","sessionId":"s","message":{"content":[{"type":"text","text":"\#(padding)"},{"type":"tool_use","id":"t\#(n)","name":"Tool\#(n)","input":{}}]}}"# + "\n"
    }
    func failure(_ n: Int) -> String {
        #"{"type":"user","sessionId":"s","message":{"content":[{"type":"tool_result","tool_use_id":"t\#(n)","is_error":true}]}}"# + "\n"
    }
    let url = place.log("s")
    // The first call's result comes when that call is long dropped; it must not land on another one.
    try write((0..<1200).map(call).joined() + failure(0) + failure(1000), to: url)
    var state = ClaudeFileState()
    ClaudeSessionScanner.parseSession(url: url, id: "s", state: &state)
    #expect(state.toolCallCount == 1200)
    #expect(state.toolErrorCount == 2)
    #expect(state.toolCalls.count == 500)
    #expect(state.toolCalls.first?.toolName == "Tool700")
    #expect(state.toolCalls.filter(\.isError).map(\.toolName) == ["Tool1000"])
}

// MARK: - The cache on disk

@Test func theCacheIsWrittenOnlyWhenSomethingChanged() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let store = place.store(saveInterval: 0)
    #expect(await scan(store) == ["s": 5])
    let first = try FileManager.default.attributesOfItem(atPath: place.cachePath.path)[.systemFileNumber] as? Int

    // Each write is a new file, so the same one means none was made.
    #expect(await scan(store) == [:])
    store.saveAndWait()
    #expect(try FileManager.default.attributesOfItem(atPath: place.cachePath.path)[.systemFileNumber] as? Int == first)

    try write(reply("s", input: 1), to: place.log("s"))
    #expect(await scan(store) == ["s": 6])
    #expect(try place.cache().files.values.first?.lastUploadedTokens == 6)
}

@Test func changesWaitForTheNextWriteOrForQuitting() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let store = place.store()
    _ = await scan(store)
    #expect(!FileManager.default.fileExists(atPath: place.cachePath.path))
    store.saveAndWait()
    #expect(try place.cache().files.values.first?.lastUploadedTokens == 5)
}

@Test func aCrashBeforeTheCacheIsWrittenCountsNothingTwice() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let first = place.store()
    _ = await scan(first)
    first.saveAndWait()
    try write(reply("s", input: 7), to: place.log("s"))
    #expect(await scan(first) == ["s": 12])

    // Never saved: the next start goes on from the older counts and sends the same total again.
    let second = place.store()
    #expect(await scan(second) == ["s": 12])
    #expect(await scan(second) == [:])
}

@Test func aTruncatedCacheIsReplacedAndEveryTotalIsRight() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("a", input: 5), to: place.log("a"))
    try write(reply("b", input: 7), to: place.log("b"))
    let first = place.store()
    _ = await scan(first)
    first.saveAndWait()
    let whole = try Data(contentsOf: place.cachePath)
    for length in [0, 1, whole.count / 2, whole.count - 1] {
        try whole.prefix(length).write(to: place.cachePath)
        let store = place.store()
        #expect(await scan(store) == ["a": 5, "b": 7], "cut to \(length) bytes")
        store.saveAndWait()
        #expect(try place.cache().files.count == 2)
    }
}

@Test func theCacheOfTheVersionBeforeIsTakenAsItIs() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    let url = place.log("s")
    try write(reply("s", input: 5), to: url)
    let stamp = try #require(ClaudeLogStamp(path: url.path))
    // As build 261 wrote it. The tokens differ from the log's, so reading the log again would show.
    let key = try #require(try FileManager.default.contentsOfDirectory(at: place.projects, includingPropertiesForKeys: nil).first)
        .appendingPathComponent("s.jsonl").path
    let old = #"{"version":2,"lastScanUnixMs":1,"files":{"\#(key)":{"mtimeUnixMs":\#(stamp.mtimeUnixMs),"size":\#(stamp.size),"parsedBytes":\#(stamp.size),"sessionId":"s","inputTokens":100,"outputTokens":0,"cacheReadTokens":0,"cacheCreationTokens":0,"lastUploadedTokens":100,"toolCallCount":0,"toolErrorCount":0,"filesModifiedCount":0,"planModeTurns":0,"executionTurns":1,"toolCalls":[],"modelUsage":{},"filesModified":[]}}}"#
    try FileManager.default.createDirectory(at: place.cachePath.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(old.utf8).write(to: place.cachePath)

    let store = place.store()
    #expect(await scan(store) == [:])
    try write(reply("s", input: 1), to: url)
    #expect(await scan(store) == ["s": 101])
}

// MARK: - What is found

@Test func aRefusedSessionIsFoundAgainUntilItIsTaken() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let store = place.store(fullCheckInterval: 3600)
    #expect(await scan(store, accepted: false) == ["s": 5])
    try age(place.log("s"))
    #expect(await scan(store, accepted: false) == ["s": 5])
    #expect(await scan(store) == ["s": 5])
    #expect(await scan(store) == [:])
}

@Test func aStoppedScanSendsNothingAndTheNextOneSendsItAll() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("a", input: 5), to: place.log("a"))
    try write(reply("b", input: 7), to: place.log("b"))
    let store = place.store(fullCheckInterval: 3600)
    let stop = ClaudeSessionStore.StopFlag()
    stop.raise()
    #expect(await store.scan(username: "me", stop: stop) == nil)
    #expect(await scan(store) == ["a": 5, "b": 7])
}

@Test func betweenFullChecksOnlyReportedLogsAreReadAndNoneIsMissed() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    let old = place.log("old"), agent = place.projects.appendingPathComponent("-Users-me-app/old/subagents/agent-1.jsonl")
    try write(reply("old", input: 5), to: old)
    try write(reply("still", input: 5), to: place.log("still"))
    try age(old)
    try age(place.log("still"))
    let store = place.store(fullCheckInterval: 3600)
    #expect(await scan(store) == ["old": 5, "still": 5])

    // Reports trail a change by a moment, so the scans are repeated until it shows.
    func found(_ wanted: [String: Int]) async -> [String: Int] {
        var all: [String: Int] = [:]
        for _ in 0..<300 where all != wanted {
            try? await Task.sleep(for: .milliseconds(100))
            all.merge(await scan(store)) { $1 }
        }
        return all
    }
    try write(reply("old", input: 7), to: old)
    #expect(await found(["old": 12]) == ["old": 12])
    try write(reply("old", input: 3), to: agent)
    #expect(await found(["agent-1": 3]) == ["agent-1": 3])
    try write(reply("new", input: 9), to: place.log("new", project: "-Users-me-other"))
    #expect(await found(["new": 9]) == ["new": 9])

    // A project folder moved in whole is one report, for the folder.
    let outside = place.root.appendingPathComponent("moved")
    try write(reply("moved", input: 4), to: outside.appendingPathComponent("moved.jsonl"))
    try age(outside.appendingPathComponent("moved.jsonl"))
    try FileManager.default.moveItem(at: outside, to: place.projects.appendingPathComponent("-Users-me-moved"))
    #expect(await found(["moved": 4]) == ["moved": 4])

    try FileManager.default.removeItem(at: old)
    for _ in 0..<300 {
        _ = await scan(store)
        store.saveAndWait()
        if try place.cache().files.keys.allSatisfy({ !$0.hasSuffix("/old.jsonl") }) { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(try place.cache().files.keys.contains { $0.hasSuffix("/old.jsonl") } == false)
}

/// The file system reports nothing for a log until the program writing it lets go of it.
@Test func aLogHeldOpenWhileItIsWrittenIsReadByEveryScan() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let store = place.store(fullCheckInterval: 3600)
    #expect(await scan(store) == ["s": 5])
    let handle = try FileHandle(forWritingTo: place.log("s"))
    defer { try? handle.close() }
    try handle.seekToEnd()
    for total in [6, 7, 8] {
        try handle.write(contentsOf: Data(reply("s", input: 1).utf8))
        #expect(await scan(store) == ["s": total])
    }
}

@Test func aScanScopeHoldsTheSessionsItsPathsBelongTo() {
    var scope = ClaudeScanScope.nothing
    scope.add(path: "/p/-app/s1.jsonl", under: "/p")
    scope.add(path: "/p/-app/s2/subagents/agent-1.jsonl", under: "/p")
    scope.add(path: "/p/-whole", under: "/p")
    #expect(scope.includes(project: "-app", session: "s1"))
    #expect(scope.includes(project: "-app", session: "s2"))
    #expect(!scope.includes(project: "-app", session: "s3"))
    #expect(scope.includes(project: "-whole", session: "any"))
    #expect(!scope.includes(project: "-other"))
    #expect(scope.includes(path: "/p/-app/s1/subagents/a.jsonl", under: "/p"))
    #expect(!scope.includes(path: "/elsewhere/-app/s1.jsonl", under: "/p"))
    #expect(!scope.isEverything)
    // What cannot be placed could be about anything.
    scope.add(path: "/elsewhere", under: "/p")
    #expect(scope.isEverything)
    #expect(scope.includes(project: "-other", session: "s"))
}

// MARK: - The scanner

@MainActor
@Test func theScannerSendsOnceAndAgainAfterARefusal() async throws {
    let place = try Place()
    defer { try? FileManager.default.removeItem(at: place.root) }
    try write(reply("s", input: 5), to: place.log("s"))
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ImportServer.self]
    let scanner = ClaudeSessionScanner(
        ingestURL: "http://import.test", session: URLSession(configuration: configuration),
        projectsDir: place.projects, cachePath: place.cachePath, isConnected: { true })
    ImportServer.reset(answers: [500, 200])
    scanner.start(apiKey: "k")
    for _ in 0..<200 where ImportServer.asked.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    await scanner.scan()
    await scanner.scan()
    scanner.stop()
    #expect(ImportServer.asked == ["k", "k"])
}

@MainActor
@Test func theDashboardSaysHowFarTheFirstReadIs() {
    #expect(DashboardWords.history(nil) == "Your full history is on the web.")
    #expect(DashboardWords.history(0.434) == "Reading your Claude Code history: 43%. Then it goes to the web.")
}

/// Answers each import with the next status, then 200s, and keeps the keys it was sent.
private final class ImportServer: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [Int] = []
    nonisolated(unsafe) private static var keys: [String] = []

    static var asked: [String] { lock.withLock { keys } }
    static func reset(answers: [Int]) { lock.withLock { self.answers = answers; keys = [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let status = Self.lock.withLock {
            Self.keys.append(request.value(forHTTPHeaderField: "x-api-key") ?? "")
            return Self.answers.isEmpty ? 200 : Self.answers.removeFirst()
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
