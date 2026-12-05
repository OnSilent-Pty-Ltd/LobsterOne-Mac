import Foundation

/// Follows each coding session's turns from the lines its log gains: when a turn opens, when
/// tokens land, when it ends. Claude Code and Codex both write these down, so nothing has to
/// be installed in either tool to know whether an agent is still working.
///
/// One entry per log file. A background agent has a log of its own and so an entry of its own:
/// it can still be working after the turn that started it has ended.
struct AwakeSessionTracker {
    struct Entry: Equatable {
        var tool: AwakeSession.Tool
        var project: String
        var working: Bool
        var doing: String
        /// When the turn opened, or when it ended.
        var since: Date
        var lastToken: Date?
        /// When the log last gained a line of the session's own.
        var lastLine: Date
        var background: Bool
    }

    /// A turn that is open but has written nothing for this long has stalled: an error the tool
    /// gave up on, or a terminal that was closed mid-turn. Long enough that a slow test run or
    /// build is never taken for one.
    static let stallAfter: TimeInterval = 90 * 60
    /// How long a finished session stays in the list.
    static let showFinishedFor: TimeInterval = 2 * 3600

    private(set) var entries: [String: Entry] = [:]

    // MARK: Reading

    /// Takes one line from the log at `path`. Lines that say nothing about a turn are skipped
    /// without being parsed, since most of a log is tool output and some of it is large.
    mutating func read(_ line: Data, path: String, receivedAt: Date) {
        if path.contains("/.codex/") {
            readCodex(line, path: path, receivedAt: receivedAt)
        } else {
            readClaude(line, path: path, receivedAt: receivedAt)
        }
    }

    private mutating func readClaude(_ line: Data, path: String, receivedAt: Date) {
        // Copies of requests sent to the API: they quote the conversation and would read as turns.
        guard !line.has("\"type\":\"api-request") else { return }

        // A tool came back. In a session's own log that means the turn is still going. A background
        // agent's log is different: its last act is a tool call that hands its work back, and
        // nothing is written after that, so there a returned tool is where the agent may have
        // stopped. It counts as working again when its next reply lands.
        if line.has("\"type\":\"user\""), line.has("\"tool_use_id\"") {
            update(path, tool: .claude, at: receivedAt) { entry in
                if entry.background {
                    if entry.working { entry.since = receivedAt }
                    entry.working = false
                    entry.doing = "Between steps"
                } else {
                    if !entry.working { entry.since = receivedAt }
                    entry.working = true
                }
            }
            return
        }

        guard line.has("\"type\":\"user\"") || line.has("\"type\":\"assistant\"") || line.has("\"type\":\"system\""),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return }
        let at = Self.date(object["timestamp"]) ?? receivedAt
        let project = (object["cwd"] as? String).map { ($0 as NSString).lastPathComponent }
        let background = object["isSidechain"] as? Bool == true
        let message = object["message"] as? [String: Any]

