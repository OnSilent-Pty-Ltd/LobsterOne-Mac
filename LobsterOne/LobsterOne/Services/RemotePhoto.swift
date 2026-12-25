import Foundation
import ImageIO

/// Fetches a person's picture. Its address was chosen by someone else, so reading stops at a limit
/// counted on what arrives after unpacking: a small file that unpacks to a huge one stops there too.
nonisolated enum RemotePhoto {
    static let limit = 5_000_000

    /// nil when it can't be fetched or is over the limit.
    static func data(for request: URLRequest, session: URLSession = .shared) async -> Data? {
        guard let (bytes, response) = try? await session.bytes(for: request) else { return nil }
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
        } catch {
            return nil
        }
        return data
    }

    /// The picture made small enough to fit `side` pixels each way.
    static func scaled(_ data: Data, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
