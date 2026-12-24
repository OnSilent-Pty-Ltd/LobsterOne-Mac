import Foundation
import Testing
@testable import LobsterOne

/// Stands in for the Mac: records what the guide asks of it and keeps the state those calls change.
@MainActor
private final class FakeMac {
    let defaults = UserDefaults(suiteName: "SetupGuideTests-\(UUID().uuidString)")!
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("SetupGuideTests-\(UUID().uuidString)")
    var tools: [SetupGuide.Tool: SetupGuide.ToolPresence] = [
        .claudeCode: .init(installed: true, connected: true),
        .codex: .init(installed: true, connected: false),
        .mistralVibe: .init(installed: false, connected: false),
    ]
    var connectError: Error?
    var dictation = false
    var microphone: String?
    var paceAlerts = true
    var awakeAvailable = false
    var awake = false
    var awakeMinutes = 10
    var permission: PaceNotifier.Permission = .notAsked
    var screensaverInstalled = false
    var screensaverChosen = true
    var style = ScreensaverStyle.standard
    var band: ClaudeCodeMod.State = .notInstalled
    var bandError: Error?
    var widgets: Set<WidgetKind> = []
    /// What is on the desktop by the time the person comes back from it.
    var widgetsAfter: Set<WidgetKind> = []
    var calls: [String] = []

    init() {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    var env: SetupGuide.Environment {
        SetupGuide.Environment(
            defaults: defaults,
            home: home,
            detectTools: { self.tools },
            connectTool: { tool in
                self.calls.append("connect \(tool.rawValue)")
                if let error = self.connectError { throw error }
            },
            disconnectTool: { self.calls.append("disconnect \($0.rawValue)") },
            previewSound: { _, _ in self.calls.append("preview") },
            awakeAvailable: { self.awakeAvailable },
            awakeEnabled: { self.awake },
            awakeQuietMinutes: { self.awakeMinutes },
            setAwake: { on, minutes in
                self.awake = on
                self.awakeMinutes = minutes
                self.calls.append("awake \(on) \(minutes)")
            },
            dictationEnabled: { self.dictation },
            setDictationEnabled: { self.dictation = $0; self.calls.append("dictation \($0)") },
            microphones: { [] },
            systemMicrophoneName: { nil },
            selectedMicrophone: { self.microphone },
            setMicrophone: { self.microphone = $0; self.calls.append("microphone \($0 ?? "default")") },
            paceAlertsEnabled: { self.paceAlerts },
            setPaceAlertsEnabled: { self.paceAlerts = $0; self.calls.append("alerts \($0)") },
            notificationPermission: { self.permission },
            requestNotificationPermission: { self.calls.append("ask"); self.permission = .allowed },
            screensaverAvailable: { true },
            screensaverInstalled: { self.screensaverInstalled },
            screensaverStyle: { self.style },
            setScreensaverStyle: { self.style = $0; self.calls.append("style \($0.rawValue)") },
            installScreensaver: { self.screensaverInstalled = true; self.calls.append("install") },
            screensaverChosen: { self.screensaverChosen },
            openScreensaverPicker: { self.calls.append("picker") },
            widgetsPlaced: { self.widgets },
            placeWidget: { self.calls.append("desktop"); self.widgets = self.widgetsAfter; return self.widgets },
            awsConnected: { false },
            claudeCodeMod: { self.band },
            addClaudeCodeMod: {
                self.calls.append("add band")
                if let error = self.bandError { throw error }
                self.band = .installed(version: "0.8.0")
            })
    }

    /// A guide already past sign-in, on the given step, with the tools found.
    func guide(at step: SetupGuide.Step) async -> SetupGuide {
        let guide = SetupGuide(env: env, startAt: .tools)
        await guide.detectTools()
        while guide.step < step { guide.skip() }
        return guide
    }

    var claudeSettings: URL { home.appendingPathComponent(".claude/settings.json") }
}

@MainActor @Test func setupGuideTracksWhatIsInstalledByDefault() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .tools)
    #expect(guide.tracked == [.claudeCode, .codex])
    #expect(mac.calls.isEmpty)
}

