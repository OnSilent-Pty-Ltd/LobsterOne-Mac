import Foundation
import os
import UserNotifications

/// When to say that leftovers have piled up: once each time what is safe to clear passes the
/// threshold, and not again until it has dropped back under.
nonisolated enum DiskAlert {
    static let enabledKey = "diskAlertEnabled"
    static let notifiedKey = "diskAlertNotified"
    static let threshold = 10_000_000_000

    /// Whether to notify now, and what to remember for next time.
    static func decide(safeBytes: Int, enabled: Bool, notified: Bool) -> (notify: Bool, notified: Bool) {
        guard safeBytes >= threshold else { return (false, false) }
        return (enabled && !notified, notified || enabled)
    }
}

/// Posts the disk alert, through the same notification centre and permission as the pace alerts.
/// Clicking it opens the popover, through the delegate `TownInviteNotifier` installs.
@MainActor
enum DiskAlertNotifier {
    private static let logger = Logger(subsystem: "com.lobsterone.mac", category: "notifications")

    /// UNUserNotificationCenter traps when the process has no bundle (e.g. `swift run`).
    private static var canUseNotifications: Bool { Bundle.main.bundleIdentifier != nil }

    /// Asked when the switch is turned on, so the prompt comes while the person is looking.
    static func requestPermission() {
        guard canUseNotifications else { return }
        Task {
            if await PaceNotifier.permission() == .notAsked { await PaceNotifier.requestPermission() }
        }
    }

    /// Looks at the latest totals and posts at most one alert per pile-up.
    static func check(safeBytes: Int, defaults: UserDefaults = .standard) {
        let decision = DiskAlert.decide(safeBytes: safeBytes, enabled: defaults.bool(forKey: DiskAlert.enabledKey),
                                        notified: defaults.bool(forKey: DiskAlert.notifiedKey))
        defaults.set(decision.notified, forKey: DiskAlert.notifiedKey)
        guard decision.notify, canUseNotifications else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(safeBytes), countStyle: .file)
        Task {
            guard await PaceNotifier.permission() == .allowed else {
                return log("Disk alert not shown: notifications are not allowed for LobsterOne")
            }
            let content = UNMutableNotificationContent()
            content.title = "\(size) of agent leftovers"
            content.body = "Merged worktrees, old builds and scratch files are safe to clear. Open Disk from the menu bar."
            content.sound = .default
            do {
                try await UNUserNotificationCenter.current()
                    .add(UNNotificationRequest(identifier: "disk-leftovers", content: content, trigger: nil))
                log("Disk alert posted: \(size) safe to clear")
            } catch {
                log("Disk alert not shown: \(error.localizedDescription)")
            }
        }
    }

    private static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        DebugLog.shared.log(message)
    }
}