        switch type {
        case "user":
            guard object["isMeta"] as? Bool != true, object["isCompactSummary"] as? Bool != true,
                  let text = Self.promptText(message?["content"]) else { return }
            if text.hasPrefix("[Request interrupted") {
                update(path, tool: .claude, at: at, project: project, background: background) { entry in
                    if entry.working { entry.since = at }
                    entry.working = false
                    entry.doing = "Stopped by you"
                }
            } else if !text.hasPrefix("<") {
                // A prompt. Lines that open with a tag are commands typed at the tool (/clear,
                // a shell line): most start no turn, and those that do show up as the
                // assistant's reply.
                update(path, tool: .claude, at: at, project: project, background: background) { entry in
                    entry.working = true
                    entry.since = at
                    entry.doing = "Thinking"
                }
            }
        case "assistant":
            let stop = message?["stop_reason"] as? String
            let tools = (message?["content"] as? [[String: Any]] ?? [])
                .filter { $0["type"] as? String == "tool_use" }
                .compactMap { $0["name"] as? String }
            update(path, tool: .claude, at: at, project: project, background: background) { entry in
                entry.lastToken = at
                // "tool_use", or no reason yet while the reply is still being written: the turn goes on.
                let ended = stop != nil && stop != "tool_use" && stop != "pause_turn"
                if ended {
                    if entry.working { entry.since = at }
                    entry.working = false
                    entry.doing = "Turn ended"
                } else {
                    if !entry.working { entry.since = at }
                    entry.working = true
                    if let tool = tools.last { entry.doing = Self.doing(tool) }
                }
            }
        case "system":
            // Written once the turn's stop hooks have run, unless one of them sent it back to work.
            guard object["subtype"] as? String == "stop_hook_summary",
                  object["preventedContinuation"] as? Bool != true else { return }
            update(path, tool: .claude, at: at, project: project, background: background) { entry in
                if entry.working { entry.since = at }
                entry.working = false
                entry.doing = "Turn ended"
            }
        default:
            return
        }
    }

    private mutating func readCodex(_ line: Data, path: String, receivedAt: Date) {
        if line.has("\"type\":\"response_item\"") {
            // The turn's messages and tool calls: activity, and nothing else worth parsing.
            guard entries[path] != nil else { return }
            update(path, tool: .codex, at: receivedAt) { _ in }
            return
        }
        guard line.has("\"type\":\"event_msg\"") || line.has("\"type\":\"session_meta\""),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        let at = Self.date(object["timestamp"]) ?? receivedAt

        if object["type"] as? String == "session_meta" {
            let project = (payload["cwd"] as? String).map { ($0 as NSString).lastPathComponent }
            update(path, tool: .codex, at: at, project: project) { _ in }
            return
        }
        switch payload["type"] as? String {
        case "task_started", "user_message":
            update(path, tool: .codex, at: at) { entry in
                if !entry.working { entry.since = at }
                entry.working = true
                entry.doing = "Working"
            }
        case "task_complete", "turn_aborted":
            let aborted = payload["type"] as? String == "turn_aborted"
            update(path, tool: .codex, at: at) { entry in
                if entry.working { entry.since = at }
                entry.working = false
                entry.doing = aborted ? "Stopped by you" : "Turn ended"
            }
        case "token_count":
            update(path, tool: .codex, at: at) { entry in entry.lastToken = at }
        default:
            guard entries[path] != nil else { return }
            update(path, tool: .codex, at: at) { _ in }
        }
    }

    private mutating func update(_ path: String, tool: AwakeSession.Tool, at: Date, project: String? = nil, background: Bool = false,
                                 _ change: (inout Entry) -> Void) {
        var entry = entries[path] ?? Entry(tool: tool, project: Self.fallbackProject(path), working: false, doing: "Turn ended",
                                           since: at, lastToken: nil, lastLine: at,
                                           background: path.contains("/subagents/") || (path as NSString).lastPathComponent.hasPrefix("agent-"))
        if let project, !project.isEmpty { entry.project = project }
        if background { entry.background = true }
        entry.lastLine = max(entry.lastLine, at)
        change(&entry)
        entries[path] = entry
    }

    // MARK: Asking

    /// Every session worth showing, as the Awake window lists them.
    func sessions(now: Date, ignored: Set<String> = []) -> [AwakeSession] {
        entries.compactMap { path, entry in
            let stalled = entry.working && now.timeIntervalSince(entry.lastLine) > Self.stallAfter
            if !entry.working, now.timeIntervalSince(entry.since) > Self.showFinishedFor { return nil }
            // A background agent is worth a row only while it is at work.
            if entry.background, !entry.working { return nil }
            if stalled, now.timeIntervalSince(entry.lastLine) > Self.stallAfter + Self.showFinishedFor { return nil }
            let doing = stalled ? "Nothing written for \(Int(Self.stallAfter / 60)) minutes" : entry.doing
            return AwakeSession(id: path, tool: entry.tool, project: entry.project,
                                state: stalled ? .ended : entry.working ? .working : .finished,
                                doing: entry.background ? "Background agent \u{00B7} \(doing)" : doing,
                                since: stalled ? entry.lastLine : entry.since,
                                lastToken: entry.lastToken, ignored: ignored.contains(path))
        }
        .sorted { $0.since > $1.since }
    }

    /// The last moment any session was doing something: a token, or the end of a turn. The quiet
    /// wait before sleep is counted from here.
    func lastActivity(excluding skipped: Set<String> = []) -> Date? {
        entries.filter { !skipped.contains($0.key) }.values.map { max($0.lastToken ?? .distantPast, $0.lastLine) }.max()
    }

    /// Forgets sessions that ended long ago, so the tracker does not grow for as long as the app runs.
    mutating func prune(now: Date) {
        entries = entries.filter { now.timeIntervalSince($0.value.lastLine) < 24 * 3600 }
    }

    // MARK: Pieces

    /// What a prompt says, or nil for a line that carries tool results and not words.
    private static func promptText(_ content: Any?) -> String? {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return nil }
        return blocks.first { $0["type"] as? String == "text" }?["text"] as? String
    }

    private static func doing(_ tool: String) -> String {
        switch tool {
        case "Bash": "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "Editing files"
        case "Read", "Grep", "Glob": "Reading"
        case "Task", "Agent": "Running an agent"
        case "WebSearch", "WebFetch": "Looking something up"
        default: "Working"
        }
    }

    /// Until a line names the folder: the log's own folder, which Claude Code names after the path.
    private static func fallbackProject(_ path: String) -> String {
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return folder.split(separator: "-").last.map(String.init) ?? folder
    }

    private static let stamps: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func date(_ value: Any?) -> Date? {
        (value as? String).flatMap { stamps.date(from: $0) }
    }
}

private extension Data {
    func has(_ text: String) -> Bool { range(of: Data(text.utf8)) != nil }
}