@MainActor @Test func setupGuideToolsAreConnectedAndDisconnectedOnceOnConfirm() async {
    let mac = FakeMac()
    mac.tools[.codex] = .init(installed: true, connected: false)
    let guide = await mac.guide(at: .tools)
    guide.tracked = [.codex]
    await guide.confirm()
    #expect(mac.calls == ["disconnect claude-code", "connect codex"])
    #expect(guide.step == .claudeCode)
    #expect(guide.outcomes[.tools] == .on("Codex"))

    // Back and confirm again: already as chosen, so nothing more happens.
    guide.back()
    await guide.confirm()
    #expect(mac.calls == ["disconnect claude-code", "connect codex"])
}

@MainActor @Test func setupGuideStaysOnToolsWhenAConnectionFails() async {
    let mac = FakeMac()
    mac.connectError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "offline"])
    let guide = await mac.guide(at: .tools)
    await guide.confirm()
    #expect(guide.step == .tools)
    #expect(guide.problem?.contains("Codex: offline") == true)
}

@MainActor @Test func setupGuideSoundsWriteHooksOnlyOnConfirmAndOnlyOnce() async throws {
    let mac = FakeMac()
    let guide = await mac.guide(at: .sounds)
    #expect(guide.packID == "garry")
    guide.choosePack("redalert")
    #expect(mac.calls == ["preview"])
    #expect(!FileManager.default.fileExists(atPath: mac.claudeSettings.path))

    await guide.confirm()
    let settings = SoundCueSettings.load(mac.defaults)
    #expect(settings.enabled)
    #expect(settings.pack?.id == "redalert")
    #expect(settings.tools == [.claude, .codex])
    let written = try String(contentsOf: mac.claudeSettings, encoding: .utf8)
    #expect(written.contains(SoundCueInstaller.marker))

    guide.back()
    let modified = try FileManager.default.attributesOfItem(atPath: mac.claudeSettings.path)[.modificationDate] as? Date
    await guide.confirm()
    let after = try FileManager.default.attributesOfItem(atPath: mac.claudeSettings.path)[.modificationDate] as? Date
    #expect(modified == after)
}

@MainActor @Test func setupGuideNoSoundsOnANewMacWritesNothing() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .sounds)
    guide.choosePack(nil)
    await guide.confirm()
    #expect(mac.defaults.object(forKey: SoundCueSettings.defaultsKey) == nil)
    #expect(!FileManager.default.fileExists(atPath: mac.claudeSettings.path))
    #expect(guide.outcomes[.sounds] == .off("No sounds"))
}

@MainActor @Test func setupGuideNotNowChangesNothing() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .tools)
    while guide.step < .done { guide.skip() }
    #expect(mac.calls.isEmpty)
    #expect(mac.defaults.object(forKey: SoundCueSettings.defaultsKey) == nil)
    #expect(guide.outcomes.values.allSatisfy { $0 == .skipped })
    #expect(!guide.wantsAWS)
}

@MainActor @Test func setupGuideDictationAppliesThroughTheControllerOnce() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .dictation)
    guide.dictationOn = true
    guide.microphoneUID = "usb-mic"
    #expect(mac.calls.isEmpty)
    await guide.confirm()
    #expect(mac.calls == ["microphone usb-mic", "dictation true"])
    guide.back()
    await guide.confirm()
    #expect(mac.calls == ["microphone usb-mic", "dictation true"])
}

@MainActor @Test func setupGuideAlertsAskMacOSOnlyWhenConfirmed() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .alerts)
    #expect(!mac.calls.contains("ask"))
    await guide.confirm()
    #expect(mac.calls == ["ask"])
    #expect(guide.outcomes[.alerts] == .on("On"))

    // Off: saved, and macOS isn't asked again.
    guide.back()
    guide.paceAlertsOn = false
    await guide.confirm()
    #expect(mac.calls == ["ask", "alerts false"])
}

@MainActor @Test func setupGuideScreensaverInstallsOnceWithTheChosenDesign() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .screensaver)
    guide.screensaverStyle = .leaderboard
    await guide.confirm()
    #expect(mac.calls == ["style leaderboard", "install"])
    guide.back()
    await guide.confirm()
    #expect(mac.calls == ["style leaderboard", "install"])
}

