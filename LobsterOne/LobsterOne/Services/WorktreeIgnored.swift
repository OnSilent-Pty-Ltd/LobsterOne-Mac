import Foundation

/// The files in a worktree that git ignores and nothing brings back: a `.env`, a local database, a
/// folder of notes. `git worktree remove` deletes them without a word, so the scanner looks for them.
///
/// Left out: installs, caches and build output, links (what they lead to stays), and litter such as
/// `.DS_Store`. When in doubt a file is kept: a wrong guess then costs a click, not the file.
nonisolated enum WorktreeIgnored {
    /// A folder with more files than this is named as one, with a slash at the end.
    static let folderLimit = 20

    /// Folders a tool fills by itself, whatever sits beside them. `BackupGuard.group` knows the rest.
    private static let caches: Set<String> = ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".nox", ".astro",
                                              ".vite", ".parcel-cache", ".angular", ".nyc_output", ".dart_tool", ".gradle", "cdk.out"]
    /// Folders that are build output beside a file that says how to build, and anyone's folder elsewhere.
    private static let outputs: Set<String> = ["build", "dist", "out", "target", "coverage"]
    private static let manifests: Set<String> = ["package.json", "Package.swift", "Cargo.toml", "pyproject.toml", "setup.py", "go.mod", "pom.xml",
                                                 "build.gradle", "build.gradle.kts", "CMakeLists.txt", "Makefile", "build.sh", "pubspec.yaml"]
    private static let litter: Set<String> = [".DS_Store", "next-env.d.ts", ".eslintcache", ".stylelintcache"]
    private static let litterExtensions: Set<String> = ["pyc", "pyo", "o", "tsbuildinfo"]

    /// `entries` are the paths `git status --ignored` gives, a folder with a slash at the end when all of it is ignored.
    static func irreplaceable(_ entries: [String], in root: String, fileManager: FileManager = .default) -> [String] {
        var found: [String] = []
        for entry in entries {
            let path = entry.hasSuffix("/") ? String(entry.dropLast()) : entry
            guard !isInsideRebuildable(path, in: root, fileManager) else { continue }
            let parent = URL(fileURLWithPath: root + "/" + path).deletingLastPathComponent().path
            let siblings = Set((try? fileManager.contentsOfDirectory(atPath: parent)) ?? [])
            var files: [String] = []
            if collect(path, siblings: siblings, in: root, into: &files, fileManager) { found += files } else { found.append(path + "/") }
        }
        return found.sorted()
    }

    /// Whether everything in `fresh` was already named in `agreed`, by itself or by a folder it is in.
    static func isCovered(_ fresh: [String], by agreed: [String]) -> Bool {
        fresh.allSatisfy { path in agreed.contains { $0 == path || ($0.hasSuffix("/") && path.hasPrefix($0)) } }
    }

    /// The first few by name, then how many more.
    static func list(_ files: [String], first limit: Int = 3) -> String {
        let shown = files.prefix(limit).joined(separator: ", ")
        return files.count > limit ? "\(shown) and \(files.count - limit) more" : shown
    }

    /// Adds the files at `path` worth keeping. false when the folder is better named as one: too many
    /// files, one that cannot be read, or a repository of its own.
    private static func collect(_ path: String, siblings: Set<String>, in root: String, into files: inout [String],
                                _ fileManager: FileManager) -> Bool {
        let full = root + "/" + path
        let name = URL(fileURLWithPath: full).lastPathComponent
        switch try? fileManager.attributesOfItem(atPath: full)[.type] as? FileAttributeType {
        case .typeSymbolicLink, .typeSocket:
            return true
        case .typeDirectory:
            if isRebuildable(name, siblings: siblings, path: full, fileManager) || (outputs.contains(name) && hasManifest(siblings)) { return true }
            guard let names = try? fileManager.contentsOfDirectory(atPath: full), !names.contains(".git") else { return false }
            let here = Set(names)
            return names.sorted().allSatisfy { collect(path + "/" + $0, siblings: here, in: root, into: &files, fileManager) }
        default:
            guard !litter.contains(name), !litterExtensions.contains(URL(fileURLWithPath: full).pathExtension) else { return true }
            files.append(path)
            return files.count <= folderLimit
        }
    }

    /// Git names files one by one in a folder that also holds tracked ones. `build` or `dist` is then
    /// not output alone, so only the names that are never anything else count.
    private static func isInsideRebuildable(_ path: String, in root: String, _ fileManager: FileManager) -> Bool {
        var folder = root
        for part in path.split(separator: "/").dropLast().map(String.init) {
            let siblings = Set((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
            folder += "/" + part
            if isRebuildable(part, siblings: siblings, path: folder, fileManager) { return true }
        }
        return false
    }

    private static func isRebuildable(_ name: String, siblings: Set<String>, path: String, _ fileManager: FileManager) -> Bool {
        caches.contains(name) || BackupGuard.group(name, siblings: siblings, path: path, fileManager) != nil
    }

    private static func hasManifest(_ siblings: Set<String>) -> Bool {
        !siblings.isDisjoint(with: manifests) || siblings.contains { $0.hasSuffix(".xcodeproj") }
    }
}
