import Combine
import Foundation

/// The first-run guide: one optional feature per screen, each with a default and a way to leave
/// it for later. Holds what the person picks and applies each pick, when they confirm that
/// screen, through the same calls Settings makes. "Skip" changes nothing.
///
/// Signing in comes first but can be skipped. Someone who skips it sets up everything that works
/// without an account, then is asked once more, with what the account adds.
@MainActor
final class SetupGuide: ObservableObject {
    enum Step: Int, CaseIterable, Comparable {
        case signIn, tools, claudeCode, sounds, awake, dictation, alerts, screensaver, widgets, aws, account, done

        static func < (lhs: Step, rhs: Step) -> Bool { lhs.rawValue < rhs.rawValue }

        /// Works only signed in: the rest runs on this Mac alone.
        var needsAccount: Bool { self == .tools || self == .alerts || self == .widgets }

        /// A screen that offers to sign in.
        var isSignIn: Bool { self == .signIn || self == .account }

        /// The line on the summary.
        var summaryTitle: String {
            switch self {
            case .signIn, .account: "Account"
            case .tools: "Tools"
            case .claudeCode: "In Claude Code"
            case .sounds: "Sounds"
            case .awake: "Stay awake"
            case .dictation: "Dictation"
            case .alerts: "Usage cap alerts"
            case .screensaver: "Screensaver"
            case .widgets: "Desktop widgets"
            case .aws: "AWS costs"
            case .done: ""
            }
        }
    }

    /// The coding tools LobsterOne tracks. Raw values are the source types the app uses.
    enum Tool: String, CaseIterable, Identifiable {
        case claudeCode = "claude-code", codex, mistralVibe = "mistral-vibe"

        var id: Self { self }

        var title: String {
            switch self {
            case .claudeCode: "Claude Code"
            case .codex: "Codex"
            case .mistralVibe: "Mistral Vibe"
            }
        }

        var soundTool: SoundTool {
            switch self {
            case .claudeCode: .claude
            case .codex: .codex
            case .mistralVibe: .vibe
            }
        }
    }

    struct ToolPresence: Equatable {
        /// Found on this Mac.
        var installed: Bool
        /// LobsterOne already reports from it.
        var connected: Bool

        /// Worth a switch: it's here, or we're already wired into it.
        var available: Bool { installed || connected }
    }

    /// What a screen came to, for the summary.
    enum Outcome: Equatable {
        case on(String)
        case off(String)
        case skipped
        case failed(String)
    }

    /// Every call the guide makes outside itself, so tests can stand in for the Mac.
    struct Environment {
        var defaults: UserDefaults = .standard
        /// Where the sound hooks are written; the person's home in the app.
        var home: URL = URL(fileURLWithPath: NSHomeDirectory())
        var detectTools: () async -> [Tool: ToolPresence]
        /// Settings' "Add tool": mints the tool's key and writes its config.
        var connectTool: (Tool) async throws -> Void
        /// Settings' "Disconnect", without its confirmation: the guide's button is the confirmation.
        var disconnectTool: (Tool) -> Void
        var previewSound: (SoundCueSettings.Entry, Double) -> Void
        /// False until the app can really hold the Mac awake; the step is left out then.
        var awakeAvailable: () -> Bool = { false }
        var awakeEnabled: () -> Bool = { false }
        var awakeQuietMinutes: () -> Int = { AwakeSettings().quietMinutes }
        /// Whether to stay awake while agents work, and the quiet minutes before sleep.
        var setAwake: (Bool, Int) -> Void = { _, _ in }
        /// Other keep-awake apps running now, by name.
        var otherAwakeApps: () -> [String] = { [] }
        var dictationEnabled: () -> Bool
        var setDictationEnabled: (Bool) -> Void
        var microphones: () -> [DictationMicrophones.Microphone] = { DictationMicrophones.available() }
        var systemMicrophoneName: () -> String? = { DictationMicrophones.systemDefaultName }
        var selectedMicrophone: () -> String?
        var setMicrophone: (String?) -> Void
        var paceAlertsEnabled: () -> Bool
        var setPaceAlertsEnabled: (Bool) -> Void
        var notificationPermission: () async -> PaceNotifier.Permission
        var requestNotificationPermission: () async -> Void
        /// False in builds that don't carry the screensaver.
        var screensaverAvailable: () -> Bool
        var screensaverInstalled: () -> Bool
        var screensaverStyle: () -> ScreensaverStyle
        var setScreensaverStyle: (ScreensaverStyle) -> Void
        /// Installs it and opens the picker in System Settings, as Settings' Install button does.
        var installScreensaver: () throws -> Void
        /// Whether macOS uses LobsterOne as its screensaver. Only the person can choose it.
        var screensaverChosen: () -> Bool = { true }
        var openScreensaverPicker: () -> Void = {}
        /// Which widgets are on the desktop.
        var widgetsPlaced: () async -> Set<WidgetKind> = { [] }
        /// Shows the desktop, and comes back once a widget is added. Only the person can add one.
        var placeWidget: () async -> Set<WidgetKind> = { [] }
        var awsConnected: () -> Bool
        /// What Claude Code says about the LobsterOne mod, as Settings, Tools shows it.
        var claudeCodeMod: () async -> ClaudeCodeMod.State = { .notBundled }
        /// Settings' "Add to Claude Code": adds the mod, or turns it back on.
        var addClaudeCodeMod: () async throws -> Void = {}
        /// False draws the screensaver as a still, for renders off screen, where it never runs.
        var previewsMove = true
    }

