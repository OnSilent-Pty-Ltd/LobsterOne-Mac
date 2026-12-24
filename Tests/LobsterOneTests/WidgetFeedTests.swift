import XCTest
@testable import LobsterOne

@MainActor
final class WidgetFeedTests: XCTestCase {
    private var folder: URL!
    private var store: WidgetStore!
    private let post = "3f0e8f3e-7f5b-4c1c-9d55-6f1f0c9a1b11"

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("widgets-\(UUID().uuidString)")
        store = WidgetStore(folder: folder)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func answer(_ json: String) throws -> WidgetAnswer { try JSONDecoder().decode(WidgetAnswer.self, from: Data(json.utf8)) }

    private var full: String {
        """
        {"timezone":"Australia/Sydney","day":"2026-12-24",
         "race":{"size":2,"members":[
           {"user_id":"a","name":"Maya Okafor","avatar_url":"https://img.test/a.png","is_you":false,"rank":1,"total":300,"slots":[100,200]},
           {"user_id":"me","name":"Sam","avatar_url":null,"is_you":true,"rank":2,"total":50,"slots":[0,50]}]},
         "log":{"days":["2026-12-23","2026-12-24"],"members":[{"user_id":"me","name":"Sam","avatar_url":null,"is_you":true,"streak":29,"days":[1,50]}]},
         "now":{"scope":"everyone","total":1,"people":[{"user_id":"a","name":"Maya Okafor","avatar_url":"http://insecure.test/a.png"}]},
         "kudos":{"total":3,"title":"Ranked #2 globally this week","board":null,"people":[{"user_id":"a","name":"Maya Okafor","avatar_url":null,"emoji":"\u{1F525}"}]},
         "moment":{"id":"\(post)","user_id":"a","name":"Maya Okafor","avatar_url":null,"event_type":"level_up","title":"Reached Level 12: Reef Builder","data":{"level":12,"title":"Reef Builder"},"created_at":"2026-12-24T01:00:00Z","kudos_count":4,"has_kudos":false},
         "day_slots":{"tokens":[5,6]}}
        """
    }

    func testReadsTheAnswer() throws {
        let read = try answer(full)
        XCTAssertEqual(read.photoURLs.map(\.key), ["a"])
        XCTAssertEqual(read.photoURLs["a"]?.scheme, "https")
        let snapshot = read.snapshot(over: nil, photos: ["a": "x.jpg"], at: Date())
        XCTAssertEqual(snapshot.race?.members.map(\.person.photo), ["x.jpg", nil])
        XCTAssertEqual(snapshot.race?.you?.total, 50)
        XCTAssertEqual(snapshot.log?.members.first?.lines, [1, 50])
        XCTAssertEqual(snapshot.now?.following, false)
        XCTAssertEqual(snapshot.kudos?.reason, "You ranked 2nd this week")
        XCTAssertEqual(snapshot.moment?.title, "Reached level 12")
        XCTAssertEqual(snapshot.moment?.medal, "Lv 12")
        XCTAssertEqual(snapshot.day?.slots, [5, 6])
        XCTAssertEqual(snapshot.day?.lines, 50)
    }

