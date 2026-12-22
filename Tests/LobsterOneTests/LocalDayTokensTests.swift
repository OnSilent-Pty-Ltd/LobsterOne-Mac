import Testing
import Foundation
@testable import LobsterOne

private func home(_ files: [String: [String]]) throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("day-tokens-\(UUID().uuidString)")
    for (path, lines) in files {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }
    return home
}

private func claude(_ id: String, _ stamp: String, input: Int, output: Int) -> String {
    #"{"type":"assistant","timestamp":"\#(stamp)","message":{"id":"\#(id)","usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cache_read_input_tokens":90000}}}"#
}

/// Files are written now, so "today" is the real today; the times are set around its midnight.
private func stamp(_ secondsFromMidnight: TimeInterval) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Calendar.current.startOfDay(for: Date()).addingTimeInterval(secondsFromMidnight))
}

@Test func dayTokensCountEachResponseOnceSinceMidnight() throws {
    let folder = try home([
        ".claude/projects/a/one.jsonl": [
            claude("yesterday", stamp(-60), input: 5, output: 5000),
            claude("m1", stamp(1), input: 4, output: 1),
            // The same response's next block, with its final count.
            claude("m1", stamp(2), input: 4, output: 96),
            #"{"type":"user","timestamp":"\#(stamp(3))","message":{"content":"how is my usage?"}}"#,
        ],
        // A forked session carries the response again.
        ".claude/projects/a/fork.jsonl": [claude("m1", stamp(2), input: 4, output: 96)],
        ".codex/sessions/2026/x.jsonl": [
            #"{"timestamp":"\#(stamp(5))","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1000,"cached_input_tokens":900,"output_tokens":50}}}}"#,
        ],
    ])
    #expect(LocalDayTokens.count(home: folder) == 100 + 150)
}

@Test func dayTokensAreZeroWithoutLogs() throws {
    #expect(LocalDayTokens.count(home: try home([:])) == 0)
}

@MainActor
@Test func dayTokensFollowResponsesAsTheyLand() async throws {
    let folder = try home([".claude/projects/a/one.jsonl": [claude("m1", stamp(1), input: 0, output: 100)]])
    var figures: [Int] = []
    let day = LocalDayTokens(home: folder) { figures.append($0) }
    day.add(7)  // Not started: ignored.
    day.start()
    for _ in 0..<100 where figures.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    day.add(40)
    day.stop()
    day.add(9)
    #expect(figures == [100, 140])
}