@MainActor @Test func setupGuideStaysToSayHowToChooseTheScreensaver() async {
    let mac = FakeMac()
    mac.screensaverChosen = false
    let guide = await mac.guide(at: .screensaver)
    await guide.confirm()
    #expect(guide.step == .screensaver)
    #expect(guide.isPickingScreensaver)
    #expect(guide.outcomes[.screensaver] == .off("Installed, not chosen in macOS yet"))

    // The second press moves on, and doesn't claim it's in use.
    await guide.confirm()
    #expect(guide.step == .widgets)
    #expect(!guide.isPickingScreensaver)
    #expect(guide.outcomes[.screensaver] == .off("Installed, not chosen in macOS yet"))
    #expect(mac.calls.filter { $0 == "install" }.count == 1)

    // Chosen in System Settings meanwhile: the last screen says so.
    mac.screensaverChosen = true
    guide.skip()
    guide.skip()
    #expect(guide.step == .done)
    #expect(guide.outcomes[.screensaver] == .on(guide.screensaverStyle.title))
}

@MainActor @Test func setupGuideOpensThePickerForAScreensaverInstalledBefore() async {
    let mac = FakeMac()
    mac.screensaverInstalled = true
    mac.screensaverChosen = false
    let guide = await mac.guide(at: .screensaver)
    await guide.confirm()
    #expect(guide.isPickingScreensaver)
    #expect(mac.calls == ["picker"])
    await guide.confirm()
    #expect(guide.step == .widgets)
    #expect(mac.calls == ["picker"])
}

@MainActor @Test func setupGuideAWSOpensSettingsOnlyWhenAskedFor() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .aws)
    await guide.confirm()
    #expect(guide.wantsAWS)
    guide.back()
    guide.skip()
    #expect(!guide.wantsAWS)
}

@MainActor @Test func setupGuideShowsOnlyOnAMacThatHasNotBeenSetUp() {
    let fresh = UserDefaults(suiteName: "SetupGuideTests-\(UUID().uuidString)")!
    #expect(SetupGuide.shouldShowAfterSignIn(fresh))

    // Someone signed in when this version first launches already uses the app.
    let existing = UserDefaults(suiteName: "SetupGuideTests-\(UUID().uuidString)")!
    SetupGuide.noteLaunch(signedIn: true, defaults: existing)
    #expect(!SetupGuide.shouldShowAfterSignIn(existing))

    let signedOut = UserDefaults(suiteName: "SetupGuideTests-\(UUID().uuidString)")!
    SetupGuide.noteLaunch(signedIn: false, defaults: signedOut)
    #expect(SetupGuide.shouldShowAfterSignIn(signedOut))

    // Signed out at the update, but with settings of their own.
    signedOut.set(false, forKey: PaceNotifier.enabledKey)
    #expect(!SetupGuide.shouldShowAfterSignIn(signedOut))
}

@MainActor @Test func setupGuideIsSeenOnceItBeginsSoASecondSignInSkipsIt() {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env)
    #expect(SetupGuide.shouldShowAfterSignIn(mac.defaults))
    guide.begin()
    #expect(guide.step == .tools)
    #expect(!SetupGuide.shouldShowAfterSignIn(mac.defaults))
}

@Test func configServiceFindsClaudeCodeByItsFolder() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("SetupGuideTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    #expect(ConfigService(homeDirectory: home).isClaudeCodeInstalled())
}

@MainActor @Test func setupGuideLeavesStayAwakeOutWhereItCannotWork() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .sounds)
    #expect(!guide.steps.contains(.awake))
    guide.skip()
    #expect(guide.step == .dictation)
    guide.back()
    #expect(guide.step == .sounds)
    #expect(guide.steps == [.tools, .claudeCode, .sounds, .dictation, .alerts, .screensaver, .widgets, .aws, .done])
}

