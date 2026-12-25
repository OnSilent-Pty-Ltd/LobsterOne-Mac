import Foundation

/// Switches off every key this Mac holds, for sign-out: the app's own and each connected tool's.
/// One that fails is logged, never by its value, and does not stop the rest.
struct KeyRevocation {
    /// Asks the backend to switch a key off. Throws what the request threw.
    let revoke: (_ apiKey: String) async throws -> Void
    let log: (String) -> Void

    /// Claude Code usually reports with the app's own key, so each is sent once.
    static func distinct(_ keys: [String]) -> [String] {
        var seen: Set<String> = []
        return keys.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func revokeAll(_ keys: [String]) async {
        let keys = Self.distinct(keys)
        for (index, key) in keys.enumerated() {
            do {
                try await revoke(key)
                log("Sign-out: key \(index + 1) of \(keys.count) revoked")
            } catch {
                log("Sign-out: key \(index + 1) of \(keys.count) not revoked: \(error.localizedDescription)")
            }
        }
    }
}