    /// Which screens this run walks through.
    enum Route {
        /// Signed in at the start, or reopened from Settings by someone who is.
        case signedIn
        /// Sign-in skipped: what works without an account, then the account.
        case skipped
        /// Signing in later, from the menu bar or Settings: only what the account adds.
        case accountOnly
        /// A focused edition: its own feature, then the account that opens the rest.
        case focused
        /// Signed in from a focused edition: everything it hadn't offered yet.
        case unlocking
    }

    let env: Environment
    /// Where this run began: sign-in for a new Mac, a later screen when reopened.
    let firstStep: Step
    /// The editions this Mac is held to as the guide opens; empty in LobsterOne itself.
    let focus: [Edition]
    /// Screens dealt with before signing in opened the rest, so not shown twice.
    private var alreadyDone: Set<Step> = []

    @Published private(set) var step: Step
    @Published private(set) var route: Route
    @Published private(set) var hasAccount: Bool
    @Published private(set) var isApplying = false
    /// Why the last confirm didn't go through; the screen stays put while it shows.
    @Published var problem: String?
    @Published private(set) var outcomes: [Step: Outcome] = [:]

    // Tools
    /// Nil while the tools are being looked for.
    @Published private(set) var tools: [Tool: ToolPresence]?
    @Published var tracked: Set<Tool> = []

    // Sounds
    /// The chosen pack's id; nil plays no sounds.
    @Published var packID: String?

    // Stay awake
    /// On unless the person switches it off: the point of the step is that new Macs start with it.
    @Published var awakeOn = true
    @Published var awakeQuietMinutes: Int
    let awakeAvailable: Bool
    /// Other keep-awake apps found running when the guide opened.
    let otherAwakeApps: [String]

    // Dictation
    @Published var dictationOn: Bool
    /// The chosen microphone's UID; empty follows the system default.
    @Published var microphoneUID: String

    // Alerts
    @Published var paceAlertsOn: Bool
    @Published private(set) var notificationPermission: PaceNotifier.Permission?

    // Screensaver
    @Published var screensaverStyle: ScreensaverStyle
    @Published private(set) var screensaverInstalled: Bool
    @Published private(set) var screensaverChosen: Bool
    /// Installed and not chosen in macOS: the screen stays, to say how.
    @Published private(set) var isPickingScreensaver = false
    let screensaverAvailable: Bool

    // Widgets
    @Published private(set) var widgetsPlaced: Set<WidgetKind> = []
    /// The desktop has been shown: the screen stays, to say how.
    @Published private(set) var isPlacingWidget = false

    // Claude Code
    /// Nil until the step has asked Claude Code.
    @Published private(set) var claudeCodeMod: ClaudeCodeMod.State?

    // AWS
    @Published private(set) var wantsAWS = false
    let awsConnected: Bool

