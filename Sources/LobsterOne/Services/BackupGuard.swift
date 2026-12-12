import Foundation

/// Folders Time Machine backs up again and again that one install or build brings back:
/// `node_modules`, Python environments, build output, Xcode's build folders and package caches.
/// Skipping one sets the same flag as `tmutil addexclusion` (sticky: it travels with the folder),
/// needs no password, deletes nothing, and is undone with `tmutil removeexclusion`. The code
/// itself is never skipped.
nonisolated enum BackupGuard {
    enum Group: String, CaseIterable, Sendable {
        case dependencies, python, build, xcode, caches

        var title: String {
            switch self {
            case .dependencies: "node_modules"
            case .python: "Python environments"
            case .build: "Build output"
            case .xcode: "Xcode build folders"
            case .caches: "Package caches"
            }
        }

        /// How it comes back.
        var back: String {
            switch self {
            case .dependencies, .python: "An install brings it back"
            case .build: "A build brings it back"
            case .xcode: "Xcode rebuilds it"
            case .caches: "Fetched again when needed"
            }
        }

        var symbol: String {
            switch self {
            case .dependencies: "shippingbox"
            case .python: "chevron.left.forwardslash.chevron.right"
            case .build: "gearshape.2"
            case .xcode: "hammer"
            case .caches: "archivebox"
            }
        }
    }

    struct Folder: Identifiable, Equatable, Sendable {
        let path: String
        var id: String { path }
        let group: Group
        /// The repository it belongs to, by name; nil for one outside a repository.
        let repository: String?
        var skipped: Bool
        var bytes: Int?
    }

    static let attribute = "com.apple.metadata:com_apple_backup_excludeItem"

    /// Every rebuildable folder in the repositories and worktrees given, plus Xcode's and the package managers' own.
    static func scan(repositories: [String], home: String = NSHomeDirectory(), fileManager: FileManager = .default) -> [Folder] {
        var found: [String: (Group, String?)] = [:]
        for root in repositories {
            let name = URL(fileURLWithPath: root).lastPathComponent
            var roots = [root]
            let trees = root + "/" + WorktreeScanner.folder
            roots += ((try? fileManager.contentsOfDirectory(atPath: trees)) ?? []).map { trees + "/" + $0 }
            for folder in roots {
                walk(folder, depth: 0) { path, group in found[path] = (group, name) }
            }
        }
        let xcode = home + "/Library/Developer/Xcode/DerivedData"
        if isRealDirectory(xcode, fileManager) { found[xcode] = (.xcode, nil) }
        for cache in caches(home: home) where isRealDirectory(cache, fileManager) { found[cache] = (.caches, nil) }
        return found.map { path, value in
            Folder(path: path, group: value.0, repository: value.1, skipped: isSkipped(path))
        }
        .sorted { $0.path < $1.path }
    }

    /// Package managers' download caches that `~/Library/Caches` (already left out by Time Machine) does not hold.
    static func caches(home: String) -> [String] {
        [".npm", "Library/pnpm", ".pnpm-store", ".cargo/registry", ".gradle/caches", "go/pkg/mod", ".bun/install/cache"].map { home + "/" + $0 }
    }

    /// Down to three folders deep, never into `.git` or into what it already matched.
    private static func walk(_ folder: String, depth: Int, fileManager: FileManager = .default, found: (String, Group) -> Void) {
        guard depth <= 3 else { return }
        let names = (try? fileManager.contentsOfDirectory(atPath: folder)) ?? []
        let here = Set(names)
        for name in names {
            let path = folder + "/" + name
            guard isRealDirectory(path, fileManager) else { continue }
            if let group = group(name, siblings: here, path: path, fileManager) {
                found(path, group)
                continue
            }
            // Hidden folders hold tools' state, not more of the project; worktrees are walked from their repository.
            guard !name.hasPrefix(".") else { continue }
            walk(path, depth: depth + 1, fileManager: fileManager, found: found)
        }
    }

    /// What a folder is, judged by its name and what sits beside it, so a `target` or `.build` that is
    /// someone's own folder is not taken for build output.
    static func group(_ name: String, siblings: Set<String>, path: String, _ fileManager: FileManager = .default) -> Group? {
        switch name {
        case "node_modules": return .dependencies
        case ".venv", "venv": return fileManager.fileExists(atPath: path + "/pyvenv.cfg") ? .python : nil
        case ".build": return siblings.contains("Package.swift") ? .build : nil
        case "target": return siblings.contains("Cargo.toml") ? .build : nil
        case ".next", ".nuxt", ".svelte-kit", ".turbo": return siblings.contains("package.json") ? .build : nil
        case "DerivedData": return .xcode
        default: return nil
        }
    }

    /// Whether Time Machine already leaves it out.
    static func isSkipped(_ path: String) -> Bool {
        getxattr(path, attribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// Leaves the folder out of Time Machine, or puts it back in.
    @discardableResult
    static func set(_ path: String, skipped: Bool) -> Bool {
        DiskScanner.run("/usr/bin/tmutil", [skipped ? "addexclusion" : "removeexclusion", path]) != nil
    }

    /// Whether this Mac backs up with Time Machine at all.
    static func isSetUp() -> Bool {
        guard let info = DiskScanner.run("/usr/bin/tmutil", ["destinationinfo"]) else { return false }
        return info.contains("Name") || info.contains("Mount Point") || info.contains("URL")
    }

    private static func isRealDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
    }
}
