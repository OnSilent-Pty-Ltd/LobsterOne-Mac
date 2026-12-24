import Foundation
import os

/// The shared files log through `DebugLog`. The app's own writes to its log file, which the
/// sandboxed widgets can't reach, so theirs go to the system log.
final class DebugLog {
    static let shared = DebugLog()
    private let logger = Logger(subsystem: "com.lobsterone.mac.widgets", category: "widgets")

    func log(_ message: String) { logger.info("\(message, privacy: .public)") }
}