    init(env: Environment, startAt: Step = .signIn, signedIn: Bool? = nil, focus: [Edition] = []) {
        self.focus = focus
        self.env = env
        self.firstStep = startAt
        self.step = startAt
        let hasAccount = signedIn ?? !startAt.isSignIn
        self.hasAccount = hasAccount
        self.route = !focus.isEmpty ? (startAt == .account ? .unlocking : .focused)
            : startAt == .account ? .accountOnly : hasAccount || startAt == .signIn ? .signedIn : .skipped
        let sounds = SoundCueSettings.load(env.defaults)
        // Sounds already on keep their pack; a new Mac starts on Garry's, which is the app's own.
        self.packID = sounds.enabled ? sounds.pack?.id ?? Self.customPackID : SoundPack.all.first?.id
        self.awakeQuietMinutes = env.awakeQuietMinutes()
        self.awakeAvailable = env.awakeAvailable()
        self.otherAwakeApps = env.otherAwakeApps()
        self.dictationOn = env.dictationEnabled()
        self.microphoneUID = env.selectedMicrophone() ?? ""
        self.paceAlertsOn = env.paceAlertsEnabled()
        self.screensaverStyle = env.screensaverStyle()
        self.screensaverInstalled = env.screensaverInstalled()
        self.screensaverChosen = env.screensaverChosen()
        self.screensaverAvailable = env.screensaverAvailable()
        self.awsConnected = env.awsConnected()
        if route == .unlocking { noteAlreadyDone() }
        if !startAt.isSignIn { Self.markSeen(env.defaults) }
    }

    /// Sounds that are on with picks of the person's own, matching no pack. Kept as they are
    /// unless another choice is made.
    static let customPackID = "custom"

    // MARK: First run

    static let seenKey = "setupGuideSeen"
    /// Set when sign-in is skipped, until someone signs in. The app then starts without the
    /// setup window, and signing in later still leads to the screens that needed an account.
    static let skippedSignInKey = "setupSignInSkipped"

    /// Settings people change by hand. Any of them saved means this Mac has been set up before
    /// the guide existed, so signing in again shouldn't walk them through it.
    static let savedSetupKeys = [
        SoundCueSettings.defaultsKey, PaceNotifier.enabledKey, TownInviteNotifier.enabledKey,
        CostAlertNotifier.enabledKey, DictationController.enabledKey, DictationShortcut.defaultsKey,
        DictationMicrophones.selectedKey, "screensaverStyle", "screensaverInviteDismissed",
    ]

    static func markSeen(_ defaults: UserDefaults) {
        defaults.set(true, forKey: seenKey)
    }

    /// Whether this Mac has never shown the guide and has no settings of its own yet.
    static func isNewMac(_ defaults: UserDefaults) -> Bool {
        !defaults.bool(forKey: seenKey) && !savedSetupKeys.contains { defaults.object(forKey: $0) != nil }
    }

