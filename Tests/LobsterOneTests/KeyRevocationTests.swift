import Testing
import Foundation
@testable import LobsterOne

@Suite struct KeyRevocationTests {
    @Test @MainActor func everyKeyIsRevokedOnceAndAFailureDoesNotStopTheRest() async {
        var asked: [String] = []
        var lines: [String] = []
        await KeyRevocation(
            revoke: { key in
                asked.append(key)
                if key == "rc_own" { throw URLError(.notConnectedToInternet) }
                if key == "rc_codex" { throw APIError.httpError(statusCode: 401, path: "/v1/api-keys/self") }
            },
            log: { lines.append($0) }
        ).revokeAll(["rc_own", "rc_own", "rc_codex", "", "rc_vibe"])
        #expect(asked == ["rc_own", "rc_codex", "rc_vibe"])
        #expect(lines.count == 3)
        #expect(lines.filter { $0.contains("not revoked") }.count == 2)
        #expect(!lines.contains { $0.contains("rc_") })
    }

    @Test @MainActor func aKeyRevokesItselfWithNothingElse() {
        let request = APIClient(baseURL: "https://api.lobsterone.ai", apiKey: "rc_test123").buildRequest(path: "/v1/api-keys/self", method: "DELETE")
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.absoluteString == "https://api.lobsterone.ai/v1/api-keys/self")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "rc_test123")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test @MainActor func theSessionIsRevokedAtTheSignInHost() {
        let request = AuthService.revocationRequest(refreshToken: "RE")
        #expect(request.url?.absoluteString == "https://auth.lobsterone.ai/oauth2/revoke")
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == Data("token=RE&client_id=\(AuthService.clientId)".utf8))
    }
}
