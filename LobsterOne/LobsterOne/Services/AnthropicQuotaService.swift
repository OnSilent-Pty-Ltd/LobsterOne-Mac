import Combine
import Foundation

/// Orchestrates real quota fetching:
/// 1. Credentials file → Anthropic OAuth API (real utilization %)
/// 2. Keychain via CLI → Anthropic OAuth API
/// 3. Falls through — PollingService uses Robocog P90 estimate
@MainActor
final class AnthropicQuotaService: ObservableObject {
    @Published var state: AnthropicQuotaState = .empty
    /// Claude Code's own login, from the last read. Set on every fetch, so it ticks with the poll.
    @Published private(set) var signInState: ClaudeSignInState = .unknown

    private let credentialService = ClaudeCredentialService()
    private let apiClient = AnthropicAPIClient()

    /// Last source line logged, so the switch between real quota and the ~ estimate
    /// shows once in the log, with its reason, instead of on every poll.
    private var lastSourceNote: String?

    /// Set by a 429: no call goes out before this, however often the poll or Refresh asks.
    private var quietUntil: Date?

    /// A real reading this recent stays on screen through a failed call, so one rate limit
    /// or dropped connection doesn't swap the meters for the ~ estimate.
    static let keepRealReadingFor: TimeInterval = 30 * 60
    /// Wait after a 429 that names no Retry-After.
    static let defaultQuietPeriod: TimeInterval = 5 * 60

    /// True when a failed call should leave `state` as it is rather than fall back to the estimate.
    static func keepsReading(_ state: AnthropicQuotaState, now: Date) -> Bool {
        state.source == .oauthAPI && now.timeIntervalSince(state.lastUpdated) < keepRealReadingFor
    }

    /// What was last reported to `/v1/usage/claude-login`, and when.
    private var lastLoginReport: ClaudeLoginPayload?
    private var lastLoginReportAt: Date?
    /// The endpoint may not be deployed yet; a 404 is logged once per launch, not every hour.
    private var loggedLoginReport404 = false
    nonisolated static let loginReportInterval: TimeInterval = 60 * 60

    private func noteSource(_ note: String) {
        guard note != lastSourceNote else { return }
        lastSourceNote = note
        DebugLog.shared.log(note)
    }

    /// Fetch real quota and optionally sync the snapshot to the Robocog backend.
    func fetch(syncTo lobsterClient: APIClient? = nil, apiKey: String? = nil) async {
        let now = Date()
        if let quietUntil, now < quietUntil {
            if !Self.keepsReading(state, now: now) { state.source = .robocogP90 }
            return
        }
        // Delegates a CLI-side token refresh when the stored token is expired
        // (e.g. overnight with no claude session), so we stay on real quota
        // instead of degrading to the ~P90 estimate.
        let read = await credentialService.readCredentialsRefreshingIfNeeded()
        signInState = credentialService.signInState
        if let client = lobsterClient, let key = apiKey { reportSignIn(signInState, client: client, apiKey: key, now: now) }
        guard let creds = read else {
            state.source = .robocogP90
            noteSource("Quota source: estimate (~), no valid Claude token")
            return
        }

        do {
            let usage = try await apiClient.fetchUsage(accessToken: creds.accessToken)
            state = mapToState(usage, creds: creds)
            noteSource("Quota source: real, from the Anthropic usage API")
            DebugLog.shared.log("Anthropic quota OK: 5h=\(state.fiveHourPct.map { "\(Int($0))%" } ?? "n/a"), 7d=\(state.sevenDayPct.map { "\(Int($0))%" } ?? "n/a")")

            // Sync to backend (fire-and-forget)
            if let client = lobsterClient, let key = apiKey {
                let payload = buildPayload(usage, creds: creds)
                Task {
                    do {
                        try await client.postQuotaSnapshot(payload, apiKey: key)
                        DebugLog.shared.log("Quota snapshot synced to backend")
                    } catch {
                        DebugLog.shared.log("Quota snapshot sync failed: \(error)")
                    }
                }
            }
        } catch {
            let msg = (error as? AnthropicAPIError)?.displayMessage ?? error.localizedDescription
            if case .rateLimited(let retryAfter) = error as? AnthropicAPIError {
                let wait = retryAfter ?? Self.defaultQuietPeriod
                quietUntil = Date().addingTimeInterval(wait)
                DebugLog.shared.log("Anthropic usage API: quiet for \(Int(wait))s after a 429")
            }
            if Self.keepsReading(state, now: Date()) {
                DebugLog.shared.log("Anthropic API failed: \(msg), keeping the last real reading")
            } else {
                DebugLog.shared.log("Anthropic API failed: \(msg), falling back to P90")
                state.source = .robocogP90
                noteSource("Quota source: estimate (~), Anthropic usage API failed: \(msg)")
            }
        }
    }

