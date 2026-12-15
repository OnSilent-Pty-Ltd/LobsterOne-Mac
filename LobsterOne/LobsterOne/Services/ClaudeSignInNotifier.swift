import Foundation
import os
import UserNotifications

/// Warns before Claude Code's login runs out, says when it has, and reminds once the next
/// morning. Each step fires once per login, keyed on when that login ends, and the ledger is
/// persisted so a relaunch doesn't repeat one. Clicking a banner or its Sign in button starts
/// the one-click sign-in, through the delegate `TownInviteNotifier` installs.
@MainActor
final class ClaudeSignInNotifier {
    static let enabledKey = "claudeSignInAlertsEnabled"
    nonisolated static let categoryId = "CLAUDE_SIGNIN"
    nonisolated static let signInActionId = "CLAUDE_SIGNIN_NOW"
    /// One identifier for every step, so a later banner replaces the earlier one.
    nonisolated static let notificationId = "claude-signin"
    /// Posted when the person clicks a banner or its Sign in button.
    nonisolated static let signInRequested = Notification.Name("LobsterOneClaudeSignInRequested")
    private static let ledgerKey = "claudeSignIn.ledger"
    /// After a failed attempt, wait this long before trying the same step again.
    nonisolated static let retryInterval: TimeInterval = 10 * 60
    /// The morning reminder waits for this hour, local time.
    nonisolated static let morningHour = 7

    private static let logger = Logger(subsystem: "com.lobsterone.mac", category: "notifications")

    /// In order: posting one marks the earlier ones as done, so a late launch skips straight on.
    nonisolated enum Stage: String, Codable, CaseIterable, Comparable {
        case dayBefore, twoHours, ended, nextMorning

        static func < (a: Stage, b: Stage) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }

