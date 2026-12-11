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

    /// Where the person edits their cloud environment: the gear beside it at claude.ai/code.
    static let environmentsURL = URL(string: "https://claude.ai/code")!

    /// Where the app remembers which instance is the cloud one, to tell when its data arrives.
    static let keyIdDefaultsKey = "cloudSessionsKeyId"

    /// The environment's variables in the .env form its dialog takes: what the Mac app writes into
    /// ~/.claude/settings.json, with the cloud key in the header.
    static func environmentVariables(apiKey: String) -> String {
        [
            "CLAUDE_CODE_ENABLE_TELEMETRY=1",
            "OTEL_METRICS_EXPORTER=otlp",
            "OTEL_LOGS_EXPORTER=otlp",
            "OTEL_TRACES_EXPORTER=otlp",
            "OTEL_EXPORTER_OTLP_PROTOCOL=http/json",
            "OTEL_EXPORTER_OTLP_ENDPOINT=\(Constants.ingestURL)",
            "OTEL_EXPORTER_OTLP_HEADERS=x-api-key=\(apiKey)",
        ].joined(separator: "\n")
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

    /// The cloud instance is the one this Mac made, or else any active key with the cloud label.
    static func progress(instances: [Instance], rememberedKeyId: String?) -> Progress {
        let active = instances.filter(\.isActive)
        let cloud = active.first { $0.id == rememberedKeyId } ?? active.first { $0.label == keyLabel }
        guard let cloud else { return .notStarted }
        return cloud.lastSeenAt == nil ? .waiting : .receiving
    }
}
