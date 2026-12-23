import AppKit

/// Editions share LobsterOne's identity and settings, so a Mac can end up with two copies of one
/// app. macOS runs both, and they would do everything twice. The one opened last takes over, then
/// offers to move the other to the Trash.
@MainActor
enum OtherCopies {
    static let keptKey = "otherCopiesKept"

    /// Quits any other copy that is running, before this one starts its work. Debug builds leave
    /// the installed app alone.
    static func quitRunning() {
        #if !DEBUG
        guard let id = Bundle.main.bundleIdentifier else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
        where app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let name = app.bundleURL?.lastPathComponent ?? "?"
            app.terminate()
            wait(for: app, seconds: 3)
            if !app.isTerminated {
                app.forceTerminate()
                wait(for: app, seconds: 1)
            }
            DebugLog.shared.log("Another copy was running (\(name)); \(app.isTerminated ? "it quit" : "it did not quit")")
        }
        #endif
    }

    private static func wait(for app: NSRunningApplication, seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while !app.isTerminated, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// The copies worth offering to remove: in an Applications folder, not this one, and not kept
    /// before. None when this copy isn't in one itself (opened from the disk image or Downloads),
    /// or removing the other would leave the Mac without an installed one.
    nonisolated static func removable(_ copies: [URL], this: URL, kept: [String], home: String = NSHomeDirectory()) -> [URL] {
        func installed(_ url: URL) -> Bool {
            ["/Applications", home + "/Applications"].contains { url.standardizedFileURL.path.hasPrefix($0 + "/") }
        }
        guard installed(this) else { return [] }
        let own = this.standardizedFileURL.path
        return copies.filter { installed($0) && $0.standardizedFileURL.path != own && !kept.contains($0.standardizedFileURL.path) }
    }

    /// Asks about each other copy once. "Keep Both" is remembered.
    static func offerToRemove(defaults: UserDefaults = .standard) {
        #if !DEBUG
        guard let id = Bundle.main.bundleIdentifier else { return }
        // One this account may not remove belongs to someone else on the Mac: not worth asking about.
        let copies = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
            .filter { FileManager.default.isDeletableFile(atPath: $0.path) }
        let kept = defaults.stringArray(forKey: keptKey) ?? []
        for copy in removable(copies, this: Bundle.main.bundleURL, kept: kept) {
            let name = copy.deletingPathExtension().lastPathComponent
            let alert = NSAlert()
            alert.messageText = "You have two copies of LobsterOne"
            alert.informativeText = "\u{201C}\(name)\u{201D} is the same app under another name. Move it to the Trash? Your settings and account stay."
            alert.addButton(withTitle: "Move to Trash")
            alert.addButton(withTitle: "Keep Both")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                do {
                    try FileManager.default.trashItem(at: copy, resultingItemURL: nil)
                    DebugLog.shared.log("Moved the other copy to the Trash: \(name)")
                } catch {
                    DebugLog.shared.log("Could not move the other copy to the Trash: \(error.localizedDescription)")
                }
            } else {
                defaults.set((defaults.stringArray(forKey: keptKey) ?? []) + [copy.standardizedFileURL.path], forKey: keptKey)
            }
        }
        #endif
    }
}