    /// The person signed in to Claude Code again (or tried): the next read goes to the Keychain.
    func forgetCredentials() {
        credentialService.invalidateCache()
    }

    // MARK: - Claude Code sign-in report

    /// True when the state differs from the last one sent, or an hour has passed since.
    nonisolated static func loginReportDue(_ payload: ClaudeLoginPayload, last: ClaudeLoginPayload?, lastAt: Date?, now: Date) -> Bool {
        guard let last, let lastAt else { return true }
        return payload != last || now.timeIntervalSince(lastAt) >= loginReportInterval
    }

    /// Fire-and-forget. Sends only the state and when the login ends, never a token, and nothing
    /// for `.unknown` (no Claude Code here).
    private func reportSignIn(_ signIn: ClaudeSignInState, client: APIClient, apiKey: String, now: Date) {
        guard let value = signIn.reportValue else { return }
        let payload = ClaudeLoginPayload(state: value, endsAt: signIn.endsAt)
        guard Self.loginReportDue(payload, last: lastLoginReport, lastAt: lastLoginReportAt, now: now) else { return }
        lastLoginReport = payload
        lastLoginReportAt = now
        Task {
            do {
                try await client.postClaudeLogin(payload, apiKey: apiKey)
                DebugLog.shared.log("Claude Code sign-in state sent to backend: \(value)")
            } catch APIError.httpError(statusCode: 404, _) {
                guard !loggedLoginReport404 else { return }
                loggedLoginReport404 = true
                DebugLog.shared.log("Claude Code sign-in report: backend has no /v1/usage/claude-login yet (404); trying hourly")
            } catch {
                DebugLog.shared.log("Claude Code sign-in report failed: \(error)")
            }
        }
    }

    // MARK: - Mapping

    private func mapToState(_ usage: AnthropicUsageResponse, creds: ClaudeOAuthCredentials) -> AnthropicQuotaState {
        var s = AnthropicQuotaState()
        s.source = .oauthAPI
        s.lastUpdated = Date()
        s.subscriptionType = creds.subscriptionType
        s.rateLimitTier = creds.rateLimitTier

        if let w = usage.fiveHour {
            s.fiveHourPct = w.utilization
            if let r = w.resetsAt { s.fiveHourResetsAt = parseDate(r) }
        }
        if let w = usage.sevenDay {
            s.sevenDayPct = w.utilization
            if let r = w.resetsAt { s.sevenDayResetsAt = parseDate(r) }
        }
        if let w = usage.sevenDaySonnet {
            s.sonnetPct = w.utilization
        }
        if let w = usage.sevenDayOpus {
            s.opusPct = w.utilization
        }
        if let extra = usage.extraUsage, extra.isEnabled {
            s.extraUsageEnabled = true
            // Anthropic API returns cents — convert to dollars
            s.usedCredits = extra.usedCredits.map { $0 / 100.0 }
            s.monthlyLimit = extra.monthlyLimit.map { $0 / 100.0 }
        }

        return s
    }

    private func buildPayload(_ usage: AnthropicUsageResponse, creds: ClaudeOAuthCredentials) -> QuotaSnapshotPayload {
        QuotaSnapshotPayload(
            fiveHourPct: usage.fiveHour?.utilization,
            fiveHourResetsAt: usage.fiveHour?.resetsAt,
            sevenDayPct: usage.sevenDay?.utilization,
            sevenDayResetsAt: usage.sevenDay?.resetsAt,
            sonnetPct: usage.sevenDaySonnet?.utilization,
            opusPct: usage.sevenDayOpus?.utilization,
            extraCreditsUsed: usage.extraUsage?.isEnabled == true ? (usage.extraUsage?.usedCredits).map { $0 / 100.0 } : nil,
            monthlyLimit: usage.extraUsage?.isEnabled == true ? (usage.extraUsage?.monthlyLimit).map { $0 / 100.0 } : nil,
            subscriptionType: creds.subscriptionType,
            rateLimitTier: creds.rateLimitTier
        )
    }

    private func parseDate(_ str: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: str) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: str)
    }
}
