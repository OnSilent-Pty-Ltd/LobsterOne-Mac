import AppKit
import SwiftUI
import WidgetKit

/// The Widgets page: what the desktop widgets are, and how to get one. macOS gives an app no way
/// to add a widget or open its gallery, so the page shows them, clears the way to the desktop,
/// and says the one step that is left.
struct WidgetsView: View {
    /// Widgets show an account's crew, so without one the page's action is to sign in.
    let signedIn: Bool
    var signIn: () -> Void = {}
    /// Which are on the desktop or in Notification Center now. Passed in by the render test.
    var readPlaced: () async -> Set<WidgetKind> = WidgetFeed.placed
    @State private var placed: Set<WidgetKind> = []

    init(signedIn: Bool, signIn: @escaping () -> Void = {}, placed: Set<WidgetKind> = [],
         readPlaced: @escaping () async -> Set<WidgetKind> = WidgetFeed.placed) {
        self.signedIn = signedIn
        self.signIn = signIn
        self.readPlaced = readPlaced
        _placed = State(initialValue: placed)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DashboardHeader(overline: "WIDGETS", top: "Your crew,", accent: "on your desktop.",
                                detail: "Who\u{2019}s ahead, who\u{2019}s coding and who cheered, without opening a thing.")
                VStack(alignment: .leading, spacing: 10) {
                    WidgetsDesktop()
                    LanternSectionHeader(title: "How to add one").padding(.top, 14)
                    steps
                    LanternSectionHeader(title: "All seven").padding(.top, 14)
                    list
                }
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 20)
                .padding(.bottom, LanternPage.bottom)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .lanternActionBar(signedIn ? "Then Control-click it and choose Edit Widgets. This window comes back once you\u{2019}ve added one."
                                   : "Widgets show the people you follow, so they need an account. It\u{2019}s free.") {
            if signedIn {
                LanternButton(title: "Show my desktop", cta: true) {
                    Task { placed = await WidgetPlacing.run(.current()) }
                }
            } else {
                LanternButton(title: "Sign in", cta: true, action: signIn)
            }
        }
        .task { placed = await readPlaced() }
        // Back from the desktop, where one may just have been added.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { placed = await readPlaced() }
        }
    }

    // MARK: How

    private var steps: some View {
        HStack(alignment: .top, spacing: 0) {
            step(1, "Control-click the desktop", "Anywhere empty.")
            rule
            step(2, "Choose Edit Widgets", "The gallery opens.")
            rule
            step(3, "Search for LobsterOne", "Drag one where you want it.")
        }
        .padding(.vertical, 16)
        .fixedSize(horizontal: false, vertical: true)
        .lanternGroup()
    }

    private var rule: some View { Rectangle().fill(LanternPalette.cardLine).frame(width: 1) }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(n)")
                .font(BrandFonts.sans(20, weight: .heavy))
                .foregroundStyle(PopoverPalette.brand)
            Text(title)
                .font(BrandFonts.sans(14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(LanternPalette.text)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Which

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(WidgetKind.allCases.enumerated()), id: \.element) { i, kind in
                if i > 0 { Rectangle().fill(LanternPalette.cardLine).frame(height: 1).padding(.leading, 56) }
                LanternRow(icon: kind.symbol, title: kind.title, detail: kind.about) {
                    if placed.contains(kind) {
                        LanternTag(text: "ADDED", good: true)
                    } else {
                        Text(kind.sizesText)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .fixedSize()
                    }
                }
            }
        }
        .lanternGroup()
    }
}

/// The page in the window, following whether anyone is signed in.
struct WidgetsPage: View {
    @ObservedObject var service: DashboardService
    let signIn: () -> Void

    var body: some View { WidgetsView(signedIn: !service.boardsNeedSignIn, signIn: signIn) }
}

