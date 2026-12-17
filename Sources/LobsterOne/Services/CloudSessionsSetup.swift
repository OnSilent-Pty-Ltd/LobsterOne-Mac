import Foundation

/// Claude Code cloud sessions (Claude Projects threads, claude.ai/code, the Claude app's cloud
/// sessions) run in Anthropic's cloud, so neither ~/.claude/settings.json nor the session scanner
/// sees them. Claude Code ignores OTEL_* variables in a repository's settings, and Anthropic has no
/// public API for cloud environments, so the person pastes these variables into their cloud
/// environment once and lets it reach our ingest. This holds what the Tools tab hands them.
/// See https://code.claude.com/docs/en/monitoring-usage (telemetry from cloud sessions).
enum CloudSessionsSetup {
    /// The label the cloud key gets, so its instance reads as what it is (the web uses the same).
    static let keyLabel = "Claude Code cloud"

    /// The host the cloud environment has to allow: its default Limited access blocks it.
    static var ingestHost: String { URL(string: Constants.ingestURL)?.host ?? "ingest.lobsterone.ai" }

    /// The variables hold a key, and everyone who can use an environment can read them.
    static let sharedEnvironmentWarning =
        "Anyone who shares the environment can read the key, so use a personal one."

    /// Where the app remembers whether the person wants the repository name sent.
    static let includeRepositoryDefaultsKey = "cloudSessionsIncludeRepository"

    /// Where the person edits their cloud environment: the gear beside it at claude.ai/code.
    static let environmentsURL = URL(string: "https://claude.ai/code")!

    /// Where the app remembers which instance is the cloud one, to tell when its data arrives.
    static let keyIdDefaultsKey = "cloudSessionsKeyId"

    /// The environment's variables in the .env form its dialog takes: what the Mac app writes into
    /// ~/.claude/settings.json, with the cloud key in the header.
    ///
    /// `includeRepository` also sends each session's repository (owner and name), so it can be filed
    /// under a project. It is the person's choice: without it, nothing says what a session was on.
    static func environmentVariables(apiKey: String, includeRepository: Bool = false) -> String {
        ([
            "CLAUDE_CODE_ENABLE_TELEMETRY=1",
            "OTEL_METRICS_EXPORTER=otlp",
            "OTEL_LOGS_EXPORTER=otlp",
            "OTEL_EXPORTER_OTLP_PROTOCOL=http/json",
            "OTEL_EXPORTER_OTLP_ENDPOINT=\(Constants.ingestURL)",
            "OTEL_EXPORTER_OTLP_HEADERS=x-api-key=\(apiKey)",
        ] + (includeRepository ? ["OTEL_METRICS_INCLUDE_REPOSITORY=true"] : [])).joined(separator: "\n")
    }

    /// Where setup stands, from the instances the backend lists.
    enum Progress: Equatable {
        /// No cloud key yet (or it was revoked).
        case notStarted
        /// The key exists but nothing has come in on it.
        case waiting
        /// A cloud session has sent usage.
        case receiving
    }

    /// Receiving when any active cloud key (the one this Mac made, or any with the cloud label) has
    /// reported: people make a second key and paste the first, so watching only the newest misses it.
    static func progress(instances: [Instance], rememberedKeyId: String?) -> Progress {
        let cloud = instances.filter { $0.isActive && ($0.id == rememberedKeyId || $0.label == keyLabel) }
        if cloud.isEmpty { return .notStarted }
        return cloud.contains { $0.lastSeenAt != nil } ? .receiving : .waiting
    }
}
