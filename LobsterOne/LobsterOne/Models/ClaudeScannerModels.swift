import Foundation

// MARK: - Scanner Cache (persisted to disk)

nonisolated struct ClaudeScannerCache: Codable, Sendable {
    /// Bumped when a scan must read every file again to send something new. nil is version 1.
    /// 2: cache writes split by lifetime (1-hour writes cost 2x input, 5-minute 1.25x).
    static let currentVersion = 2
    var version: Int? = ClaudeScannerCache.currentVersion
    /// When this was last written. Nothing reads it, but versions up to 2026.12 refuse a cache without it.
    var lastScanUnixMs: Int64 = 0
    var files: [String: ClaudeFileState] = [:]
    /// Project folders that are another tool's worktrees, to the project name of their repository.
    /// Kept through a rescan: once the checkout is removed, git can no longer say whose it was.
    var worktreeProjects: [String: String]?
}

nonisolated struct ClaudeFileState: Codable, Equatable, Sendable {
    var mtimeUnixMs: Int64 = 0
    var size: Int64 = 0
    var parsedBytes: Int64 = 0
    var sessionId: String?
    var startedAt: String?
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheCreationTokens: Int = 0
    /// The part of cacheCreationTokens written to the 1-hour cache. Optional so older caches decode.
    var cacheCreation1hTokens: Int?
    var firstPrompt: String?
    /// Token count at last upload — used to detect changed sessions
    var lastUploadedTokens: Int = 0
    var tokens: Int { inputTokens + outputTokens }

    // Analytics fields
    var sessionTitle: String?
    var gitBranch: String?
    var primaryModel: String?
    var toolCallCount: Int = 0
    var toolErrorCount: Int = 0
    var filesModifiedCount: Int = 0
    var planModeTurns: Int = 0
    var executionTurns: Int = 0
    var toolCalls: [ToolCallRecord] = []
    var modelUsage: [String: ModelTokenRecord] = [:]
    var filesModified: Set<String> = []
    /// True for a file in which no line carries the file's own session id, so every line is
    /// counted. Otherwise lines under another id are a copied history and are left out.
    var countsEveryLine: Bool?
    /// What started the session, as Claude Code writes it on each line: "cli", "claude-desktop",
    /// "t3-code". nil in files read before this was kept.
    var entrypoint: String?
}

nonisolated struct ToolCallRecord: Codable, Hashable, Sendable {
    var toolName: String
    var isError: Bool = false
    var filePath: String?
    var timestamp: String?
}

nonisolated struct ModelTokenRecord: Codable, Equatable, Sendable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheCreationTokens: Int = 0
    var cacheCreation1hTokens: Int?
    var messageCount: Int = 0
}

// MARK: - Import API Payload

nonisolated struct SessionImportPayload: Encodable {
    let sessions: [SessionImportItem]
}

nonisolated struct SessionImportItem: Encodable, Sendable {
    let session_id: String
    let parent_session_id: String?
    let is_subagent: Bool
    let project_path: String?
    let started_at: String?
    let input_tokens: Int
    let output_tokens: Int
    let cache_read_tokens: Int
    let cache_creation_tokens: Int
    let subagent_count: Int
    let subagent_tokens: Int
    let first_prompt: String?
    // Analytics fields
    let session_title: String?
    let git_branch: String?
    let primary_model: String?
    let tool_call_count: Int
    let tool_error_count: Int
    let files_modified_count: Int
    let plan_mode_turns: Int
    let execution_turns: Int
    let tool_calls: [ToolCallImportItem]?
    let model_usage: [ModelUsageImportItem]?
    /// What started the session ("cli", "t3-code"); left out when the transcript does not say.
    var entrypoint: String? = nil
    /// The part of cache_creation_tokens written to the 1-hour cache, priced at 2x input.
    var cache_creation_1h_tokens: Int = 0
}

nonisolated struct ToolCallImportItem: Encodable, Sendable {
    let tool_name: String
    let is_error: Bool
    let file_path: String?
    let timestamp: String?
}

nonisolated struct ModelUsageImportItem: Encodable, Sendable {
    let model: String
    let input_tokens: Int
    let output_tokens: Int
    let cache_read_tokens: Int
    let cache_creation_tokens: Int
    let message_count: Int
    var cache_creation_1h_tokens: Int = 0
}

// MARK: - JSONL Parser