    func testPartsNotAskedForOrEmptyAreAbsent() throws {
        let snapshot = try answer(#"{"timezone":"UTC","day":"2026-12-24","kudos":null,"moment":null}"#).snapshot(over: nil, photos: [:], at: Date())
        XCTAssertNil(snapshot.race)
        XCTAssertNil(snapshot.kudos)
        XCTAssertNil(snapshot.moment)
    }

    func testAPostYouCheeredStaysAWhileThenMakesWay() throws {
        var old = try answer(full).snapshot(over: nil, photos: [:], at: Date())
        old.moment?.id = "earlier"
        old.moment?.hasKudos = true
        old.moment?.kudosAt = Date()
        XCTAssertEqual(try answer(full).snapshot(over: old, photos: [:], at: Date().addingTimeInterval(60)).moment?.id, "earlier")
        XCTAssertEqual(try answer(full).snapshot(over: old, photos: [:], at: Date().addingTimeInterval(601)).moment?.id, post)
    }

    func testReasons() throws {
        func reason(_ json: String) throws -> String { WidgetAnswer.reason(try JSONDecoder().decode(WidgetAnswer.Kudos.self, from: Data(json.utf8))) }
        XCTAssertEqual(try reason(#"{"total":1,"title":null,"board":{"period":"today","metric":"lines_net"},"people":[]}"#), "For your lines today")
        XCTAssertEqual(try reason(#"{"total":1,"title":null,"board":{"period":"all","metric":"odd"},"people":[]}"#), "For your place on the board")
        XCTAssertEqual(try reason(#"{"total":1,"title":"Reached Level 9: Deckhand","people":[]}"#), "You reached level 9")
    }

    func testAsksOnlyForWhatIsPlaced() {
        XCTAssertEqual(WidgetFeed.parts(for: [.session]), [])
        XCTAssertEqual(WidgetFeed.parts(for: [.kudos]), ["kudos"])
        XCTAssertEqual(WidgetFeed.parts(for: [.chase]), ["now", "race"])
        XCTAssertEqual(WidgetFeed.parts(for: [.codingNow]), ["now", "race"])
        XCTAssertEqual(WidgetFeed.parts(for: Set(WidgetKind.allCases)), ["day", "kudos", "log", "moment", "now", "race"])
    }

    func testCreepingFiguresAreNotNewsButAPassIs() throws {
        let old = try answer(full).snapshot(over: nil, photos: [:], at: Date())
        XCTAssertEqual(WidgetFeed.changes(from: old, to: old), [:])
        var crept = old
        crept.race?.members[1].total = 60
        XCTAssertEqual(WidgetFeed.changes(from: old, to: crept), [.chase: false])
        var passed = crept
        passed.race?.event = .init(kind: .youPassed, personId: "a", name: "Maya", at: Date())
        XCTAssertEqual(WidgetFeed.changes(from: old, to: passed), [.chase: true])
        XCTAssertEqual(WidgetFeed.changes(from: old, to: .signedOut()).count, WidgetKind.allCases.count)
    }

    func testTheFileIsPrivateAndRoundTrips() throws {
        let snapshot = WidgetSnapshot.sample()
        try store.write(snapshot)
        XCTAssertEqual(store.read(), snapshot)
        let mode = try FileManager.default.attributesOfItem(atPath: store.snapshotURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        var newer = snapshot
        newer.version = 99
        try store.write(newer)
        XCTAssertNil(store.read())
    }

    func testAFirstWidgetAsksForItsFigures() {
        for kind in WidgetKind.allCases {
            XCTAssertEqual(WidgetSnapshot.missing(nil, for: kind), .everything)
            XCTAssertEqual(WidgetSnapshot.missing(WidgetSnapshot(updatedAt: Date()), for: kind), .part)
            XCTAssertNil(WidgetSnapshot.missing(.sample(), for: kind))
            XCTAssertNil(WidgetSnapshot.missing(.signedOut(), for: kind))
        }
    }

    func testKudosWaitInTheOutboxAndOnlyPlainIdsAreTaken() throws {
        try store.leaveKudos(for: post)
        try store.leaveKudos(for: "../../escape")
        XCTAssertEqual(store.waitingKudos(), [post])
        XCTAssertTrue(store.hasWaitingKudos(for: post))
        store.clearKudos(for: post)
        XCTAssertEqual(store.waitingKudos(), [])
    }

    func testSigningOutLeavesNothingOfTheAccount() throws {
        try store.write(.sample())
        try FileManager.default.createDirectory(at: store.facesFolder, withIntermediateDirectories: true)
        try Data([1]).write(to: store.facesFolder.appendingPathComponent("x.jpg"))
        try store.leaveKudos(for: post)
        var reloaded: Set<WidgetKind> = []
        let feed = WidgetFeed(store: store, placedKinds: { [] }, reload: { reloaded.insert($0) })
        feed.signOut()
        XCTAssertEqual(store.read()?.signedIn, false)
        XCTAssertNil(store.read()?.race)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.facesFolder.path))
        XCTAssertEqual(store.waitingKudos(), [])
        XCTAssertEqual(reloaded, Set(WidgetKind.allCases))
    }

    // MARK: Against a server

    private func feed(_ keychain: KeychainService, reload: @escaping (WidgetKind) -> Void = { _ in }) -> WidgetFeed {
        let config = URLSessionConfiguration.default
        config.protocolClasses = [FakeServer.self]
        return WidgetFeed(store: store, keychain: keychain, session: URLSession(configuration: config),
                          placedKinds: { Set(WidgetKind.allCases) }, reload: reload)
    }

    /// A keychain of its own, never the app's.
    private func keychain() throws -> KeychainService {
        let keychain = KeychainService(serviceName: "com.lobsterone.tests.\(UUID().uuidString)")
        try keychain.saveTokens(idToken: "token-a", refreshToken: "r")
        addTeardownBlock { try? keychain.deleteAll() }
        return keychain
    }

    /// The fixture, on the Mac's own today.
    private var fullToday: String { full.replacingOccurrences(of: "2026-12-24\",", with: "\(WidgetTile.day(Date()))\",") }

    func testReadsAndSendsKudosThenShowsThemSent() async throws {
        FakeServer.reset { request in (200, request.httpMethod == "GET" ? self.fullToday : #"{"kudos":true}"#) }
        let feed = feed(try keychain())
        feed.start()
        await feed.refresh()
        try await eventually { self.store.read()?.moment?.id == self.post }
        XCTAssertTrue(FakeServer.requests.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })
        XCTAssertTrue(FakeServer.requests.contains { $0.url?.query?.contains("tz=") == true })

        try store.leaveKudos(for: post)
        await feed.refresh()
        try await eventually { self.store.waitingKudos().isEmpty }
        XCTAssertEqual(FakeServer.requests.filter { $0.httpMethod == "POST" }.map { $0.url?.path }, ["/v1/social/kudos/\(post)"])
        XCTAssertEqual(store.read()?.moment?.hasKudos, true)
        XCTAssertEqual(store.read()?.moment?.kudos, 5)
        feed.signOut()
    }

    func testBusyServerKeepsKudosForLaterAMissingPostDoesNot() async throws {
        var status = 429
        FakeServer.reset { request in request.httpMethod == "GET" ? (200, self.fullToday) : (status, "{}") }
        let feed = feed(try keychain())
        try store.leaveKudos(for: post)
        feed.start()
        await feed.refresh()
        try await eventually { FakeServer.requests.contains { $0.httpMethod == "POST" } && self.store.read() != nil }
        XCTAssertEqual(store.waitingKudos(), [post])
        status = 404
        await feed.refresh()
        try await eventually { self.store.waitingKudos().isEmpty }
        feed.signOut()
    }

    func testAReadThatOutlivesTheSignOutWritesNothing() async throws {
        let gate = DispatchSemaphore(value: 0)
        FakeServer.reset { _ in gate.wait(); return (200, self.fullToday) }
        let feed = feed(try keychain())
        feed.start()
        try await eventually { !FakeServer.requests.isEmpty }
        feed.signOut()
        gate.signal()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.read()?.signedIn, false)
        XCTAssertNil(store.read()?.race)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.facesFolder.path))
    }

    func testAWidgetThatCameUpEmptyIsRedrawnThoughNothingChanged() async throws {
        FakeServer.reset { _ in (200, self.fullToday.replacingOccurrences(of: #""kudos":{"total":3,"#, with: #""kudos":null,"unused":{"total":3,"#)) }
        var reloads: [WidgetKind] = []
        let feed = feed(try keychain()) { reloads.append($0) }
        feed.start()
        await feed.refresh()
        try await eventually { self.store.read()?.race != nil }

        // The file goes missing under the app, which still has it all in memory, and a widget finds nothing.
        try FileManager.default.removeItem(at: folder)
        store.ask(.everything, for: .chase)
        reloads = []
        await feed.refresh()
        try await eventually { reloads == [.chase] }
        XCTAssertNotNil(store.read()?.race)
        XCTAssertEqual(store.waitingAsks(), [:])

        // Kudos are read and there are none: asking again must not turn into a loop.
        reloads = []
        store.ask(.part, for: .kudos)
        store.ask(.part, for: .moment)
        await feed.refresh()
        try await eventually { reloads == [.moment] }
        store.ask(.everything, for: .chase)
        await feed.refresh()
        try await eventually { self.store.waitingAsks().isEmpty }
        XCTAssertEqual(reloads, [.moment])
        feed.signOut()
    }

    func testFiguresThatCreptOnAreRedrawnLaterNotLost() async throws {
        FakeServer.reset { _ in (200, self.fullToday) }
        var reloads: [WidgetKind] = []
        let feed = feed(try keychain()) { reloads.append($0) }
        feed.start()
        await feed.refresh()
        try await eventually { self.store.read()?.day != nil }
        reloads = []
        let day = DashboardToday(tokens: 1, costUsd: 0, activeSeconds: 60, linesNet: 900, sessions: 1, commits: 0, prs: 2)
        feed.update(today: day)
        XCTAssertEqual(store.read()?.day?.lines, 900)
        XCTAssertEqual(reloads, [])
        XCTAssertEqual(feed.waitingToRedraw, [.day])
        feed.redrawDue(at: Date().addingTimeInterval(WidgetFeed.quietReload + 1))
        XCTAssertEqual(reloads, [.day])
        XCTAssertEqual(feed.waitingToRedraw, [])
        feed.signOut()
    }

    func testYouTakeYourSeatWhileYouAreWorking() async throws {
        FakeServer.reset { _ in (200, self.fullToday) }
        let feed = feed(try keychain())
        feed.start()
        await feed.refresh()
        try await eventually { self.store.read()?.now != nil }
        XCTAssertNil(store.read()?.now?.you)
        var quota = QuotaState.empty
        quota.isOffline = false
        quota.tokensPerMinute = 900
        feed.update(quota: quota)
        XCTAssertEqual(store.read()?.now?.you?.isYou, true)
        XCTAssertEqual(store.read()?.now?.total, 1)
        // A read of the others keeps you in it, and stopping leaves the seat free.
        await feed.refresh()
        XCTAssertEqual(store.read()?.now?.you?.isYou, true)
        quota.tokensPerMinute = 0
        feed.update(quota: quota)
        XCTAssertNil(store.read()?.now?.you)
        feed.signOut()
    }

    func testYesterdaysFiguresNeverPassForTodays() async throws {
        FakeServer.reset { _ in (200, self.fullToday) }
        let feed = feed(try keychain())
        feed.start()
        await feed.refresh()
        try await eventually { self.store.read()?.day != nil }
        let late = DashboardToday(tokens: 1, costUsd: 0, activeSeconds: 60, linesNet: 5000, sessions: 1, commits: 0, prs: 2)
        feed.update(today: late, at: Date().addingTimeInterval(-24 * 3600))
        XCTAssertEqual(store.read()?.day?.lines, 50)
        // The same figures read again today are today's.
        feed.update(today: DashboardToday(tokens: 1, costUsd: 0, activeSeconds: 60, linesNet: 60, sessions: 1, commits: 0, prs: 2))
        XCTAssertEqual(store.read()?.day?.lines, 60)
        feed.signOut()
    }

    func testTheZoneGoesAlongSafely() {
        XCTAssertEqual(WidgetFeed.path(["race"], timeZone: TimeZone(identifier: "Australia/Sydney")!), "/v1/social/widgets?parts=race&tz=Australia%2FSydney")
        XCTAssertEqual(WidgetFeed.path(["race"], timeZone: TimeZone(identifier: "Etc/GMT+5") ?? .gmt).contains("+"), false)
    }

    func testAResetThatDriftsBySecondsIsTheSameWindow() {
        var old = WidgetSnapshot(updatedAt: Date())
        old.session = .init(percent: 41, isReal: true, resetsAt: Date().addingTimeInterval(3600))
        var new = old
        new.session?.resetsAt = old.session!.resetsAt!.addingTimeInterval(4)
        XCTAssertEqual(WidgetFeed.changes(from: old, to: new), [:])
        new.session?.resetsAt = old.session!.resetsAt!.addingTimeInterval(5 * 3600)
        XCTAssertEqual(WidgetFeed.changes(from: old, to: new), [.session: true])
    }

    func testOldFiguresAreNotFresh() {
        let snapshot = WidgetSnapshot(updatedAt: Date())
        XCTAssertTrue(snapshot.isFresh(at: Date().addingTimeInterval(30 * 60)))
        XCTAssertFalse(snapshot.isFresh(at: Date().addingTimeInterval(50 * 60)))
    }

    private func eventually(_ check: () -> Bool) async throws {
        for _ in 0..<100 where !check() { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(check())
    }

    func testPhotosAreMadeSmallAndJunkIsRefused() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 900, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let small = try XCTUnwrap(WidgetFeed.thumbnail(rep.representation(using: .png, properties: [:])!))
        XCTAssertEqual(NSBitmapImageRep(data: small)?.pixelsWide, 400)
        XCTAssertNil(WidgetFeed.thumbnail(Data("not a picture".utf8)))
    }
}

/// Answers every request from a closure, and keeps what was asked.
private final class FakeServer: URLProtocol {
    nonisolated(unsafe) private static var answer: (URLRequest) -> (Int, String) = { _ in (500, "") }
    nonisolated(unsafe) private static var asked: [URLRequest] = []
    private static let lock = NSLock()

    static var requests: [URLRequest] { lock.withLock { asked } }

    static func reset(_ answer: @escaping (URLRequest) -> (Int, String)) {
        lock.withLock { asked = []; self.answer = answer }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        // Photos are fetched too; nobody has one here.
        guard request.url?.host == URL(string: Constants.apiURL)?.host else { return finish(404, "") }
        let answer = Self.lock.withLock { Self.asked.append(request); return Self.answer }
        let (status, body) = answer(request)
        finish(status, body)
    }

    private func finish(_ status: Int, _ body: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
