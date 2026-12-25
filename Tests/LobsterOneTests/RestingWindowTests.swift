import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// The app's window and popover stop moving and asking for things while nobody can see them, and
/// come back as they were. Windows are placed off screen; the test says whether they can be seen.
@MainActor
final class RestingWindowTests: XCTestCase {
    private var visible = true
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        visible = true
        WindowSightView.canBeSeen = { [weak self] in $0.isVisible && self?.visible == true }
    }

    override func tearDown() async throws {
        WindowSightView.canBeSeen = { $0.isVisible && $0.occlusionState.contains(.visible) }
        windows.forEach { $0.close() }
        windows = []
    }

    // MARK: - The window

    func testClosingStopsTheContentAndOpeningBringsItBackAsItWas() throws {
        let notes = Notes()
        let host = NSHostingController(rootView: Page(notes: notes))
        let window = RestingWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        bring(window)
        spin(0.4)
        let size = window.frame.size
        XCTAssertEqual(notes.starts, 1)
        XCTAssertGreaterThan(notes.beats, 1)
        let field = try XCTUnwrap(find(NSTextField.self, in: host.view))
        window.makeFirstResponder(field)
        field.currentEditor()?.insertText("half a though")
        let scroller = try XCTUnwrap(find(NSScrollView.self, in: host.view))
        scroller.contentView.scroll(to: CGPoint(x: 0, y: 300))
        spin(0.1)

        window.performClose(nil)
        XCTAssertFalse(window.isOpen)
        spin(0.8)
        XCTAssertNil(host.view.window)
        XCTAssertEqual(notes.ends, 1)
        let beats = notes.beats
        spin(0.4)
        XCTAssertEqual(notes.beats, beats)

        bring(window)
        spin(0.4)
        XCTAssertTrue(window.isOpen)
        XCTAssertTrue(host.view.window === window)
        XCTAssertEqual(window.frame.size, size)
        XCTAssertEqual(notes.starts, 2)
        XCTAssertGreaterThan(notes.beats, beats)
        XCTAssertEqual(find(NSTextField.self, in: host.view)?.stringValue, "half a though")
        XCTAssertEqual(find(NSScrollView.self, in: host.view)?.contentView.bounds.origin.y, 300)
    }

    /// As the setup window is made, and brought back when the browser is done after someone closed it.
    func testAWindowHoldingAPlainViewComesBackToo() {
        let notes = Notes()
        let window = RestingWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable],
                                   backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Page(notes: notes))
        window.contentView = host
        window.isReleasedWhenClosed = false
        bring(window)
        spin(0.2)
        window.close()
        spin(0.8)
        XCTAssertNil(host.window)
        bring(window)
        spin(0.2)
        XCTAssertTrue(host.window === window)
        XCTAssertEqual(host.frame.size, window.contentLayoutRect.size)
        XCTAssertEqual(notes.starts, 2)
    }

    func testReopeningBeforeTheContentIsOutLeavesItIn() {
        let notes = Notes()
        let host = NSHostingController(rootView: Page(notes: notes))
        let window = RestingWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        bring(window)
        window.close()
        bring(window)
        spin(0.8)
        XCTAssertTrue(host.view.window === window)
        XCTAssertEqual(notes.ends, 0)
    }

    // MARK: - Out of sight

    func testTheContentHearsWhetherItCanBeSeen() throws {
        let notes = Notes()
        let window = RestingWindow(contentViewController: NSHostingController(rootView: Page(notes: notes).restsOffScreen()))
        window.isReleasedWhenClosed = false
        bring(window)
        spin(0.2)
        XCTAssertEqual(notes.seen, [true])
        see(false, window)
        see(true, window)
        XCTAssertEqual(notes.seen, [true, false, true])
        window.close()
        spin(0.8)
        XCTAssertEqual(notes.seen.last, false)
        bring(window)
        spin(0.2)
        XCTAssertEqual(notes.seen.last, true)
        window.miniaturize(nil)
        spin(1.5)
        try XCTSkipUnless(window.isMiniaturized, "no Dock to go to")
        XCTAssertEqual(notes.seen.last, false)
        window.makeKeyAndOrderFront(nil)
        spin(1)
        XCTAssertEqual(notes.seen.last, true)
    }

    /// The popover's content stays in its window between opens, so only this tells it to rest.
    func testAClosedPopoverRests() {
        let notes = Notes()
        let anchor = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 20, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false
        anchor.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        bring(anchor)
        let popover = NSPopover()
        popover.contentViewController = NSHostingController(rootView: Page(notes: notes).restsOffScreen())
        for _ in 0..<2 {
            popover.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
            spin(0.5)
            XCTAssertEqual(notes.seen.last, true)
            popover.close()
            spin(0.8)
            XCTAssertEqual(notes.seen.last, false)
        }
    }

    func testWhatMovesHoldsStillOutOfSight() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion is on: nothing moves")
        let moving: [(String, AnyView)] = [
            ("dots", AnyView(LanternDots())), ("skeleton", AnyView(LanternSkeleton(width: 60))), ("glow", AnyView(DiskArt(kind: .box, glow: true))),
            ("Garry", AnyView(GarrySprite(walking: true))),
        ]
        for (name, view) in moving {
            let window = RestingWindow(contentViewController: NSHostingController(rootView: view.frame(width: 200, height: 200).restsOffScreen()))
            window.isReleasedWhenClosed = false
            bring(window)
            spin(0.5)
            XCTAssertGreaterThan(changes(window), 2, "\(name) in sight")
            see(false, window)
            spin(0.5)
            XCTAssertEqual(changes(window), 0, "\(name) out of sight")
            see(true, window)
            XCTAssertGreaterThan(changes(window), 2, "\(name) back in sight")
            window.close()
        }
    }

    // MARK: - The app's window

    func testThePageLeftOpenComesBack() throws {
        let (shell, made) = shell()
        shell.show(.leaderboard)
        let first = try XCTUnwrap(shown())
        let content = try XCTUnwrap(first.contentViewController)
        XCTAssertEqual(shell.place, .leaderboard)

        shell.close()
        spin(0.8)
        XCTAssertNil(shown())
        XCTAssertNil(first.contentViewController)
        XCTAssertEqual(shell.place, .leaderboard)
        shell.show(.leaderboard)
        XCTAssertTrue(shown() === first)
        XCTAssertTrue(shown()?.contentViewController === content)

        shell.close()
        spin(0.8)
        shell.show(.crew(.overview))
        XCTAssertFalse(shown()?.contentViewController === content)
        XCTAssertEqual(made(), 3)
    }

    /// Nothing typed or made in Settings outlives the window: it can be a key.
    func testSettingsGoesWithTheWindow() {
        let (shell, made) = shell()
        weak var content: NSViewController?
        autoreleasepool {
            shell.show(.settings(.about))
            content = shown()?.contentViewController
            XCTAssertNotNil(content)
            spin(0.3)
            shell.close()
        }
        spin(1)
        XCTAssertNil(content)
        XCTAssertEqual(shell.place, .settings(.about))
        shell.show(.settings(.about))
        XCTAssertEqual(made(), 2)
        XCTAssertNotNil(shown()?.contentViewController)
    }

    func testAMinimisedWindowIsBroughtBackNotDoubled() throws {
        let (shell, made) = shell()
        shell.show(.leaderboard)
        let window = try XCTUnwrap(shown())
        window.miniaturize(nil)
        spin(1.5)
        try XCTSkipUnless(window.isMiniaturized, "no Dock to go to")
        shell.show(.crew(.overview))
        spin(1)
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertTrue(shown() === window)
        XCTAssertEqual(made(), 1)
    }

    /// Closing the window cancels its page's tasks; the boards are still read to the end, or the
    /// popover would say they are out of reach for the next few minutes.
    func testClosingDoesNotCutTheBoardsShort() throws {
        let keychain = KeychainService(serviceName: "com.lobsterone.mac.test.\(UUID().uuidString)")
        defer { try? keychain.deleteAll() }
        try keychain.saveTokens(idToken: "id", refreshToken: "refresh")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SlowServer.self]
        let service = DashboardService(keychain: keychain, session: URLSession(configuration: configuration))
        let window = RestingWindow(contentViewController: NSHostingController(rootView: LeaderboardView(service: service).frame(width: 600, height: 600)))
        window.isReleasedWhenClosed = false
        bring(window)
        spin(0.3)
        window.close()
        // The content is out after half a second; the answer comes a second after that.
        spin(3)
        XCTAssertNil(window.contentView)
        guard case .ready = service.state else { return XCTFail("\(service.state)") }
    }

    // MARK: - Helpers

    /// The app's window, off screen, with sample parts, and how many times Settings has been made.
    private func shell() -> (AppShellWindow, () -> Int) {
        let shell = AppShellWindow()
        let parts = IdleWindowCPUTests.parts()
        var made = 0
        var counted = parts
        counted.makeSettings = { made += 1; return parts.makeSettings() }
        shell.parts = { counted }
        shell.position = { [weak self] in
            $0.setFrameOrigin(CGPoint(x: -20000, y: -20000))
            self?.windows.append($0)
        }
        return (shell, { made })
    }

    private func shown() -> NSWindow? { windows.last { $0.isVisible } }

    private func bring(_ window: NSWindow) {
        window.setFrameOrigin(CGPoint(x: -20000, y: -20000))
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
    }

    private func see(_ seen: Bool, _ window: NSWindow) {
        visible = seen
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        spin(0.1)
    }

    private func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// How many times the window's picture changes in half a second.
    private func changes(_ window: NSWindow) -> Int {
        guard let layer = window.contentView?.layer else { return -1 }
        var (count, last) = (0, IdleWindowCPUTests.look(layer))
        let end = Date().addingTimeInterval(0.5)
        while Date() < end {
            spin(0.01)
            let now = IdleWindowCPUTests.look(layer)
            if now != last { (count, last) = (count + 1, now) }
        }
        return count
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let view = view as? T { return view }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }
}

@MainActor
private final class Notes {
    var starts = 0, ends = 0, beats = 0
    var seen: [Bool] = []
}

/// A page with something of everything a real one has: a list, a field, a task that keeps asking.
private struct Page: View {
    let notes: Notes
    @State private var text = ""
    @Environment(\.isOnScreen) private var onScreen

    var body: some View {
        VStack {
            TextField("A line", text: $text)
            ScrollView { VStack { ForEach(0..<100, id: \.self) { Text("Row \($0)") } } }
        }
        .frame(width: 300, height: 200)
        .onAppear { if notes.seen.isEmpty { notes.seen = [onScreen] } }
        .onChange(of: onScreen) { _, seen in notes.seen.append(seen) }
        .task {
            notes.starts += 1
            while !Task.isCancelled {
                notes.beats += 1
                try? await Task.sleep(for: .milliseconds(50))
            }
            notes.ends += 1
        }
    }
}

/// Answers every board with an empty one, after a second and a half.
private final class SlowServer: URLProtocol, @unchecked Sendable {
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }

    override func startLoading() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [self] in
            guard !stopped, let url = request.url else { return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"entries":[],"ranks":[]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
