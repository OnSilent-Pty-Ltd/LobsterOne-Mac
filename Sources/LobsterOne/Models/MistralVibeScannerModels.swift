import Foundation

/// Parsed cumulative stats for one Vibe session (from meta.json).
struct VibeSessionStats: Equatable {
    let sessionId: String
    let parentSessionId: String?
    let model: String
    let gitBranch: String?
    let promptTokens: Int
    let completionTokens: Int
    /// Part of `promptTokens` read from the provider's cache (Unified only; 0 before 3.0).
    var cachedTokens: Int = 0
    let cost: Double
}

/// Parses a Vibe session `meta.json` blob. Uses JSONSerialization (house style,
/// matching CodexJSONLParser) rather than Codable to read nested best-effort fields.
///
/// Two formats:
/// - Unified (Vibe 3.x, `<save_dir>/unified/<id>/meta.json`): cumulative tokens in
///   `token_usage.input_tokens` / `output_tokens`, model in `config.model_name`. No cost is saved.
///   `input_tokens` includes `cached_input_tokens`, the prompt tokens read from the provider's cache.
/// - Legacy (before 3.0, `<save_dir>/session_*/meta.json`): `stats.session_prompt_tokens`,
///   `session_completion_tokens` and `session_cost`.
/// A Unified session not yet measured has no `token_usage`: it reads as zero tokens.
enum VibeMetaParser {
    static func parse(_ data: Data) -> VibeSessionStats? {
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let sessionId = obj["session_id"] as? String, !sessionId.isEmpty
        else { return nil }

        let promptTokens: Int
        let completionTokens: Int
        var cachedTokens = 0
        let cost: Double
        if let stats = obj["stats"] as? [String: Any] {
            promptTokens = int(stats["session_prompt_tokens"])
            completionTokens = int(stats["session_completion_tokens"])
            cost = (stats["session_cost"] as? NSNumber)?.doubleValue ?? 0
        } else {
            let usage = obj["token_usage"] as? [String: Any] ?? [:]
            promptTokens = int(usage["input_tokens"])
            completionTokens = int(usage["output_tokens"])
            cachedTokens = int(usage["cached_input_tokens"])
            cost = 0
        }

        return VibeSessionStats(
            sessionId: sessionId,
            parentSessionId: obj["parent_session_id"] as? String,
            model: extractModel(obj),
            gitBranch: obj["git_branch"] as? String,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            cachedTokens: cachedTokens,
            cost: cost
        )
    }

    private static func int(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? 0
    }

    /// Best-effort model name: config.model_name → config.model → config.active_model
    /// → agent_profile.overrides.model → "".
    private static func extractModel(_ obj: [String: Any]) -> String {
        let config = obj["config"] as? [String: Any]
        for key in ["model_name", "model", "active_model"] {
            if let m = config?[key] as? String, !m.isEmpty { return m }
        }
        if let overrides = (obj["agent_profile"] as? [String: Any])?["overrides"] as? [String: Any],
           let m = overrides["model"] as? String, !m.isEmpty {
            return m
        }
        return ""
    }
}

/// Derives lines-of-code added/removed from Vibe `messages.jsonl` edit tool calls.
enum VibeMessageParser {
    /// Counts logical lines, treating a single trailing newline as not adding a line.
    static func countLines(_ s: String) -> Int {
        if s.isEmpty { return 0 }
        var n = 0
        for ch in s where ch == "\n" { n += 1 }
        if !s.hasSuffix("\n") { n += 1 }
        return n
    }

    /// Parse a chunk of messages.jsonl (one or more whole lines) and total LoC.
    static func parseEdits(_ data: Data) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for lineData in data.split(separator: UInt8(ascii: "\n")) {
            guard
                let obj = try? JSONSerialization.jsonObject(with: Data(lineData)) as? [String: Any],
                obj["role"] as? String == "assistant",
                let toolCalls = obj["tool_calls"] as? [[String: Any]]
            else { continue }

            for tc in toolCalls {
                guard
                    let fn = tc["function"] as? [String: Any],
                    let name = fn["name"] as? String,
                    let argsString = fn["arguments"] as? String,
                    let argsData = argsString.data(using: .utf8),
                    let args = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any]
                else { continue }

                let lines = editLines(toolName: name, args: args)
                added += lines.added
                removed += lines.removed
            }
        }
        return (added, removed)
    }

    /// Lines one `write_file` or `edit` call adds and removes; zero for any other tool.
    static func editLines(toolName: String, args: [String: Any]) -> (added: Int, removed: Int) {
        switch toolName {
        case "write_file":
            return (countLines(args["content"] as? String ?? ""), 0)
        case "edit":
            return (countLines(args["new_string"] as? String ?? ""),
                    countLines(args["old_string"] as? String ?? ""))
        default:
            return (0, 0)
        }
    }
}