nonisolated enum ClaudeJSONLParser {
    struct ParsedLine {
        enum Kind {
            case assistantUsage(model: String?, input: Int, output: Int, cacheRead: Int, cacheCreation: Int, cacheCreation1h: Int)
            case toolUse(id: String?, name: String, filePath: String?, timestamp: String?)
            case toolResult(toolUseId: String, isError: Bool)
            case humanPrompt(text: String, timestamp: String?)
            case metadata(sessionId: String?, agentId: String?, timestamp: String?, gitBranch: String?, permissionMode: String?)
            case sessionTitle(title: String)
            case entrypoint(String)
        }
        let kind: Kind
    }

    static func parseLine(_ data: Data) -> [ParsedLine] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        let type = obj["type"] as? String
        let timestamp = obj["timestamp"] as? String
        let sessionId = obj["sessionId"] as? String
        let agentId = obj["agentId"] as? String
        let gitBranch = obj["gitBranch"] as? String
        let permissionMode = obj["permissionMode"] as? String
        let message = obj["message"] as? [String: Any]

        var results: [ParsedLine] = []

        // Session title
        if type == "custom-title", let title = obj["customTitle"] as? String {
            results.append(ParsedLine(kind: .sessionTitle(title: title)))
        }

        // Assistant message — extract model, tokens, and tool_use calls
        if type == "assistant" {
            let model = message?["model"] as? String

            if let usage = message?["usage"] as? [String: Any] {
                results.append(ParsedLine(kind: .assistantUsage(
                    model: model,
                    input: usage["input_tokens"] as? Int ?? 0,
                    output: usage["output_tokens"] as? Int ?? 0,
                    cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0,
                    cacheCreation: usage["cache_creation_input_tokens"] as? Int ?? 0,
                    cacheCreation1h: (usage["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? Int ?? 0
                )))
            }

            // Extract tool_use calls from content
            if let content = message?["content"] as? [[String: Any]] {
                for item in content where item["type"] as? String == "tool_use" {
                    let toolUseId = item["id"] as? String
                    let toolName = item["name"] as? String ?? "unknown"
                    let filePath = extractFilePath(toolName: toolName, input: item["input"] as? [String: Any])
                    results.append(ParsedLine(kind: .toolUse(id: toolUseId, name: toolName, filePath: filePath, timestamp: timestamp)))
                }
            }
        }

        // User message — extract tool results (for error tracking) and human prompts
        if type == "user" {
            let userType = obj["userType"] as? String ?? ""
            let isSidechain = obj["isSidechain"] as? Bool ?? false

            if let content = message?["content"] as? [[String: Any]] {
                for item in content {
                    if item["type"] as? String == "tool_result" {
                        let toolUseId = item["tool_use_id"] as? String ?? ""
                        let isError = item["is_error"] as? Bool ?? false
                        results.append(ParsedLine(kind: .toolResult(toolUseId: toolUseId, isError: isError)))
                    }
                }
            }

            if !isSidechain && userType != "tool" {
                let text = extractTextContent(message?["content"])
                if let text, !text.isEmpty, isHumanPrompt(content: message?["content"]) {
                    results.append(ParsedLine(kind: .humanPrompt(text: text, timestamp: timestamp)))
                }
            }
        }

        if let entrypoint = obj["entrypoint"] as? String, !entrypoint.isEmpty {
            results.append(ParsedLine(kind: .entrypoint(entrypoint)))
        }

        // Metadata from any message type
        if sessionId != nil || agentId != nil || timestamp != nil || gitBranch != nil || permissionMode != nil {
            results.append(ParsedLine(kind: .metadata(
                sessionId: sessionId, agentId: agentId, timestamp: timestamp,
                gitBranch: gitBranch, permissionMode: permissionMode
            )))
        }

        return results
    }

    /// Extract file_path from tool input for file-related tools
    private static func extractFilePath(toolName: String, input: [String: Any]?) -> String? {
        guard let input else { return nil }
        switch toolName {
        case "Read", "Write", "Edit":
            return input["file_path"] as? String
        case "Bash":
            return nil // Bash commands don't target a single file
        case "Glob":
            return input["pattern"] as? String
        case "Grep":
            return input["path"] as? String
        default:
            return nil
        }
    }

    private static func extractTextContent(_ content: Any?) -> String? {
        if let text = content as? String {
            return text.isEmpty ? nil : text
        }
        if let items = content as? [[String: Any]] {
            let parts = items.compactMap { item -> String? in
                guard item["type"] as? String == "text" else { return nil }
                return item["text"] as? String
            }
            let joined = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func isHumanPrompt(content: Any?) -> Bool {
        guard let items = content as? [[String: Any]] else { return true }
        let types = items.compactMap { $0["type"] as? String }
        if !types.isEmpty && types.allSatisfy({ $0 == "tool_result" }) {
            return false
        }
        return true
    }
}