    /// What has been said about one login.
    nonisolated struct Ledger: Codable, Equatable {
        /// When the login ends, in seconds since 1970: a new login is a new episode.
        var episode: Double
        var sent: Set<Stage> = []
        /// When the "signed out" banner went out, for the next-morning reminder.
        var endedNoticeAt: Date?
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    nonisolated static var category: UNNotificationCategory {
        UNNotificationCategory(identifier: categoryId, actions: [
            UNNotificationAction(identifier: signInActionId, title: "Sign in", options: []),
        ], intentIdentifiers: [], options: [])
    }

    /// UNUserNotificationCenter traps when the process has no bundle (e.g. `swift run`).
    private static var canUseNotifications: Bool { Bundle.main.bundleIdentifier != nil }

    private let defaults: UserDefaults
    private var inFlight = false
    private var lastFailure: Date?
    private var lastState: ClaudeSignInState = .unknown

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: Deciding

    /// The step due now, if any. `active` is true when the person is at the Mac (screen awake,
    /// recent input); only the morning reminder waits for it.
    nonisolated static func due(_ state: ClaudeSignInState, ledger: Ledger, now: Date, active: Bool,
                                calendar: Calendar = .current) -> Stage? {
        let stage: Stage
        switch state {
        case .endingSoon(let endsAt):
            stage = endsAt.timeIntervalSince(now) <= 2 * 60 * 60 ? .twoHours : .dayBefore
        case .ended:
            guard ledger.sent.contains(.ended) else { return .ended }
            guard active, let noticed = ledger.endedNoticeAt,
                  calendar.startOfDay(for: now) > calendar.startOfDay(for: noticed),
                  calendar.component(.hour, from: now) >= morningHour else { return nil }
            stage = .nextMorning
        case .ok, .unknown:
            return nil
        }
        // A later step already out covers this one.
        guard !ledger.sent.contains(where: { $0 >= stage }) else { return nil }
        return stage
    }

    /// Title and body for a step.
    nonisolated static func text(_ stage: Stage, endsAt: Date?, now: Date, calendar: Calendar = .current) -> (title: String, body: String) {
        switch stage {
        case .dayBefore:
            let day = endsAt.map { calendar.isDate($0, inSameDayAs: now) } == true ? "today" : "tomorrow"
            let time = endsAt.map { " at \(DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short))" } ?? ""
            return ("Claude Code sign-in ends \(day)",
                    "Your usage limits in LobsterOne will pause\(time) unless you sign in again.")
        case .twoHours:
            let left = endsAt.map { $0.timeIntervalSince(now) } ?? 2 * 60 * 60
            return ("Claude Code sign-in ends in \(roughly(left))",
                    "Sign in again to keep your usage limits in LobsterOne.")
        case .ended:
            return ("Claude Code signed out", "Sign in again to keep your usage limits in LobsterOne.")
        case .nextMorning:
            return ("Claude Code is still signed out", "Your usage limits are paused until you sign in again.")
        }
    }

    /// "2 hours", "1 hour", "40 minutes": a banner doesn't need the minute.
    nonisolated static func roughly(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes >= 90 { return "\(Int((Double(minutes) / 60).rounded())) hours" }
        if minutes >= 45 { return "1 hour" }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    // MARK: Posting

    /// Call with the sign-in state after every poll.
    func evaluate(_ state: ClaudeSignInState, active: Bool, now: Date = Date()) {
        defer { lastState = state }
        guard Self.canUseNotifications else { return }
        if case .ok = state, lastState != state {
            defaults.removeObject(forKey: Self.ledgerKey)
            // Signed in again: an "ends tomorrow" or "signed out" banner left in the list is wrong now.
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationId])
        }
        guard Self.isEnabled, state != .unknown else { return }

        var ledger = loadLedger(for: state)
        guard let stage = Self.due(state, ledger: ledger, now: now, active: active),
              !inFlight, PaceNotifier.shouldRetry(lastFailure: lastFailure, now: now) else { return }
        let text = Self.text(stage, endsAt: state.endsAt, now: now)

        inFlight = true
        Task {
            defer { inFlight = false }
            switch await PaceNotifier.permission() {
            case .allowed:
                break
            case .notAsked:
                guard await PaceNotifier.requestPermission() else { return fail("permission not granted") }
            case .denied:
                return fail("notifications are off for LobsterOne in System Settings")
            case .unavailable:
                return
            }
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.sound = .default
            content.categoryIdentifier = Self.categoryId
            do {
                try await UNUserNotificationCenter.current()
                    .add(UNNotificationRequest(identifier: Self.notificationId, content: content, trigger: nil))
                ledger.sent.formUnion(Stage.allCases.filter { $0 <= stage })
                if stage == .ended { ledger.endedNoticeAt = now }
                saveLedger(ledger)
                lastFailure = nil
                Self.log("Claude sign-in notification posted: \(text.title)")
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    /// True when the response belonged to a sign-in banner; asks the app to start the sign-in.
    nonisolated static func handle(_ response: UNNotificationResponse) -> Bool {
        let content = response.notification.request.content
        guard response.notification.request.identifier == notificationId || content.categoryIdentifier == categoryId
        else { return false }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier || response.actionIdentifier == signInActionId {
            DispatchQueue.main.async { NotificationCenter.default.post(name: signInRequested, object: nil) }
        }
        return true
    }

    private func fail(_ reason: String) {
        lastFailure = Date()
        Self.log("Claude sign-in notification not shown: \(reason)", error: true)
    }

    private static func log(_ message: String, error: Bool = false) {
        if error {
            logger.error("\(message, privacy: .public)")
        } else {
            logger.notice("\(message, privacy: .public)")
        }
        DebugLog.shared.log(message)
    }

    // MARK: Storage

    /// The ledger for this login, started fresh when the login's end differs from the stored one
    /// by more than the few seconds a token refresh may shift it.
    private func loadLedger(for state: ClaudeSignInState) -> Ledger {
        let end = state.endsAt ?? Date(timeIntervalSince1970: 0)
        if let data = defaults.data(forKey: Self.ledgerKey),
           let ledger = try? JSONDecoder().decode(Ledger.self, from: data),
           PaceNotifier.sameWindow(ledger.episode, end) {
            return ledger
        }
        return Ledger(episode: end.timeIntervalSince1970)
    }

    private func saveLedger(_ ledger: Ledger) {
        if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: Self.ledgerKey) }
    }
}
