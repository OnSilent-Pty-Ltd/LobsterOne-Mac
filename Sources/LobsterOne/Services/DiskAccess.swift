import Foundation

/// The folders macOS guards with its own "would like to access files in…" dialog, and whether the
/// person has agreed, in the app, to have them looked at.
///
/// macOS shows that dialog the first time a process touches such a folder, with no say for the app
/// in when. So nothing in the Disk window touches one until the person has read why and pressed
/// Continue; the dialog then follows what they just read. macOS offers no way to ask whether access
/// was already given, so the app keeps its own record of the agreement.
nonisolated struct DiskAccess: Equatable, Sendable {
    static let allowedKey = "diskProtectedFoldersAllowed"

    /// Guarded folders, as paths with links resolved.
    var roots: [String]
    /// The person pressed Continue.
    var allowed: Bool

    /// Nothing guarded: for code that is handed its folders, and tests.
    static let open = DiskAccess(roots: [], allowed: true)

    static func standard(home: String = NSHomeDirectory(), defaults: UserDefaults = .standard) -> DiskAccess {
        DiskAccess(roots: ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"].map { home + "/" + $0 } + ["/Volumes"],
                   allowed: defaults.bool(forKey: allowedKey))
    }

    /// The guarded folder a path is in or is, if any.
    func root(of path: String) -> String? {
        roots.first { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Whether the path may be looked at now. A path outside every guarded folder always may.
    func mayRead(_ path: String) -> Bool {
        allowed || root(of: path) == nil
    }

    /// "Desktop", "Documents", "iCloud Drive", "external disks".
    static func name(_ root: String) -> String {
        switch URL(fileURLWithPath: root).lastPathComponent {
        case "Mobile Documents": "iCloud Drive"
        case "CloudStorage": "cloud storage"
        case "Volumes": "external disks"
        case let name: name
        }
    }

    /// "Desktop", "Desktop and Documents", "Desktop, Documents and Downloads".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// Whether macOS refuses the folder to this app: it is there, and cannot be listed. `/Volumes`
    /// itself is never refused; its disks are asked for one by one.
    static func isBlocked(_ root: String, fileManager: FileManager = .default) -> Bool {
        guard root != "/Volumes" else { return false }
        do {
            _ = try fileManager.contentsOfDirectory(atPath: root)
            return false
        } catch let error as NSError {
            return error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
                || error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES))
        }
    }

    /// Where macOS lets the person change their answer.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
}