    static func skippedSignIn(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: skippedSignInKey) }

    /// Whether more screens follow signing in: on a new Mac, or one whose owner skipped it before.
    static func shouldShowAfterSignIn(_ defaults: UserDefaults) -> Bool {
        isNewMac(defaults) || skippedSignIn(defaults)
    }

    /// Whether the app opens the setup window by itself. Not every morning for someone who
    /// chose to go without an account.
    static func shouldShowAtLaunch(signedIn: Bool, defaults: UserDefaults) -> Bool {
        !signedIn && !skippedSignIn(defaults)
    }

    /// At launch. Someone already signed in set the app up before this guide existed (or saw
    /// it), so a later sign-out and sign-in mustn't bring it up.
    static func noteLaunch(signedIn: Bool, defaults: UserDefaults) {
        if signedIn { markSeen(defaults) }
    }

    /// Sign-in is done; on to the first choice, or to what an account adds for someone who has
    /// already been through the rest.
    func begin() {
        if route == .signedIn, Self.skippedSignIn(env.defaults), !Self.isNewMac(env.defaults) { route = .accountOnly }
        if route == .focused {
            noteAlreadyDone()
            route = .unlocking
        }
        // Back to the first screen after skipping, then signed in: the whole guide, in order.
        if route == .skipped, step == .signIn { route = .signedIn }
        Self.markSeen(env.defaults)
        env.defaults.removeObject(forKey: Self.skippedSignInKey)
        hasAccount = true
        problem = nil
        isPickingScreensaver = false
        isPlacingWidget = false
        step = .tools
        Task { await detectTools() }
    }

    /// The feature a focused edition is about needn't be offered again once it is in place or was
    /// turned down.
    private func noteAlreadyDone() {
        alreadyDone = Set(outcomes.keys)
        if screensaverInstalled { alreadyDone.insert(.screensaver) }
    }

    /// The first screen's button in a focused edition: on to its feature. Setup counts as seen, so
    /// the app doesn't open it again by itself.
    func startFocused() {
        guard route == .focused, step == .signIn else { return }
        Self.markSeen(env.defaults)
        env.defaults.set(true, forKey: Self.skippedSignInKey)
        advance()
    }

    /// Whether skipping sign-in leads anywhere. On a Mac that's already set up it doesn't, and
    /// the window just closes.
    var skipLeadsOn: Bool { step == .account ? route == .skipped || route == .focused : route == .skipped || Self.isNewMac(env.defaults) }

    /// "Skip" on the first screen: on to everything that works without an account.
    func skipSignIn() {
        guard step == .signIn, !hasAccount else { return }
        let leadsOn = skipLeadsOn
        Self.markSeen(env.defaults)
        env.defaults.set(true, forKey: Self.skippedSignInKey)
        guard leadsOn else { return }
        route = .skipped
        // Only looked for, not connected: sounds and stay awake need to know what's here.
        Task { await detectTools() }
        advance()
    }

    func detectTools() async {
        let found = await env.detectTools()
        tools = found
        tracked = Set(Tool.allCases.filter { found[$0]?.available == true })
    }

    // MARK: Moving

    /// The steps this run walks through, less any this Mac can't offer.
    var steps: [Step] {
        let steps: [Step]
        switch route {
        case .signedIn:
            steps = Step.allCases.filter { $0 != .account && ($0 != .signIn || firstStep == .signIn) }
        case .skipped:
            steps = Step.allCases.filter { !$0.needsAccount && $0 != .done && ($0 != .signIn || firstStep == .signIn) }
                + (hasAccount ? [.tools, .alerts, .widgets] : []) + [.done]
        case .accountOnly:
            steps = [firstStep.isSignIn ? firstStep : .account, .tools, .alerts, .widgets, .done]
        case .focused:
            steps = (firstStep == .signIn ? [.signIn] : []) + focus.map(\.setupStep) + [.account, .done]
        case .unlocking:
            steps = (firstStep.isSignIn ? [firstStep] : [])
                + Step.allCases.filter { !$0.isSignIn && !alreadyDone.contains($0) }
        }
        return steps.filter { $0 != .awake || awakeAvailable }
    }

    /// "3 of 9", counting sign-in as the first.
    var stepNumber: Int { (steps.firstIndex(of: step) ?? 0) + 1 }
    var stepCount: Int { steps.count }

    private var previousStep: Step? {
        guard let index = steps.firstIndex(of: step), index > 0 else { return nil }
        let previous = steps[index - 1]
        // Nothing to go back to once signed in.
        return previous.isSignIn && hasAccount ? nil : previous
    }

    var canGoBack: Bool { previousStep != nil && !isApplying }

    func back() {
        guard canGoBack, let previousStep else { return }
        problem = nil
        isPickingScreensaver = false
        isPlacingWidget = false
        step = previousStep
    }

    /// "Skip": leaves this one as it is. A screen that can't apply here passes its reason.
    func skip(_ outcome: Outcome = .skipped) {
        guard !isApplying else { return }
        if step == .aws { wantsAWS = false }
        if step == .widgets { isPlacingWidget = false }
        outcomes[step] = outcome
        advance()
    }

    /// The primary button: applies what this screen shows, then moves on. Safe to repeat;
    /// a choice that matches what's already set changes nothing.
    func confirm() async {
        guard !isApplying, !step.isSignIn, step != .done else { return }
        isApplying = true
        problem = nil
        defer { isApplying = false }
        switch step {
        case .tools: await applyTools()
        case .claudeCode: await applyClaudeCode()
        case .sounds: applySounds()
        case .awake: applyAwake()
        case .dictation: applyDictation()
        case .alerts: await applyAlerts()
        case .screensaver: applyScreensaver()
        case .widgets: await applyWidgets()
        case .aws: applyAWS()
        case .signIn, .account, .done: break
        }
        if problem == nil, !isPickingScreensaver, !isPlacingWidget { advance() }
    }

    private func advance() {
        problem = nil
        if let index = steps.firstIndex(of: step), index + 1 < steps.count { step = steps[index + 1] }
        if step == .alerts, notificationPermission == nil {
            Task { notificationPermission = await env.notificationPermission() }
        }
        if step == .widgets { Task { await refreshWidgets() } }
        if step == .claudeCode, claudeCodeMod == nil {
            Task { await refreshClaudeCodeMod() }
        }
        // It may have been chosen in System Settings since that screen.
        if step == .done, let outcome = outcomes[.screensaver], outcome != .skipped { refreshScreensaverChoice() }
    }

    // MARK: Tools

    private func applyTools() async {
        guard var found = tools else { return }
        var failures: [String] = []
        for tool in Tool.allCases {
            guard var presence = found[tool] else { continue }
            let wanted = tracked.contains(tool)
            if wanted, !presence.connected, presence.installed {
                do {
                    try await env.connectTool(tool)
                    presence.connected = true
                } catch {
                    failures.append("\(tool.title): \(error.localizedDescription)")
                }
            } else if !wanted, presence.connected {
                env.disconnectTool(tool)
                presence.connected = false
            }
            found[tool] = presence
        }
        tools = found
        let on = Tool.allCases.filter { found[$0]?.connected == true }.map(\.title)
        if !failures.isEmpty {
            problem = "Couldn't connect \(failures.joined(separator: "; ")). Try again, or skip and add it later in Settings."
            return
        }
        outcomes[.tools] = on.isEmpty ? .off("None tracked") : .on(Self.list(on))
    }

    /// The tools sounds would play in: those tracked here, or Claude Code when none are.
    var soundTools: Set<SoundTool> {
        let chosen = Set(tracked.filter { tools?[$0]?.available == true }.map(\.soundTool))
        return chosen.isEmpty ? [.claude] : chosen
    }

    // MARK: Sounds

    var chosenPack: SoundPack? { SoundPack.all.first { $0.id == packID } }

    /// Picks a pack and plays a taste of it, as the Sounds tab does.
    func choosePack(_ id: String?) {
        packID = id
        guard let pack = chosenPack else { return }
        playSample(pack, cue: .sessionStart)
    }

    func playSample(_ pack: SoundPack, cue: SoundCue = .finished) {
        var settings = SoundCueSettings.load(env.defaults)
        settings.apply(pack)
        env.previewSound(settings.entry(cue), settings.volume(for: cue))
    }

    private func applySounds() {
        let before = SoundCueSettings.load(env.defaults)
        var settings = before
        if packID == Self.customPackID {
            // Their own mix, already on: nothing to change.
        } else if let pack = chosenPack {
            if !settings.enabled { settings.tools = soundTools }
            settings.enabled = true
            settings.apply(pack)
        } else {
            settings.enabled = false
        }
        if settings != before {
            let errors = settings.saveAndInstall(defaults: env.defaults, homeDirectory: env.home)
            if let failure = errors.sorted(by: { $0.key.rawValue < $1.key.rawValue }).first {
                outcomes[.sounds] = .failed("\(failure.key.title): \(failure.value)")
                return
            }
        }
        if settings.enabled {
            let pack = settings.pack.map { "\($0.name) pack" } ?? "Your own picks"
            let tools = SoundTool.allCases.filter { settings.tools.contains($0) }.map(\.title)
            outcomes[.sounds] = .on("\(pack) in \(Self.list(tools))")
        } else {
            outcomes[.sounds] = .off("No sounds")
        }
    }

    // MARK: Stay awake

    private func applyAwake() {
        if awakeOn != env.awakeEnabled() || awakeQuietMinutes != env.awakeQuietMinutes() {
            env.setAwake(awakeOn, awakeQuietMinutes)
        }
        outcomes[.awake] = awakeOn ? .on("While agents work, then \(awakeQuietMinutes) minutes") : .off("Off")
    }

    // MARK: Dictation

    private func applyDictation() {
        if dictationOn {
            let uid = microphoneUID.isEmpty ? nil : microphoneUID
            if uid != env.selectedMicrophone() { env.setMicrophone(uid) }
        }
        if dictationOn != env.dictationEnabled() { env.setDictationEnabled(dictationOn) }
        outcomes[.dictation] = dictationOn ? .on("On") : .off("Off")
    }

    // MARK: Alerts

    private func applyAlerts() async {
        if paceAlertsOn != env.paceAlertsEnabled() { env.setPaceAlertsEnabled(paceAlertsOn) }
        guard paceAlertsOn else {
            outcomes[.alerts] = .off("Off")
            return
        }
        // Asked now, while the person is looking, rather than when the first alert is due.
        if await env.notificationPermission() == .notAsked {
            await env.requestNotificationPermission()
        }
        let permission = await env.notificationPermission()
        notificationPermission = permission
        outcomes[.alerts] = permission == .denied
            ? .failed("On, but notifications are off for LobsterOne in System Settings")
            : .on("On")
    }

    func refreshNotificationPermission() async {
        notificationPermission = await env.notificationPermission()
    }

    // MARK: Screensaver

    private func applyScreensaver() {
        guard screensaverAvailable else {
            outcomes[.screensaver] = .skipped
            return
        }
        if screensaverStyle != env.screensaverStyle() { env.setScreensaverStyle(screensaverStyle) }
        let isNew = !env.screensaverInstalled()
        if isNew {
            do {
                try env.installScreensaver()
            } catch {
                problem = "Couldn't install it: \(error.localizedDescription)"
                return
            }
        }
        screensaverInstalled = env.screensaverInstalled()
        refreshScreensaverChoice()
        // On to the next screen at the second press, chosen or not.
        isPickingScreensaver = !screensaverChosen && !isPickingScreensaver
        // Installing opens the picker itself; one installed before still has to be chosen.
        if isPickingScreensaver, !isNew { env.openScreensaverPicker() }
    }

    /// Looks again at what macOS uses, as the person comes back from System Settings.
    func refreshScreensaverChoice() {
        screensaverChosen = env.screensaverChosen()
        guard screensaverInstalled else { return }
        outcomes[.screensaver] = screensaverChosen ? .on(screensaverStyle.title) : .off("Installed, not chosen in macOS yet")
    }

    func openScreensaverPicker() { env.openScreensaverPicker() }

    // MARK: Widgets

    /// The first press shows the desktop; the next moves on, added or not.
    private func applyWidgets() async {
        await refreshWidgets()
        if isPlacingWidget || !widgetsPlaced.isEmpty {
            isPlacingWidget = false
            noteWidgets()
        } else {
            showDesktopForWidget()
        }
    }

    /// Not waited for: the person can move on, or skip, while the desktop is showing.
    func showDesktopForWidget() {
        isPlacingWidget = true
        Task {
            widgetsPlaced = await env.placeWidget()
            if step == .widgets { isPlacingWidget = widgetsPlaced.isEmpty }
            if outcomes[.widgets] != nil { noteWidgets() }
        }
    }

    func refreshWidgets() async {
        widgetsPlaced = await env.widgetsPlaced()
    }

    private func noteWidgets() {
        let names = WidgetKind.allCases.filter(widgetsPlaced.contains).map(\.title)
        outcomes[.widgets] = names.isEmpty ? .off("Not added yet") : .on(Self.list(names))
    }

    // MARK: Claude Code

    func refreshClaudeCodeMod() async {
        claudeCodeMod = await env.claudeCodeMod()
    }

    /// Adds the band, or turns it back on. Where Claude Code isn't here, or this build has no
    /// band, there's nothing to add and the screen just moves on.
    private func applyClaudeCode() async {
        if claudeCodeMod == nil { await refreshClaudeCodeMod() }
        switch claudeCodeMod {
        case .claudeMissing:
            outcomes[.claudeCode] = .off("Claude Code not found")
        case .notBundled, nil:
            outcomes[.claudeCode] = .skipped
        case .installed:
            outcomes[.claudeCode] = .on("Band added")
        case .notInstalled, .switchedOff:
            do {
                try await env.addClaudeCodeMod()
            } catch {
                problem = error.localizedDescription
                return
            }
            await refreshClaudeCodeMod()
            if case .installed = claudeCodeMod {
                outcomes[.claudeCode] = .on("Band added")
            } else {
                problem = "Claude Code didn't confirm the band was added. Try again, or skip and add it in Settings, Tools."
            }
        }
    }

    // MARK: AWS

    private func applyAWS() {
        wantsAWS = !awsConnected
        outcomes[.aws] = awsConnected ? .on("Connected") : .on("Settings opens on AWS next")
    }

    /// "Codex, Claude Code and Mistral Vibe".
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}