@MainActor @Test func setupGuideTurnsStayAwakeOnOnceWithTheChosenWait() async {
    let mac = FakeMac()
    mac.awakeAvailable = true
    let guide = await mac.guide(at: .awake)
    #expect(guide.step == .awake)
    #expect(guide.awakeOn)
    #expect(mac.calls.isEmpty)

    guide.awakeQuietMinutes = 30
    await guide.confirm()
    #expect(mac.calls == ["awake true 30"])
    #expect(guide.outcomes[.awake] == .on("While agents work, then 30 minutes"))
    #expect(guide.step == .dictation)

    // Confirming the same choice again changes nothing.
    guide.back()
    await guide.confirm()
    #expect(mac.calls == ["awake true 30"])

    // Not now leaves it as it was.
    guide.back()
    guide.awakeOn = false
    guide.skip()
    #expect(mac.awake)
    #expect(guide.outcomes[.awake] == .skipped)
}

@Test func otherKeepAwakeAppsAreFoundByTheirIdentifiersOnly() {
    let found = AwakeOtherApps.named([
        (bundleID: "info.marcel-dierkes.KeepingYouAwake", name: "KeepingYouAwake"),
        (bundleID: "com.apple.Safari", name: "Amphetamine"),
        (bundleID: "com.if.Amphetamine", name: "Amphetamine"),
        (bundleID: nil, name: "Lungo"),
    ])
    #expect(found == ["Amphetamine", "KeepingYouAwake"])
}

@Test func namesOfOtherAppsAreShortenedPastTwo() {
    #expect(AwakeFormat.names([]) == "")
    #expect(AwakeFormat.names(["Amphetamine"]) == "Amphetamine")
    #expect(AwakeFormat.names(["Amphetamine", "Claude"]) == "Amphetamine and Claude")
    #expect(AwakeFormat.names(["Amphetamine", "Claude", "Zoom"]) == "Amphetamine and 2 others")
}

@MainActor @Test func setupGuideAddsTheClaudeCodeBandOnConfirm() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .claudeCode)
    await guide.refreshClaudeCodeMod()
    #expect(guide.claudeCodeMod == .notInstalled)

    await guide.confirm()

    #expect(mac.calls == ["add band"])
    #expect(guide.outcomes[.claudeCode] == .on("Band added"))
    #expect(guide.step == .sounds)
}

@MainActor @Test func setupGuideKeepsTheClaudeCodeStepWhenClaudeCodeRefuses() async {
    let mac = FakeMac()
    mac.bandError = ClaudeCodeMod.Failure.claudeSaid("Plugins are disabled by your organization's policy")
    let guide = await mac.guide(at: .claudeCode)

    await guide.confirm()

    #expect(guide.step == .claudeCode)
    #expect(guide.problem == "Claude Code said: Plugins are disabled by your organization's policy")
    #expect(guide.outcomes[.claudeCode] == nil)
}

@MainActor @Test func setupGuideMovesOnWithoutClaudeCode() async {
    let mac = FakeMac()
    mac.band = .claudeMissing
    let guide = await mac.guide(at: .claudeCode)

    await guide.confirm()

    #expect(mac.calls.isEmpty)
    #expect(guide.outcomes[.claudeCode] == .off("Claude Code not found"))
    #expect(guide.step == .sounds)
}

@MainActor @Test func setupGuideNotNowLeavesClaudeCodeAlone() async {
    let mac = FakeMac()
    let guide = await mac.guide(at: .claudeCode)

    guide.skip()

    #expect(mac.calls.isEmpty)
    #expect(guide.outcomes[.claudeCode] == .skipped)
}

@MainActor @Test func setupGuideWithoutAnAccountOffersEverythingThatNeedsNoneThenAsksAgain() {
    let mac = FakeMac()
    mac.awakeAvailable = true
    let guide = SetupGuide(env: mac.env)
    guide.skipSignIn()
    var seen: [SetupGuide.Step] = []
    while guide.step != .done {
        seen.append(guide.step)
        guide.skip()
    }
    #expect(seen == [.claudeCode, .sounds, .awake, .dictation, .screensaver, .aws, .account])
    #expect(!guide.hasAccount)
    // Nothing that needs an account was touched.
    #expect(mac.calls.isEmpty)
}

