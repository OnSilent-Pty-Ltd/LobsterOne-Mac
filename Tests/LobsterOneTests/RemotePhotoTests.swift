import AppKit
import Testing
@testable import LobsterOne

@Suite(.serialized) struct RemotePhotoTests {
    private let request = URLRequest(url: URL(string: "https://photos.example/me.png")!)

    private func session(_ status: Int, chunks: [Data]) -> URLSession {
        PhotoServer.set(status, chunks)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhotoServer.self]
        return URLSession(configuration: configuration)
    }

    @Test func aPictureOfAnOrdinarySizeArrivesWhole() async throws {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let data = try #require(await RemotePhoto.data(for: request, session: session(200, chunks: [png])))
        #expect(data == png)
        #expect(RemotePhoto.scaled(data, side: 90)?.width == 90)
    }

    @Test func readingStopsPastTheLimit() async {
        let chunk = Data(repeating: 7, count: 1_000_000)
        #expect(await RemotePhoto.data(for: request, session: session(200, chunks: Array(repeating: chunk, count: 5)))?.count == RemotePhoto.limit)
        #expect(await RemotePhoto.data(for: request, session: session(200, chunks: Array(repeating: chunk, count: 6))) == nil)
    }

    @Test func aMissingPictureIsNone() async {
        #expect(await RemotePhoto.data(for: request, session: session(404, chunks: [Data("no".utf8)])) == nil)
    }
}

/// Sends what it is told to, in pieces and without saying how much is coming.
private final class PhotoServer: URLProtocol {
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var chunks: [Data] = []
    private static let lock = NSLock()

    static func set(_ status: Int, _ chunks: [Data]) { lock.withLock { self.status = status; self.chunks = chunks } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, chunks) = Self.lock.withLock { (Self.status, Self.chunks) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
