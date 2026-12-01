import CoreServices
import Foundation

/// Tells when an AWS sign-in may have been renewed, so logins that failed can be tried again.
@MainActor
protocol AWSSignInWatching: AnyObject {
    func start(onChange: @escaping @MainActor () -> Void)
    func stop()
}

/// Watches `~/.aws/sso/cache`, where `aws sso login` rewrites its token file. Only the fact
/// that the folder changed is used: no file in it is opened, and no file name is looked at.
/// Until the first sign-in creates that folder, the nearest one above it inside `~/.aws`
/// is watched instead.
@MainActor
final class AWSSignInWatcher: AWSSignInWatching {
    /// The CLI writes the file in a few steps; one notice a second after the first is enough.
    private static let settleTime: CFTimeInterval = 1

    /// The cache folder first, then what holds it, up to `~/.aws`.
    private let folders: [URL]
    private var watched: URL?
    private var stream: FSEventStreamRef?
    private var onChange: (@MainActor () -> Void)?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        folders = [".aws/sso/cache", ".aws/sso", ".aws"].map { home.appending(path: $0) }
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        stop()
        // A folder that doesn't exist sends nothing, even once it is created.
        guard let folder = folders.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return }
        self.onChange = onChange
        watched = folder
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<AWSSignInWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.settleTime, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        else {
            DebugLog.shared.log("AWS: could not watch the sign-in cache folder")
            return
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func changed() {
        guard let onChange else { return }
        // The cache folder may have just been created: watch it from here on.
        if watched != folders.first { start(onChange: onChange) }
        onChange()
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        onChange = nil
        watched = nil
    }
}
