import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Renders every setup screen to PNG files from a made-up Mac, at the window's size.
/// Runs only when SETUP_SHOTS names a folder. Nothing here writes outside a scratch folder.
@MainActor
final class SetupShotsTests: XCTestCase {
    private static func env() -> SetupGuide.Environment {
        var band = ClaudeCodeMod.State.notInstalled
        var tracked = Set<SetupGuide.Tool>([.claudeCode])
        var widgets = Set<WidgetKind>()
        return SetupGuide.Environment(
            defaults: UserDefaults(suiteName: "SetupShots-\(UUID().uuidString)")!,
            home: FileManager.default.temporaryDirectory.appendingPathComponent("SetupShots-\(UUID().uuidString)"),
            detectTools: { [.claudeCode: .init(installed: true, connected: true),
                            .codex: .init(installed: true, connected: tracked.contains(.codex)),
                            .mistralVibe: .init(installed: false, connected: false)] },
            connectTool: { tracked.insert($0) }, disconnectTool: { tracked.insert($0) }, previewSound: { _, _ in },
            awakeAvailable: { true }, otherAwakeApps: { [] },
            dictationEnabled: { false }, setDictationEnabled: { _ in },
            microphones: { [] }, systemMicrophoneName: { "MacBook Pro Microphone" },
            selectedMicrophone: { nil }, setMicrophone: { _ in },
            paceAlertsEnabled: { true }, setPaceAlertsEnabled: { _ in },
            notificationPermission: { .notAsked }, requestNotificationPermission: {},
            screensaverAvailable: { true }, screensaverInstalled: { false },
            screensaverStyle: { .standard }, setScreensaverStyle: { _ in }, installScreensaver: {},
            widgetsPlaced: { widgets }, placeWidget: { widgets = [.chase]; return widgets },
            awsConnected: { false }, claudeCodeMod: { band }, addClaudeCodeMod: { band = .installed(version: "1.0.0") }, previewsMove: false)
    }

    func testShots() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SETUP_SHOTS"] else { throw XCTSkip("SETUP_SHOTS not set") }
        _ = BrandFonts.registered
        let icon = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LobsterOne/LobsterOne/Assets.xcassets/AppIcon.appiconset")
        if let file = try FileManager.default.contentsOfDirectory(at: icon, includingPropertiesForKeys: nil).last(where: { $0.pathExtension == "png" }) {
            NSApplication.shared.applicationIconImage = NSImage(contentsOf: file)
        }
        // Asks macOS for nothing: every answer is made up.
        let dictation = DictationController(system: .init(
            availability: { .available }, microphone: { .notAsked }, requestMicrophone: { .notAsked },
            accessibility: { false }, promptAccessibility: {}, paste: { _ in fatalError("not used") }))
        dictation.start()
        for dark in [false, true] {
            // Signed in from the start.
            let welcome = SetupGuide(env: Self.env())
            await shot("a00-welcome", SetupWizard(guide: welcome, onFinish: { _ in }), folder, dark: dark)
            let signedIn = SetupGuide(env: Self.env(), startAt: .tools)
            await signedIn.detectTools()
            await walk(signedIn, "a", dictation, folder, dark: dark)
            // Sign-in skipped.
            let skipped = SetupGuide(env: Self.env())
            await skipped.detectTools()
            skipped.skipSignIn()
            await walk(skipped, "b", dictation, folder, dark: dark)
        }
        // The screensaver edition, then signing in to it later.
        for dark in [false, true] {
            let focused = SetupGuide(env: Self.env(), focus: [.screensaver])
            await shot("d1-welcome", SetupWizard(guide: focused, onFinish: { _ in }), folder, dark: dark)
            focused.startFocused()
            await walk(focused, "d", dictation, folder, dark: dark)
        }
        await shot("d9-unlock-later", SetupWizard(guide: SetupGuide(env: Self.env(), startAt: .account, signedIn: false, focus: [.screensaver]),
                                                  onFinish: { _ in }), folder)
        // The states in between.
        let states: [(String, SetupStep)] = [
            ("c1-signing-in", .signingIn),
            ("c2-error", .error(message: AuthError.tokenExchangeFailed.errorDescription!)),
            ("c3-back-again", .complete(email: "you@example.com", planTier: "max5")),
        ]
        for (name, state) in states {
            await shot(name, SetupWizard(guide: SetupGuide(env: Self.env()), signIn: state, onFinish: { _ in }), folder)
        }
        await shot("c4-sign-in-later", SetupWizard(guide: SetupGuide(env: Self.env(), startAt: .account), onFinish: { _ in }), folder)
        let dictating = SetupGuide(env: Self.env(), startAt: .dictation)
        dictating.dictationOn = true
        await shot("c5-dictation-on", SetupWizard(guide: dictating, dictation: dictation, onFinish: { _ in }), folder)
        var notChosen = Self.env()
        var installed = false
        notChosen.screensaverInstalled = { installed }
        notChosen.installScreensaver = { installed = true }
        notChosen.screensaverChosen = { false }
        let picking = SetupGuide(env: notChosen, startAt: .screensaver)
        await picking.confirm()
        await shot("c6-choose-screensaver", SetupWizard(guide: picking, onFinish: { _ in }), folder)
        await picking.confirm()
        picking.skip()
        await shot("c7-done-not-chosen", SetupWizard(guide: picking, onFinish: { _ in }), folder)
    }

    /// Every screen from where the guide is, taking each offer but the screensaver.
    private func walk(_ guide: SetupGuide, _ prefix: String, _ dictation: DictationController, _ folder: String, dark: Bool) async {
        while true {
            if guide.step == .claudeCode { await guide.refreshClaudeCodeMod() }
            let name = String(format: "%@%02d-%@", prefix, guide.stepNumber, "\(guide.step)")
            await shot(name, SetupWizard(guide: guide, dictation: dictation, onFinish: { _ in }), folder, dark: dark)
            let step = guide.step
            if step == .done { return }
            if guide.step.isSignIn || guide.step == .screensaver || guide.step == .aws { guide.skip() } else { await guide.confirm() }
            if step == .widgets {
                // The first press goes to the desktop; the screen then says what was added.
                for _ in 0..<50 where guide.widgetsPlaced.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
                await shot(name + "-added", SetupWizard(guide: guide, dictation: dictation, onFinish: { _ in }), folder, dark: dark)
                await guide.confirm()
            }
            guard guide.step != step else { return XCTFail("\(step) didn't move on: \(guide.problem ?? "no reason given")") }
        }
    }

    private func shot<V: View>(_ name: String, _ view: V, _ folder: String, dark: Bool = false) async {
        let size = SetupWizard.size
        let host = NSHostingView(rootView: view)
        let window = ActiveWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + (dark ? "-dark" : "") + ".png"))
        window.orderOut(nil)
    }
}

/// Draws its controls as the front window does, without taking the keyboard from anyone.
private final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    @objc(hasMainAppearance) var hasMainAppearance: Bool { true }
}
