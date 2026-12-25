import Foundation

/// A log's date and size, as the scanner's cache keeps them: when both are as they were, nothing
/// was written. Of the log itself when it is a link, not of what it points to.
nonisolated struct ClaudeLogStamp: Equatable, Sendable {
    var mtimeUnixMs: Int64
    var size: Int64

    /// Nil when there is nothing at the path.
    init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        // Added up in FileManager's order, which older caches were written from: any other rounds
        // some dates to the millisecond beside theirs.
        let seconds = Double(info.st_mtimespec.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate
        let date = Date(timeIntervalSinceReferenceDate: seconds + Double(info.st_mtimespec.tv_nsec) / 1e9)
        mtimeUnixMs = Int64(date.timeIntervalSince1970 * 1000)
        size = Int64(info.st_size)
    }
}

/// Reads a log's whole lines a piece at a time, so a log takes the same memory however long it is.
/// A line still being written at the end is left for the next time.
nonisolated struct ClaudeLogPieces {
    static let pieceSize = 2 << 20
    private static let newline = UInt8(ascii: "\n")

    private let handle: FileHandle
    private let pieceSize: Int
    /// Where the log ended when it was opened. What is written after that is left for the next time.
    private let end: UInt64
    /// Where the first line not handed out yet starts.
    private(set) var offset: UInt64
    var isAtEnd: Bool { offset >= end }

    init(_ handle: FileHandle, from offset: UInt64, pieceSize: Int = ClaudeLogPieces.pieceSize) {
        self.handle = handle
        self.offset = offset
        self.pieceSize = pieceSize
        end = (try? handle.seekToEnd()) ?? 0
    }

    /// The next lines, up to and including a newline; nil when no whole line is left.
    mutating func next() -> Data? {
        guard var piece = read(from: offset, count: pieceSize) else { return nil }
        if let last = piece.lastIndex(of: Self.newline) {
            piece = piece[...last]
        } else {
            // One line longer than a piece. It is taken in whole only once its end is found, so a
            // half-written one is never held.
            guard let lineEnd = endOfLine(from: offset + UInt64(piece.count)),
                  let line = read(from: offset, count: Int(lineEnd - offset)), line.last == Self.newline else { return nil }
            piece = line
        }
        offset += UInt64(piece.count)
        return piece
    }

    /// Calls `body` with each line that is not empty, without its newline.
    static func forEachLine(in piece: Data, _ body: (Data) -> Void) {
        piece.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while start < bytes.count, let found = memchr(base + start, Int32(newline), bytes.count - start) {
                let lineEnd = found - UnsafeMutableRawPointer(mutating: base)
                if lineEnd > start { body(Data(bytes: base + start, count: lineEnd - start)) }
                start = lineEnd + 1
            }
        }
    }

    /// Where the line that `from` is in ends, just past its newline.
    private func endOfLine(from: UInt64) -> UInt64? {
        var position = from
        while let piece = autoreleasepool(invoking: { read(from: position, count: pieceSize) }) {
            if let index = piece.firstIndex(of: Self.newline) { return position + UInt64(index - piece.startIndex) + 1 }
            position += UInt64(piece.count)
        }
        return nil
    }

    /// Nil at the end, or when the log cannot be read there.
    private func read(from position: UInt64, count: Int) -> Data? {
        guard position < end, (try? handle.seek(toOffset: position)) != nil,
              let data = try? handle.read(upToCount: Int(min(UInt64(count), end - position))), !data.isEmpty else { return nil }
        return data
    }
}