@MainActor @Test func setupGuideGoesOnToToolsAndAlertsWhenTheSecondAskIsTaken() {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env)
    guide.skipSignIn()
    while guide.step != .account { guide.skip() }
    guide.begin()
    #expect(guide.step == .tools)
    // Signed in: no way back to the offer.
    #expect(!guide.canGoBack)
    guide.skip()
    #expect(guide.step == .alerts)
    guide.skip()
    // Widgets show the people you follow, so they wait for the account too.
    #expect(guide.step == .widgets)
    guide.skip()
    #expect(guide.step == .done)
    #expect(!SetupGuide.skippedSignIn(mac.defaults))
}

@MainActor @Test func setupGuideGoingBackToSignInWalksTheWholeGuide() {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env)
    guide.skipSignIn()
    #expect(guide.canGoBack)
    guide.back()
    #expect(guide.step == .signIn)
    // Skipping a second time still leads on, though the guide now counts as seen.
    #expect(guide.skipLeadsOn)
    guide.begin()
    #expect(guide.step == .tools)
    #expect(guide.steps.contains(.sounds))
    #expect(!guide.steps.contains(.account))
}

@MainActor @Test func setupGuideSigningInLaterShowsOnlyWhatTheAccountAdds() {
    let mac = FakeMac()
    let first = SetupGuide(env: mac.env)
    first.skipSignIn()

    let later = SetupGuide(env: mac.env, startAt: .account)
    #expect(!later.skipLeadsOn)
    #expect(SetupGuide.shouldShowAfterSignIn(mac.defaults))
    later.begin()
    #expect(later.steps == [.account, .tools, .alerts, .widgets, .done])
    #expect(later.step == .tools)
}

@MainActor @Test func setupWindowStaysAwayAtLaunchOnceSignInIsSkipped() {
    let mac = FakeMac()
    #expect(SetupGuide.shouldShowAtLaunch(signedIn: false, defaults: mac.defaults))
    #expect(!SetupGuide.shouldShowAtLaunch(signedIn: true, defaults: mac.defaults))
    SetupGuide(env: mac.env).skipSignIn()
    #expect(!SetupGuide.shouldShowAtLaunch(signedIn: false, defaults: mac.defaults))
}

@MainActor @Test func setupSkippedOnAMacAlreadySetUpLeadsNowhere() {
    let mac = FakeMac()
    SetupGuide.markSeen(mac.defaults)
    let guide = SetupGuide(env: mac.env)
    #expect(!guide.skipLeadsOn)
    guide.skipSignIn()
    #expect(guide.step == .signIn)
}

// MARK: Focused editions

@MainActor @Test func focusedGuideIsItsFeatureThenTheAccount() async {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env, focus: [.screensaver])
    #expect(guide.steps == [.signIn, .screensaver, .account, .done])
    guide.startFocused()
    #expect(guide.step == .screensaver)
    #expect(!SetupGuide.shouldShowAtLaunch(signedIn: false, defaults: mac.defaults))
    await guide.confirm()
    #expect(mac.calls == ["install"])
    #expect(guide.step == .account)
    #expect(guide.skipLeadsOn)
    guide.skip()
    #expect(guide.step == .done)
}

@MainActor @Test func signingInFromAFocusedGuideGoesThroughEverythingElse() async {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env, focus: [.screensaver])
    guide.startFocused()
    await guide.confirm()
    guide.begin()
    #expect(guide.step == .tools)
    #expect(guide.steps.filter { !$0.isSignIn } == [.tools, .claudeCode, .sounds, .dictation, .alerts, .widgets, .aws, .done])
    #expect(!guide.canGoBack)
    while guide.step != .done {
        let step = guide.step
        guide.skip()
        #expect(guide.step > step)
    }
}

@MainActor @Test func signingInOnTheFocusedFirstScreenStillOffersItsFeature() async {
    let mac = FakeMac()
    let guide = SetupGuide(env: mac.env, focus: [.screensaver])
    guide.begin()
    #expect(guide.steps.contains(.screensaver))
    while guide.step != .screensaver { guide.skip() }
    // Installing it mid-way doesn't take the screen away from under the person.
    await guide.confirm()
    #expect(guide.step == .widgets)
}

