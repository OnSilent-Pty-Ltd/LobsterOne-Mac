import Foundation

extension Pipe {
    /// Writes `data` as a child's standard input and closes it. A script may exit without reading
    /// it; the write then fails here, where a plain one would end the whole test run with SIGPIPE.
    func feed(_ data: Data) throws {
        _ = fcntl(fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? fileHandleForWriting.write(contentsOf: data)
        try fileHandleForWriting.close()
    }
}