/// Three of the widgets as they sit on a desktop, with made-up people in them.
struct WidgetsDesktop: View {
    /// Drawn at their real size, then brought down together, so they keep their proportions.
    private static let size = CGSize(width: 704 + 56, height: 344 + 56)
    /// Mid-afternoon whatever the hour, so the day has a shape.
    private let sample = WidgetSnapshot.sample(at: Calendar.current.date(bySettingHour: 14, minute: 47, second: 0, of: Date()) ?? Date())

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / Self.size.width
            HStack(alignment: .top, spacing: 16) {
                tile(.chase, .large, 344, 344)
                VStack(spacing: 16) {
                    tile(.codingNow, .medium, 344, 164)
                    tile(.moment, .medium, 344, 164)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .background(Color(widget: 0x3F7D66))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottomTrailing) {
            Text("SAMPLE PEOPLE")
                .font(BrandFonts.mono(9, weight: .medium)).tracking(0.8)
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 14).padding(.bottom, 5)
        }
        // Pictures of widgets, not widgets: nothing in them can be pressed.
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: The Chase, Coding now and Moments on a desktop, with sample people")
    }

    private func tile(_ kind: WidgetKind, _ size: WidgetTile.Size, _ width: CGFloat, _ height: CGFloat) -> some View {
        WidgetTile(kind: kind, size: size, snapshot: sample, date: sample.updatedAt, faces: nil)
            .environment(\.colorScheme, .light)
            .frame(width: width, height: height)
            .background(WidgetLook(dark: false, flat: false).ground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 9, y: 5)
    }
}

/// Clears the way to the desktop for someone adding a widget, and brings our window back after.
/// It has no Dock icon to come back by, so it must not be left behind.
@MainActor
enum WidgetPlacing {
    /// Everything outside this file it needs, so a test can stand in for the Mac.
    struct Desk {
        var placed: () async -> Set<WidgetKind> = WidgetFeed.placed
        /// Slides every window aside, as F11 does; the same again brings them back.
        var toggle: () -> Void = showDesktop
        /// Whether the window the person came from can be seen.
        var isVisible: @MainActor () -> Bool
        var comeForward: @MainActor () -> Void
        var wait: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

        /// For the window the person is in now.
        @MainActor
        static func current() -> Desk {
            let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
            return Desk(isVisible: { window.map { isOnScreen($0) } ?? true },
                        comeForward: {
                            NSApp.activate()
                            // Closed while they were on the desktop: it stays closed.
                            if (window as? RestingWindow)?.isOpen != false { window?.makeKeyAndOrderFront(nil) }
                        })
        }
    }

    /// How long someone may look around before the window returns by itself.
    private static let patience = 80

    /// Shows the desktop, waits for a widget of ours to be added, and comes back. Answers with
    /// what is placed by then.
    @discardableResult
    static func run(_ desk: Desk) async -> Set<WidgetKind> {
        let before = await desk.placed()
        // macOS can ignore the first one when the window has only just opened. The second waits until
        // it is clear the first did nothing, or it would undo it.
        for _ in 0..<2 where desk.isVisible() {
            desk.toggle()
            for _ in 0..<8 where desk.isVisible() { await desk.wait(.milliseconds(300)) }
        }
        var now = before
        for _ in 0..<patience {
            // They came back on their own: nothing left to do.
            if desk.isVisible() { return await desk.placed() }
            now = await desk.placed()
            if !now.isSubset(of: before) {
                // A moment to see it land.
                await desk.wait(.seconds(3))
                break
            }
            await desk.wait(.milliseconds(1500))
        }
        if !desk.isVisible() {
            desk.toggle()
            await desk.wait(.milliseconds(600))
        }
        desk.comeForward()
        return now
    }

    nonisolated static func showDesktop() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["1"]
        configuration.activates = false
        // The argument is only read by a fresh start of it.
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                           configuration: configuration) { _, error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in DebugLog.shared.log("Widgets: the desktop could not be shown: \(message)") }
        }
    }

    /// Windows slid aside still count as visible to AppKit, so this looks at where macOS has it.
    private static func isOnScreen(_ window: NSWindow) -> Bool {
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let ours = listed.first(where: { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }),
              let bounds = (ours[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
              let main = NSScreen.screens.first else { return false }
        return NSScreen.screens.contains { screen in
            // Window bounds count down from the top of the first screen.
            let frame = CGRect(x: screen.frame.minX, y: main.frame.maxY - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
            let seen = frame.intersection(bounds)
            return !seen.isNull && seen.width * seen.height > bounds.width * bounds.height * 0.3
        }
    }
}
