import Foundation

/// Where agents work, from the session history, and which of those places iCloud syncs. Code in a
/// synced folder is uploaded on every change an agent makes. Nothing is ever moved: open sessions,
/// editors and worktrees point at these paths, so the person moves a repository when they choose.
nonisolated enum ICloudCheck {
    struct Repository: Identifiable, Equatable, Sendable {
        let path: String
        var id: String { path }
        var name: String { URL(fileURLWithPath: path).lastPathComponent }
        /// "Desktop", "Documents" or "iCloud Drive".
        let place: String
        /// Worktrees agents made inside it.
        let worktrees: Int
    }

    /// The git repositories sessions ran in, with worktrees counted as their repository. Folders
    /// `access` does not let through are left out without being touched.
    static func repositories(sessionFolders: some Sequence<String>, access: DiskAccess, home: String = NSHomeDirectory(),
                             fileManager: FileManager = .default) -> [String] {
        var roots: Set<String> = []
        for folder in sessionFolders where access.mayRead(folder) {
            if let range = folder.range(of: "/\(WorktreeScanner.folder)/") {
                roots.insert(String(folder[..<range.lowerBound]))
                continue
            }
            var url = URL(fileURLWithPath: folder)
            while url.path != "/" && url.path != home {
                if fileManager.fileExists(atPath: url.path + "/.git") {
                    roots.insert(WorktreeScanner.repository(ofWorktree: url.path, fileManager: fileManager) ?? url.path)
                    break
                }
                url.deleteLastPathComponent()
            }
        }
        return roots.filter { fileManager.fileExists(atPath: $0) }.sorted()
    }

    /// The folders iCloud syncs on this Mac: iCloud Drive when it is on, and Desktop and Documents
    /// when "Desktop & Documents Folders" is. Read from Finder's own settings, which System Settings
    /// writes; nothing guarded is opened. (A copy of Desktop inside iCloud Drive is no sign: one stays
    /// behind after the setting is turned off.)
    static func syncedRoots(home: String = NSHomeDirectory(), finder: (String) -> Bool = finderSetting) -> [String] {
        var roots: [String] = []
        if finder("FXICloudDriveEnabled") { roots.append(home + "/Library/Mobile Documents/com~apple~CloudDocs") }
        if finder("FXICloudDriveDesktop") { roots.append(home + "/Desktop") }
        if finder("FXICloudDriveDocuments") { roots.append(home + "/Documents") }
        return roots
    }

    static func finderSetting(_ key: String) -> Bool {
        (CFPreferencesCopyAppValue(key as CFString, "com.apple.finder" as CFString) as? Bool) ?? false
    }

    /// The repositories that sit in a synced folder. Judged from the session history's paths as
    /// text, so nothing guarded is opened: the repository is the first folder inside the synced one.
    static func synced(sessionFolders: some Sequence<String>, roots: [String]) -> [Repository] {
        var found: [String: (place: String, trees: Set<String>)] = [:]
        for folder in sessionFolders {
            guard let root = roots.first(where: { folder.hasPrefix($0 + "/") }) else { continue }
            let rest = folder.dropFirst(root.count + 1)
            guard let first = rest.split(separator: "/").first else { continue }
            let path = root + "/" + first
            var entry = found[path] ?? (place(root), [])
            if let range = folder.range(of: "/\(WorktreeScanner.folder)/") {
                let tree = folder[range.upperBound...].split(separator: "/").first.map(String.init)
                if let tree { entry.trees.insert(tree) }
            }
            found[path] = entry
        }
        return found.map { Repository(path: $0.key, place: $0.value.place, worktrees: $0.value.trees.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func place(_ root: String) -> String {
        switch URL(fileURLWithPath: root).lastPathComponent {
        case "com~apple~CloudDocs": "iCloud Drive"
        case let name: name
        }
    }

    /// What the person can paste into Claude Code to move one.
    static func prompt(for repository: Repository) -> String {
        "Move the repository at \(repository.path) to ~/Code/\(repository.name). Check no session or dev server is using it first, "
            + "then move it, run `git worktree repair` so its worktrees point at the new place, and tell me what else referenced the old path."
    }
}