/// Lines of code from a Vibe 3.x (Unified) session folder, which has no `messages.jsonl`.
///
/// The model history lives in the session store: `CURRENT` names the live generation,
/// `generations/<gen>/manifest.json` lists the checkpoint's chunks, and each `chunks/<sha>.json`
/// is a JSON array of history items. Vibe rewrites the history into new chunks at every
/// checkpoint (a resumed session's chunk holds its earlier turns again) and deletes old ones, so
/// calls are counted once each by `turn_id/call_id`, and only once their tool result is a success.
enum VibeUnifiedHistoryParser {
    struct Result: Equatable {
        var generation: String
        var added = 0
        var removed = 0
        /// Keys of the edit calls this read counted, to add to the folder's counted set.
        var newlyCounted: [String] = []
    }

    /// The live generation named by `CURRENT`, or nil when the folder is not a Unified store.
    static func currentGeneration(folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("CURRENT")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let generation = obj["generation"] as? String, !generation.isEmpty,
              !generation.contains("/")
        else { return nil }
        return generation
    }

    /// Reads the checkpoint history of `generation`. Nil when a file is missing or unreadable
    /// (Vibe may be mid-checkpoint): the caller retries on the next scan.
    static func read(folder: URL, generation: String, alreadyCounted: Set<String>) -> Result? {
        let manifestURL = folder.appendingPathComponent("generations/\(generation)/manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let checkpoint = manifest["checkpoint"] as? [String: Any],
              let chunkIds = checkpoint["chunks"] as? [String]
        else { return nil }

        var items: [[String: Any]] = []
        for id in chunkIds {
            guard !id.contains("/"),
                  let chunkData = try? Data(contentsOf: folder.appendingPathComponent("chunks/\(id).json")),
                  let chunk = try? JSONSerialization.jsonObject(with: chunkData) as? [Any]
            else { return nil }
            items.append(contentsOf: chunk.compactMap { $0 as? [String: Any] })
        }
        return count(items: items, generation: generation, alreadyCounted: alreadyCounted)
    }

    static func count(items: [[String: Any]], generation: String, alreadyCounted: Set<String>) -> Result {
        // Tool results first, so a call counts only once it succeeded.
        var succeeded = Set<String>()
        for item in items {
            guard let message = item["message"] as? [String: Any],
                  message["role"] as? String == "tool",
                  message["outcome"] as? String == "success",
                  let callId = message["tool_call_id"] as? String
            else { continue }
            succeeded.insert(key(turnId: item["turn_id"] as? String, callId: callId))
        }

        var result = Result(generation: generation)
        var seen = alreadyCounted
        for item in items {
            guard item["source"] as? String == "history",
                  let message = item["message"] as? [String: Any],
                  message["role"] as? String == "assistant",
                  let parts = message["content"] as? [[String: Any]]
            else { continue }
            for part in parts where part["type"] as? String == "tool_call" {
                guard let name = part["name"] as? String, name == "write_file" || name == "edit",
                      let callId = part["id"] as? String
                else { continue }
                let callKey = key(turnId: item["turn_id"] as? String, callId: callId)
                guard succeeded.contains(callKey), !seen.contains(callKey),
                      let args = arguments(part["arguments"])
                else { continue }
                let lines = VibeMessageParser.editLines(toolName: name, args: args)
                result.added += lines.added
                result.removed += lines.removed
                result.newlyCounted.append(callKey)
                seen.insert(callKey)
            }
        }
        return result
    }

    private static func key(turnId: String?, callId: String) -> String {
        "\(turnId ?? "")/\(callId)"
    }

    /// `arguments` is `{"type":"json","value":{...},"raw":"..."}`; fall back to parsing `raw`.
    private static func arguments(_ value: Any?) -> [String: Any]? {
        guard let wrapper = value as? [String: Any] else { return nil }
        if let parsed = wrapper["value"] as? [String: Any] { return parsed }
        guard let raw = wrapper["raw"] as? String, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// One scan's already-deltaed metrics for a single Vibe session.
struct VibeMetricDelta: Equatable {
    let sessionId: String
    let model: String
    let timestamp: String   // ISO-8601; used for timeUnixNano
    let inputTokens: Int
    let outputTokens: Int
    let cost: Double
    let locAdded: Int
    let locRemoved: Int
    let isNewSession: Bool
    /// Prompt tokens read from cache, already taken out of `inputTokens`.
    var cacheReadTokens: Int = 0
}

/// Builds an OTLP/JSON metrics payload. All datapoints are DELTA temporality (1)
/// because the scanner already computed deltas; the backend SUMs them (deltaMetrics).
enum VibeOTelPayloadBuilder {
    static func buildMetricsPayload(deltas: [VibeMetricDelta]) -> [String: Any] {
        var resourceMetrics: [[String: Any]] = []

        for d in deltas {
            let nanos = isoToNanos(d.timestamp)
            var metrics: [[String: Any]] = []

            var tokenPoints: [[String: Any]] = []
            if d.inputTokens != 0 { tokenPoints.append(intPoint("input", d.inputTokens, model: d.model, nanos: nanos)) }
            if d.cacheReadTokens != 0 { tokenPoints.append(intPoint("cacheRead", d.cacheReadTokens, model: d.model, nanos: nanos)) }
            if d.outputTokens != 0 { tokenPoints.append(intPoint("output", d.outputTokens, model: d.model, nanos: nanos)) }
            if !tokenPoints.isEmpty {
                metrics.append(sumMetric(name: "mistral_vibe.token.usage", points: tokenPoints))
            }

            if d.cost != 0 {
                metrics.append(sumMetric(
                    name: "mistral_vibe.cost.usage",
                    points: [doublePoint("usd", d.cost, model: d.model, nanos: nanos)]))
            }

            var locPoints: [[String: Any]] = []
            if d.locAdded != 0 { locPoints.append(intPoint("added", d.locAdded, model: d.model, nanos: nanos)) }
            if d.locRemoved != 0 { locPoints.append(intPoint("removed", d.locRemoved, model: d.model, nanos: nanos)) }
            if !locPoints.isEmpty {
                metrics.append(sumMetric(name: "mistral_vibe.lines_of_code.count", points: locPoints))
            }

            if d.isNewSession {
                metrics.append(sumMetric(
                    name: "mistral_vibe.session.count",
                    points: [intPoint("count", 1, model: d.model, nanos: nanos)]))
            }

            guard !metrics.isEmpty else { continue }

            resourceMetrics.append([
                "resource": [
                    "attributes": [
                        otelAttr("service.name", "mistral-vibe"),
                        otelAttr("session.id", d.sessionId),
                    ],
                ],
                "scopeMetrics": [[
                    "scope": ["name": "lobsterone.mac"],
                    "metrics": metrics,
                ]],
            ])
        }

        return ["resourceMetrics": resourceMetrics]
    }

    private static func sumMetric(name: String, points: [[String: Any]]) -> [String: Any] {
        [
            "name": name,
            "sum": [
                "aggregationTemporality": 1,
                "isMonotonic": true,
                "dataPoints": points,
            ],
        ]
    }

    private static func intPoint(_ type: String, _ value: Int, model: String, nanos: String) -> [String: Any] {
        [
            "attributes": [otelAttr("type", type), otelAttr("model", model)],
            "timeUnixNano": nanos,
            "asInt": String(value),
        ]
    }

    private static func doublePoint(_ type: String, _ value: Double, model: String, nanos: String) -> [String: Any] {
        [
            "attributes": [otelAttr("type", type), otelAttr("model", model)],
            "timeUnixNano": nanos,
            "asDouble": value,
        ]
    }

    private static func otelAttr(_ key: String, _ value: String) -> [String: Any] {
        ["key": key, "value": ["stringValue": value]]
    }

    private static let isoFormatterFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func isoToNanos(_ iso: String) -> String {
        if let date = isoFormatterFractional.date(from: iso) {
            return String(Int64(date.timeIntervalSince1970 * 1_000_000_000))
        }
        if let date = isoFormatterBasic.date(from: iso) {
            return String(Int64(date.timeIntervalSince1970 * 1_000_000_000))
        }
        return "0"
    }
}
