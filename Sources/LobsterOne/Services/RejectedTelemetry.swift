import Foundation

/// Takes the telemetry settings out of tools whose key the backend refuses, for when the account
/// is gone (deleted on the web) and nobody signed back in. Claude Code and Codex send telemetry
/// themselves, so settings left behind keep them sending long after LobsterOne is deleted.
struct RejectedTelemetry {
    /// Asks the backend about a key. Throws what the request threw.
    let check: (_ apiKey: String) async throws -> Void
    /// The tools connected now, read from their config files.
    let sources: () -> [ConfigService.ConfiguredSource]
    let remove: (_ sourceType: String) -> Void

    func removeAll() async {
        for source in sources() {
            guard await isRejected(source.apiKey) else { continue }
            // Signing in while the check ran writes a new key: that one stays.
            guard sources().contains(where: { $0.type == source.type && $0.apiKey == source.apiKey }) else { continue }
            remove(source.type)
        }
    }

    /// True only when the backend answered and said no. Offline or a server error says nothing
    /// about the key.
    private func isRejected(_ apiKey: String) async -> Bool {
        do {
            try await check(apiKey)
            return false
        } catch APIError.httpError(let code, _) {
            return code == 401 || code == 403
        } catch {
            return false
        }
    }
}