@MainActor @Test func signingInLaterFromAFocusedEditionGoesThroughEverythingElse() async {
    let mac = FakeMac()
    mac.screensaverInstalled = true
    SetupGuide.markSeen(mac.defaults)
    mac.defaults.set(true, forKey: SetupGuide.skippedSignInKey)
    let guide = SetupGuide(env: mac.env, startAt: .account, signedIn: false, focus: [.screensaver])
    guide.begin()
    #expect(guide.step == .tools)
    #expect(guide.steps == [.account, .tools, .claudeCode, .sounds, .dictation, .alerts, .widgets, .aws, .done])
}

@MainActor @Test func setupGuideShowsTheDesktopThenWaitsForTheWidget() async throws {
    let mac = FakeMac()
    mac.widgetsAfter = [.chase]
    let guide = await mac.guide(at: .widgets)
    await guide.confirm()
    // The screen stays while the person is on the desktop.
    #expect(guide.step == .widgets)
    for _ in 0..<50 where guide.widgetsPlaced.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(mac.calls == ["desktop"])
    #expect(!guide.isPlacingWidget)
    await guide.confirm()
    #expect(guide.step == .aws)
    #expect(guide.outcomes[.widgets] == .on("The Chase"))
}

@MainActor @Test func setupGuideMovesOnWithoutAWidget() async throws {
    let mac = FakeMac()
    let guide = await mac.guide(at: .widgets)
    await guide.confirm()
    for _ in 0..<50 where mac.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(guide.isPlacingWidget)
    await guide.confirm()
    #expect(guide.step == .aws)
    #expect(guide.outcomes[.widgets] == .off("Not added yet"))

    // One already there needs no trip to the desktop.
    let other = FakeMac()
    other.widgets = [.day, .kudos]
    let again = await other.guide(at: .widgets)
    await again.confirm()
    #expect(other.calls.isEmpty)
    #expect(again.outcomes[.widgets] == .on("Kudos and Your day"))
}

/// A desktop that slides windows aside on each toggle, for `WidgetPlacing`.
@MainActor private final class FakeDesk {
    var visible = true
    /// Toggles macOS ignores before it starts listening.
    var deaf = 0
    var toggles = 0
    var forward = 0
    var waits = 0
    var placed: Set<WidgetKind> = [.day]
    /// Runs before each wait, to play the person's part.
    var onWait: (FakeDesk) -> Void = { _ in }

    var desk: WidgetPlacing.Desk {
        .init(placed: { self.placed },
              toggle: { self.toggles += 1; if self.deaf > 0 { self.deaf -= 1 } else { self.visible.toggle() } },
              isVisible: { self.visible }, comeForward: { self.forward += 1 },
              wait: { _ in self.waits += 1; self.onWait(self) })
    }
}

@MainActor @Test func placingAWidgetBringsTheWindowBack() async {
    let desk = FakeDesk()
    desk.onWait = { if $0.waits == 4 { $0.placed.insert(.chase) } }
    let placed = await WidgetPlacing.run(desk.desk)
    #expect(placed == [.day, .chase])
    #expect(desk.visible)
    #expect(desk.toggles == 2)
    #expect(desk.forward == 1)
}

@MainActor @Test func placingAWidgetAsksAgainWhenMacOSIgnoresTheFirst() async {
    let desk = FakeDesk()
    desk.deaf = 1
    desk.onWait = { if $0.waits == 5 { $0.placed.insert(.chase) } }
    await WidgetPlacing.run(desk.desk)
    #expect(desk.toggles == 3)
    #expect(desk.visible)
}

@MainActor @Test func theWindowIsNeverLeftBehind() async {
    // Nothing added: it returns by itself.
    let idle = FakeDesk()
    #expect(await WidgetPlacing.run(idle.desk) == [.day])
    #expect(idle.visible)
    // They come back on their own: it must not slide away again.
    let back = FakeDesk()
    back.onWait = { if $0.waits == 3 { $0.visible = true } }
    await WidgetPlacing.run(back.desk)
    #expect(back.visible)
    #expect(back.toggles == 1)
}
