import AppKit
import Combine
import CoreGraphics

@MainActor
final class PollingService: ObservableObject {
    let activeInterval: TimeInterval = Constants.pollingActiveInterval
    let idleInterval: TimeInterval = Constants.pollingIdleInterval

    @Published var quotaState: QuotaState = .empty
    @Published var authFailed = false
    @Published var unreadNotificationCount: Int = 0
    /// Open town invites from the last count call; nil until a backend that sends them answers.
    @Published var townInvites: [TownInvite]?
    /// Unread direct messages from the same call; stays 0 with a backend that doesn't send them.
    @Published var messagesUnread = 0
    @Published var sevenDayBurn: SevenDayBurn?
    /// Today's figures from the same poll, for the app window's Dashboard.
    @Published var today: DashboardToday?
    /// True from `start` until the first poll has answered, either way, so the popover and the
    /// Dashboard can say they are waiting instead of showing no figures as if there were none.
    @Published private(set) var awaitingFirstAnswer = false
    private var hasAnswered = false

    /// Called at the start of each poll cycle so other services can piggyback.
    var onPollCycleStarted: (() -> Void)?

    private var timer: Timer?
    private let apiClient: APIClient
    private let activityMonitor: ActivityMonitor
    private let clientPolicy: ClientPolicyService
    private var sleepCancellable: AnyCancellable?
    private let screensaver = ScreensaverWatch()
    private var tokenRate = TokenRate()
    /// Overridable so tests need no real screensaver.
    var isScreensaverShowing: (() -> Bool)?

    init(
        apiClient: APIClient = APIClient(),
        activityMonitor: ActivityMonitor = ActivityMonitor(),
        clientPolicy: ClientPolicyService? = nil
    ) {
        self.apiClient = apiClient
        self.activityMonitor = activityMonitor
        self.clientPolicy = clientPolicy ?? ClientPolicyService()
    }

    func currentInterval(secondsSinceLastInput: TimeInterval) -> TimeInterval {
        if clientPolicy.current.level == .block {
            return Constants.pollingBlockedInterval
        }
        // A screensaver means the user is idle, which would otherwise mean the slowest cadence
        // exactly when the figures are on display.
        if isScreensaverShowing?() ?? screensaver.isShowing {
            return Constants.pollingScreensaverInterval
        }
        return secondsSinceLastInput >= activityMonitor.idleThreshold ? idleInterval : activeInterval
    }

    func start(apiKey: String) {
        apiClient.setAPIKey(apiKey)
        if !hasAnswered { awaitingFirstAnswer = true }
        sleepCancellable = activityMonitor.$isSleeping
            .dropFirst()
            .sink { [weak self] sleeping in
            guard let self else { return }
            Task { @MainActor in
                if sleeping {
                    self.timer?.invalidate()
                } else {
                    await self.fetchAndScheduleNext()
                }
            }
        }
        screensaver.onStart = { [weak self] in self?.refreshNow() }
        screensaver.start()
        Task { await fetchAndScheduleNext() }
    }

    func stop() {
        awaitingFirstAnswer = false
        screensaver.stop()
        timer?.invalidate()
        timer = nil
        sleepCancellable?.cancel()
        sleepCancellable = nil
    }

    func refreshNow() {
        timer?.invalidate()
        timer = nil
        DebugLog.shared.log("Manual refresh triggered")
        Task { await fetchAndScheduleNext() }
    }

    private func fetchAndScheduleNext() async {
        onPollCycleStarted?()
        await fetchQuota()
        hasAnswered = true
        if awaitingFirstAnswer { awaitingFirstAnswer = false }
        await fetchNotificationCount()
        scheduleNext()
    }

    /// Just the count call, for when a push says something changed. Skips the quota calls.
    func refreshNotificationCount() {
        Task { await fetchNotificationCount() }
    }

    /// Called whenever the backend says no messages are unread, by poll or by push, so any
    /// message banners still showing can go. Every such answer calls it, not only a change to
    /// zero, so banners left from before a launch or a dropped `dm_read` push go too.
    var onNoUnreadMessages: (() -> Void)?

    /// The total a `dm_read` or `dm_count` push carried, shown at once; the count call that
    /// follows it has the last word.
    func applyPushedMessagesUnread(_ count: Int) {
        setMessagesUnread(count)
    }

