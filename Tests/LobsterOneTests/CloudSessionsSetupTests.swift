import XCTest
@testable import LobsterOne

final class CloudSessionsSetupTests: XCTestCase {
    private func vars(_ block: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: block.split(separator: "\n").map { line -> (String, String) in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return (parts[0], parts[1])
        })
    }

    func testVariablesTurnOnTelemetryAndPointAtIngest() {
        let v = vars(CloudSessionsSetup.environmentVariables(apiKey: "rc_abc"))
        XCTAssertEqual(v["CLAUDE_CODE_ENABLE_TELEMETRY"], "1")
        XCTAssertEqual(v["OTEL_METRICS_EXPORTER"], "otlp")
        XCTAssertEqual(v["OTEL_LOGS_EXPORTER"], "otlp")
        XCTAssertEqual(v["OTEL_EXPORTER_OTLP_PROTOCOL"], "http/json")
        XCTAssertEqual(v["OTEL_EXPORTER_OTLP_ENDPOINT"], Constants.ingestURL)
        XCTAssertEqual(v["OTEL_EXPORTER_OTLP_HEADERS"], "x-api-key=rc_abc")
        XCTAssertNil(v["OTEL_TRACES_EXPORTER"], "nothing reads Claude Code's spans")
    }

    func testRepositoryNameIsOnlySentWhenChosen() {
        XCTAssertNil(vars(CloudSessionsSetup.environmentVariables(apiKey: "rc_abc"))["OTEL_METRICS_INCLUDE_REPOSITORY"])
        let chosen = vars(CloudSessionsSetup.environmentVariables(apiKey: "rc_abc", includeRepository: true))
        XCTAssertEqual(chosen["OTEL_METRICS_INCLUDE_REPOSITORY"], "true")
    }

    func testVariablesArePlainEnvLines() {
        for line in CloudSessionsSetup.environmentVariables(apiKey: "rc_abc", includeRepository: true).split(separator: "\n") {
            XCTAssertFalse(line.contains("#"), "a # would start a comment in .env")
            XCTAssertFalse(line.contains(" "))
        }
    }

    func testIngestHost() {
        XCTAssertEqual(CloudSessionsSetup.ingestHost, "ingest.lobsterone.ai")
    }

    private func instance(_ id: String, label: String?, seen: String? = nil, revoked: String? = nil) throws -> Instance {
        var json: [String: Any] = ["id": id]
        json["label"] = label
        json["last_seen_at"] = seen
        json["revoked_at"] = revoked
        return try JSONDecoder().decode(Instance.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testProgress() throws {
        let mac = try instance("a", label: "LobsterOne Mac App", seen: "2026-12-11T00:00:00Z")
        XCTAssertEqual(CloudSessionsSetup.progress(instances: [mac], rememberedKeyId: nil), .notStarted)

        let fresh = try instance("b", label: "Claude Code cloud")
        XCTAssertEqual(CloudSessionsSetup.progress(instances: [mac, fresh], rememberedKeyId: "b"), .waiting)

        let seen = try instance("b", label: "Claude Code cloud", seen: "2026-12-11T01:00:00Z")
        XCTAssertEqual(CloudSessionsSetup.progress(instances: [mac, seen], rememberedKeyId: nil), .receiving)

        // A newer key that never reported doesn't hide an older one that does.
        let newer = try instance("c", label: "Claude Code cloud")
        XCTAssertEqual(CloudSessionsSetup.progress(instances: [mac, seen, newer], rememberedKeyId: "c"), .receiving)

        let revoked = try instance("b", label: "Claude Code cloud", revoked: "2026-12-11T02:00:00Z")
        XCTAssertEqual(CloudSessionsSetup.progress(instances: [mac, revoked], rememberedKeyId: "b"), .notStarted)
    }
}
