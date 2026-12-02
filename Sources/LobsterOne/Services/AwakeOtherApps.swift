import AppKit

/// Other apps whose whole job is keeping a Mac awake. With one of them running, the Mac sleeps
/// only when both it and LobsterOne let go, so the person is told.
enum AwakeOtherApps {
    static let known: Set<String> = [
        "com.if.Amphetamine",
        "info.marcel-dierkes.KeepingYouAwake",
        "com.sindresorhus.Lungo",
    ]

    /// The names of those running now, in alphabetical order.
    @MainActor
    static func running() -> [String] {
        named(NSWorkspace.shared.runningApplications.map { ($0.bundleIdentifier, $0.localizedName) })
    }

    static func named(_ apps: [(bundleID: String?, name: String?)]) -> [String] {
        apps.compactMap { app in
            guard let id = app.bundleID, known.contains(id) else { return nil }
            return app.name ?? id
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