    /// Called whenever the backend says nothing on the bell is unread, by poll or by push, so
    /// reaction banners still showing can go. Like `onNoUnreadMessages`, on every such answer.
    var onNoUnreadNotifications: (() -> Void)?

    /// The bell total a `reaction` or `bell` push carried, shown at once; the count call that
    /// follows it has the last word.
    func applyPushedNotificationsUnread(_ count: Int) {
        guard Self.bellAnswerUsable(count, markReadOverlapped: markReadsInFlight > 0) else { return }
        setNotificationsUnread(count)
    }

    /// Mark-read calls started, and those not yet answered. A count fetched or pushed while one
    /// is on its way may predate it, so a total above zero from then is dropped; the `bell` push
    /// the backend sends once it has marked them, or the next poll, has the true figure.
    private var markReadsStarted = 0
    private var markReadsInFlight = 0

    nonisolated static func bellAnswerUsable(_ count: Int, markReadOverlapped: Bool) -> Bool {
        count == 0 || !markReadOverlapped
    }

    /// Popover opens refresh the count, but no more than once per `popoverRefreshInterval`.
    nonisolated static let popoverRefreshInterval: TimeInterval = 15
    private var lastPopoverRefresh: Date?

    nonisolated static func popoverRefreshDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= popoverRefreshInterval || now < last
    }

    /// The popover opened. The bell badge it just cleared stays cleared: `BellBadge` only shows
    /// a total higher than the one seen on opening.
    func popoverOpened(now: Date = Date()) {
        guard Self.popoverRefreshDue(last: lastPopoverRefresh, now: now) else { return }
        lastPopoverRefresh = now
        Task { await fetchNotificationCount() }
    }

    private func setNotificationsUnread(_ count: Int) {
        let count = max(0, count)
        if count != unreadNotificationCount { unreadNotificationCount = count }
        if count == 0 { onNoUnreadNotifications?() }
    }

    private func setMessagesUnread(_ count: Int) {
        let count = max(0, count)
        if count != messagesUnread { messagesUnread = count }
        if count == 0 { onNoUnreadMessages?() }
    }

    private func fetchNotificationCount() async {
        let markReadWasInFlight = markReadsInFlight > 0
        let markReadsBefore = markReadsStarted
        do {
            let response = try await apiClient.fetchNotificationCount()
            let overlapped = markReadWasInFlight || markReadsStarted != markReadsBefore || markReadsInFlight > 0
            if Self.bellAnswerUsable(response.unread, markReadOverlapped: overlapped) {
                setNotificationsUnread(response.unread)
            }
            if let invites = response.townInvites { townInvites = invites }
            if let messages = response.messagesUnread { setMessagesUnread(messages) }
        } catch {
            DebugLog.shared.log("Notification count fetch failed: \(error)")
        }
    }

    func markAllNotificationsRead() {
        setNotificationsUnread(0)
        markReadsStarted += 1
        markReadsInFlight += 1
        Task {
            defer { markReadsInFlight -= 1 }
            do {
                try await apiClient.markAllNotificationsRead()
            } catch {
                DebugLog.shared.log("Mark all notifications read failed: \(error)")
            }
        }
    }

    /// Whether the combined /status endpoint is available (assume yes until proven otherwise)
    private var useStatusEndpoint = true

    private func fetchQuota() async {
        DebugLog.shared.log("Poll starting")

        // Try combined endpoint first (single request instead of two)
        if useStatusEndpoint {
            do {
                let status = try await apiClient.fetchStatus()
                clientPolicy.update(status.clientPolicy)
                let realtime = status.realtime
                let quota = status.quota
                DebugLog.shared.log("Poll OK (status): \(realtime.tokens.total) tokens, \(quota.percentUsed)%")
                sevenDayBurn = realtime.seven_day.map { SevenDayBurn.from($0) }
                today = DashboardToday.from(realtime)
                quotaState = QuotaState(
                    usedTokens: realtime.tokens.total,
                    usedRequests: quota.usedRequests,
                    limitRequests: quota.limitRequests,
                    planTier: quota.planTier,
                    percentUsed: quota.percentUsed,
                    lastUpdated: Date(),
                    isOffline: false,
                    offlineReason: "",
                    hasQuota: true,
                    isRealQuota: false,
                    anthropicState: nil,
                    tokensPerMinute: tokenRate.record(tokens: realtime.tokens.total)
                )
                return
            } catch let error as APIError {
                if case .httpError(let code, _) = error, code == 404 {
                    // Backend doesn't have /status yet — fall back to two-call pattern
                    DebugLog.shared.log("Status endpoint returned 404, falling back to separate calls")
                    useStatusEndpoint = false
                } else if case .httpError(let code, _) = error, code == 403 {
                    DebugLog.shared.log("Poll failed: API key rejected (403). Triggering re-authentication.")
                    authFailed = true
                    stop()
                    return
                } else {
                    // Other error — fall through to legacy path for partial-success handling
                    DebugLog.shared.log("Status endpoint failed: \(error.displayMessage), falling back to separate calls")
                }
            } catch {
                DebugLog.shared.log("Status endpoint failed: \(error.localizedDescription), falling back to separate calls")
            }
        }

        // Fallback: fetch realtime and quota independently
        var realtime: RealtimeResponse?
        var realtimeError: Error?
        var quota: QuotaResponse?
        var quotaError: Error?

        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                do {
                    realtime = try await self.apiClient.fetchRealtime()
                } catch {
                    realtimeError = error
                }
            }
            group.addTask { @MainActor in
                do {
                    quota = try await self.apiClient.fetchQuota()
                } catch {
                    quotaError = error
                }
            }
        }

        if let realtime, let quota {
            // Both succeeded — full display
            DebugLog.shared.log("Poll OK: \(realtime.tokens.total) tokens, \(quota.percentUsed)%")
            sevenDayBurn = realtime.seven_day.map { SevenDayBurn.from($0) }
            today = DashboardToday.from(realtime)
            quotaState = QuotaState(
                usedTokens: realtime.tokens.total,
                usedRequests: quota.usedRequests,
                limitRequests: quota.limitRequests,
                planTier: quota.planTier,
                percentUsed: quota.percentUsed,
                lastUpdated: Date(),
                isOffline: false,
                offlineReason: "",
                hasQuota: true,
                isRealQuota: false,
                anthropicState: nil,
                tokensPerMinute: tokenRate.record(tokens: realtime.tokens.total)
            )
        } else if let realtime {
            // Only realtime succeeded — show tokens, keep stale quota
            let reason = (quotaError as? APIError)?.displayMessage ?? quotaError?.localizedDescription ?? "Unknown"
            DebugLog.shared.log("Poll partial: realtime OK, quota failed (\(reason))")
            sevenDayBurn = realtime.seven_day.map { SevenDayBurn.from($0) }
            today = DashboardToday.from(realtime)
            quotaState = QuotaState(
                usedTokens: realtime.tokens.total,
                usedRequests: quotaState.usedRequests,
                limitRequests: quotaState.limitRequests,
                planTier: quotaState.planTier,
                percentUsed: quotaState.percentUsed,
                lastUpdated: Date(),
                isOffline: false,
                offlineReason: reason,
                hasQuota: false,
                isRealQuota: false,
                anthropicState: nil,
                tokensPerMinute: tokenRate.record(tokens: realtime.tokens.total)
            )
        } else {
            // Both failed — check if auth issue (403)
            let isForbidden = [realtimeError, quotaError].contains { error in
                if case .httpError(let code, _) = error as? APIError, code == 403 { return true }
                return false
            }
            if isForbidden {
                DebugLog.shared.log("Poll failed: API key rejected (403). Triggering re-authentication.")
                authFailed = true
                stop()
                return
            }

            let reason = (realtimeError as? APIError)?.displayMessage ?? realtimeError?.localizedDescription ?? "Unknown"
            DebugLog.shared.log("Poll failed: \(reason)")
            quotaState.isOffline = true
            quotaState.offlineReason = reason
            quotaState.lastUpdated = Date()
        }
    }

    private func scheduleNext() {
        timer?.invalidate()
        guard !activityMonitor.isSleeping else { return }

        let idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let interval = currentInterval(secondsSinceLastInput: idleSeconds)

        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in await self.fetchAndScheduleNext() }
        }
    }
}
