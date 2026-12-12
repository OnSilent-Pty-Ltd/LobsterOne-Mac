import AppKit
import Foundation

/// The folders agents churn through, and how much of them Spotlight indexes. macOS re-indexes every
/// file an agent writes; where nobody searches, that is CPU and battery for nothing. Most of it is
/// in `node_modules` and build output inside each repository.
///
/// macOS keeps the only list Spotlight obeys (System Settings, Spotlight, Search Privacy) where no
/// app can write without root, and the old `.metadata_never_index` marker is ignored on current
/// macOS. So the app finds the folders, opens Search Privacy with the folder shown in Finder to drag
/// in, and counts again to confirm: Spotlight drops a folder's entries once it is on the list.
/// Spotlight itself is never turned off for the whole Mac.
nonisolated enum SpotlightGuard {
    /// What Spotlight runs as.
    static let processes: Set<String> = ["mds", "mds_stores", "mdworker", "mdworker_shared", "mdsync", "corespotlightd"]
    /// System Settings, Spotlight.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Spotlight-Settings.extension")!

    struct Folder: Identifiable, Equatable, Sendable {
        enum Kind: String, Sendable { case code, worktrees, packages, xcode, claude, codex, claudeApp }

        let kind: Kind
        /// Where it is; one entry can stand for several folders, like npm's and pnpm's stores.
        let paths: [String]
        var id: String { paths.joined(separator: "|") }
        let title: String
        /// A short line of what it is.
        let detail: String
        /// Items Spotlight holds for it, once counted. 0 means it is left out, or was never indexed.
        var indexed: Int?

        var symbol: String {
            switch kind {
            case .code: "folder"
            case .worktrees: "arrow.triangle.branch"
            case .packages: "shippingbox"
            case .xcode: "hammer"
            case .claude, .claudeApp: "sparkle"
            case .codex: "circle.dashed"
            }
        }

        /// Counted, and nothing of it is in the index.
        var isClear: Bool { indexed == 0 }
    }

    /// The folders to offer, from the repositories sessions ran in and the tools' own places that exist.
    static func folders(repositories: [String], home: String = NSHomeDirectory(), fileManager: FileManager = .default) -> [Folder] {
        var folders: [Folder] = codeFolders(repositories: repositories, home: home).map { path, count in
            Folder(kind: .code, paths: [path], title: abbreviated(path, home: home),
                   detail: count > 1 ? "\(count) repos your sessions ran in" : "A repo your sessions ran in")
        }
        func add(_ kind: Folder.Kind, _ title: String, _ candidates: [String]) {
            let paths = candidates.filter { fileManager.fileExists(atPath: $0) }
            guard !paths.isEmpty else { return }
            let detail = paths.count == 1 ? abbreviated(paths[0], home: home) : "\(abbreviated(paths[0], home: home)) and \(paths.count - 1) more"
            folders.append(Folder(kind: kind, paths: paths, title: title, detail: detail))
        }
        add(.worktrees, "Other tools' worktrees", WorktreeScanner.toolFolders(home: home).keys.sorted())
        add(.packages, "npm and pnpm stores", [home + "/Library/pnpm", home + "/.pnpm-store", home + "/.npm"])
        add(.xcode, "Xcode build folders", [home + "/Library/Developer/Xcode/DerivedData"])
        add(.claude, "Claude Code", [home + "/.claude"])
        add(.claudeApp, "Claude desktop app", [home + "/Library/Application Support/Claude"])
        add(.codex, "Codex", [home + "/.codex"])
        return folders
    }

    /// Repositories that share a parent, like `~/Code`, as that parent; a repository alone in its
    /// folder as itself. A parent is never the home folder or a folder macOS guards as a whole
    /// (Desktop, Documents): leaving one of those out would hide far more than code.
    static func codeFolders(repositories: [String], home: String) -> [(path: String, count: Int)] {
        let broad = Set([home, "/"] + ["Desktop", "Documents", "Downloads", "Library", "Library/Mobile Documents"].map { home + "/" + $0 })
        var byParent: [String: [String]] = [:]
        for root in repositories {
            byParent[URL(fileURLWithPath: root).deletingLastPathComponent().path, default: []].append(root)
        }
        var result: [(String, Int)] = []
        for (parent, roots) in byParent {
            if roots.count > 1 && !broad.contains(parent) {
                result.append((parent, roots.count))
            } else {
                result += roots.map { ($0, 1) }
            }
        }
        // A folder already inside another one on the list is covered by it.
        let paths = result.map(\.0)
        return result.filter { entry in !paths.contains { entry.0 != $0 && entry.0.hasPrefix($0 + "/") } }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    /// Items Spotlight holds under the folder. `kMDItemFSName` would also count files Spotlight
    /// only knows from the disk; the content type tree is set on everything it really indexed.
    static func indexed(_ path: String) -> Int? {
        DiskScanner.run("/usr/bin/mdfind", ["-onlyin", path, "-count", "kMDItemContentTypeTree == \"public.item\""])
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// The share of one core Spotlight's processes use right now, added up: 38 means 38%.
    static func cpu() -> Double {
        let lines = DiskScanner.run("/bin/ps", ["-axo", "pcpu=,comm="])?.split(whereSeparator: \.isNewline) ?? []
        return lines.reduce(0) { total, line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let share = Double(parts[0]),
                  processes.contains(URL(fileURLWithPath: String(parts[1])).lastPathComponent) else { return total }
            return total + share
        }
    }

    /// Opens Search Privacy and shows the folders in Finder, ready to drag into its list.
    @MainActor
    static func openSearchPrivacy(showing paths: [String]) {
        NSWorkspace.shared.open(settingsURL)
        let urls = paths.map { URL(fileURLWithPath: $0) }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    static func abbreviated(_ path: String, home: String = NSHomeDirectory()) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
