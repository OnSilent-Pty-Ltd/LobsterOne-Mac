import SwiftUI

/// Where signing in has got to. `idle` is the screen that offers it.
enum SetupStep {
    case idle
    case signingIn
    case pickInstance(instances: [Instance], newKeyResponse: CreateAPIKeyResponse, idToken: String, refreshToken: String, email: String?)
    case complete(email: String, planTier: String)
    case error(message: String)
}

/// The first-run window: sign-in, which can be skipped, then on a Mac that hasn't been set up
/// the setup guide's choices (`SetupGuideScreen`). The choice is on the left, a picture of it on
/// the right (`SetupStage`), and the buttons along the bottom, in the same places on every
/// screen: Back, then Skip, then the one call to action.
struct SetupWizard: View {
    static let size = CGSize(width: 920, height: 640)
    static let stageWidth: CGFloat = 384
    static let sideMargin: CGFloat = 40
    /// The title bar is see-through, so the page keeps clear of its buttons.
    static let topBar: CGFloat = 52

    @ObservedObject var guide: SetupGuide
    @State private var step: SetupStep
    /// The instance picked to link this Mac to, before the person confirms it.
    @State private var linkTo: Instance.ID?
    let dictation: DictationController?
    /// The page the browser was last sent to, so trying again returns there.
    @State private var page = AuthService.Page.login
    @State private var browserIsOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The browser is done with, either way: bring this window back to the front.
    let onBrowserClosed: () -> Void
    /// Sign-in is saved: the app starts monitoring now, so closing the window part-way loses nothing.
    let onSignedIn: () -> Void
    /// The last button. True when the person asked to set up AWS, so Settings opens on it.
    let onFinish: (_ openAWS: Bool) -> Void

    private let authService: AuthService
    private let apiClient: APIClient

    @MainActor init(guide: SetupGuide,
                    dictation: DictationController? = nil,
                    signIn: SetupStep = .idle,
                    authService: AuthService = AuthService(),
                    apiClient: APIClient = APIClient(),
                    onBrowserClosed: @escaping () -> Void = {},
                    onSignedIn: @escaping () -> Void = {},
                    onFinish: @escaping (_ openAWS: Bool) -> Void) {
        self.guide = guide
        self._step = State(initialValue: signIn)
        let opening = if case .signingIn = signIn { true } else { false }
        self._browserIsOpen = State(initialValue: opening)
        self.dictation = dictation
        self.authService = authService
        self.apiClient = apiClient
        self.onBrowserClosed = onBrowserClosed
        self.onSignedIn = onSignedIn
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    header
                    Group {
                        if guide.step.isSignIn {
                            signInContent
                        } else {
                            SetupGuideScreen(guide: guide, dictation: dictation)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity)
                SetupStageView(guide: guide)
                    .frame(width: Self.stageWidth)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: guide.step)
            }
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(LanternPalette.canvas)
        .foregroundStyle(LanternPalette.text)
        .font(BrandFonts.sans(14))
        .restsOffScreen()
        .ignoresSafeArea()
    }

    // MARK: Chrome

    private var header: some View {
        HStack(spacing: 9) {
            Spacer(minLength: 0)
            if showsProgress {
                StepDots(current: guide.stepNumber, count: guide.stepCount)
                Text("\(guide.stepNumber) of \(guide.stepCount)")
                    .font(BrandFonts.sans(12.5, weight: .medium))
                    .foregroundStyle(LanternPalette.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 24)
        .frame(height: Self.topBar)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsProgress ? "Step \(guide.stepNumber) of \(guide.stepCount)" : "LobsterOne setup")
        .accessibilityHidden(!showsProgress)
    }

    private struct Action {
        let title: String
        var enabled = true
        /// Something is under way, so the button waits.
        var busy = false
        let run: () -> Void
    }

    private var footer: some View {
        let (primary, secondary) = actions
        return HStack(spacing: 8) {
            if guide.canGoBack, !isSigningIn {
                Button { goBack() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("Back").font(BrandFonts.sans(13.5, weight: .semibold))
                    }
                    .foregroundStyle(LanternPalette.secondary)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if offersSignUp {
                HStack(spacing: 5) {
                    Text(isFocusedWelcome ? "Have an account?" : "New here?").foregroundStyle(LanternPalette.secondary)
                    Button(isFocusedWelcome ? "Sign in" : "Create a free account") { startSignIn(isFocusedWelcome ? .login : .signup) }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold)
                        .foregroundStyle(PopoverPalette.brandText)
                }
                .font(BrandFonts.sans(13))
                .padding(.leading, guide.canGoBack ? 14 : 0)
            }

            Spacer(minLength: 8)

            if let secondary {
                LanternButton(title: secondary.title, action: secondary.run)
                    .background(LanternPalette.ground, in: Capsule())
                    .disabled(!secondary.enabled)
                    .opacity(secondary.enabled ? 1 : 0.5)
            }
            LanternButton(title: primary.title, cta: true, busy: primary.busy, action: primary.run)
                .keyboardShortcut(.defaultAction)
                .disabled(!primary.enabled || primary.busy)
                .opacity(primary.enabled || primary.busy ? 1 : 0.45)
        }
        .lanternBarChrome()
    }

    private var isIdle: Bool { if case .idle = step { return true } else { return false } }
    private var isSigningIn: Bool { if case .signingIn = step { return guide.step.isSignIn } else { return false } }
    private var offersSignUp: Bool { guide.step.isSignIn && isIdle }

    /// A focused edition opens on what it is about, not on signing in.
    private var isFocusedWelcome: Bool { guide.route == .focused && guide.step == .signIn }

    private func goBack() {
        step = .idle
        guide.back()
    }

    /// The first screen is an invitation, not step one of ten.
    private var showsProgress: Bool { guide.step != .signIn && guide.route != .accountOnly && !(guide.route == .unlocking && guide.step == .account) }

    /// The primary and secondary buttons for what's on screen.
    private var actions: (Action, Action?) {
        let confirm: () -> Void = { Task { await guide.confirm() } }
        let skip = Action(title: "Skip", enabled: !guide.isApplying) { guide.skip() }
        switch guide.step {
        case .signIn, .account:
            switch step {
            case .idle where isFocusedWelcome:
                return (Action(title: "Get started") { guide.startFocused() }, nil)
            case .idle:
                return (Action(title: "Sign in") { startSignIn() }, Action(title: "Skip", run: skipSignIn))
            case .signingIn:
                // Once the browser has answered there is nothing left to call off.
                return (Action(title: browserIsOpen ? "Waiting for your browser" : "Signing in", busy: true) {},
                        browserIsOpen ? Action(title: "Cancel") { authService.cancelSignIn() } : nil)
            case .pickInstance(let instances, let newKey, let idToken, let refreshToken, let email):
                let chosen = instances.first { $0.id == linkTo }
                return (Action(title: "Link this Mac", enabled: chosen != nil) {
                            if let chosen {
                                linkToInstance(instance: chosen, newKey: newKey, idToken: idToken, refreshToken: refreshToken, email: email)
                            }
                        },
                        Action(title: "Start fresh") {
                            finishSetup(newKey: newKey, idToken: idToken, refreshToken: refreshToken, email: email)
                        })
            case .complete:
                return (Action(title: "Done") { onFinish(false) }, nil)
            case .error:
                // On a focused edition's first screen, not signing in means going on to its feature.
                return (Action(title: "Try again") { startSignIn(page) },
                        Action(title: "Skip") { if isFocusedWelcome { step = .idle; guide.startFocused() } else { skipSignIn() } })
            }
        case .tools:
            return (Action(title: guide.isApplying ? "Connecting" : "Continue",
                           enabled: guide.tools != nil, busy: guide.isApplying, run: confirm), skip)
        case .claudeCode:
            switch guide.claudeCodeMod {
            case nil:
                return (Action(title: "Asking Claude Code", busy: true) {}, skip)
            case .claudeMissing, .notBundled, .installed:
                return (Action(title: "Continue", run: confirm), nil)
            case .switchedOff:
                return (Action(title: guide.isApplying ? "Turning on" : "Turn back on", busy: guide.isApplying, run: confirm), skip)
            case .notInstalled:
                let title = guide.isApplying ? "Adding" : guide.problem == nil ? "Add to Claude Code" : "Try again"
                return (Action(title: title, busy: guide.isApplying, run: confirm), skip)
            }
        case .sounds:
            return (Action(title: guide.chosenPack == nil ? "Continue" : "Use these sounds", run: confirm), skip)
        case .awake:
            return (Action(title: guide.awakeOn && !guide.env.awakeEnabled() ? "Turn on" : "Continue", run: confirm), skip)
        case .dictation:
            let available = dictation?.availability == .available
            let turnsOn = available && guide.dictationOn && !guide.env.dictationEnabled()
            return (Action(title: turnsOn ? "Turn on dictation" : "Continue", run: available ? confirm : { guide.skip(.off("Not available on this Mac")) }),
                    available ? skip : nil)
        case .alerts:
            return (Action(title: guide.paceAlertsOn && guide.notificationPermission == .notAsked ? "Turn on alerts" : "Continue",
                           busy: guide.isApplying, run: confirm), skip)
        case .screensaver:
            guard guide.screensaverAvailable else { return (Action(title: "Continue", run: confirm), nil) }
            if guide.isPickingScreensaver {
                return (Action(title: "Continue", run: confirm),
                        guide.screensaverChosen ? nil : Action(title: "Open System Settings") { guide.openScreensaverPicker() })
            }
            return (Action(title: guide.screensaverInstalled ? "Use this design" : "Install", run: confirm), skip)
        case .widgets:
            guard guide.widgetsPlaced.isEmpty else { return (Action(title: "Continue", run: confirm), nil) }
            if guide.isPlacingWidget {
                return (Action(title: "Continue", run: confirm), Action(title: "Show my desktop") { guide.showDesktopForWidget() })
            }
            return (Action(title: "Show my desktop", run: confirm), skip)
        case .aws:
            guard !guide.awsConnected else { return (Action(title: "Continue", run: confirm), nil) }
            return (Action(title: "Add AWS", run: confirm), skip)
        case .done:
            // AWS is set up in Settings; Skip closes the guide without going there.
            guard guide.wantsAWS else { return (Action(title: "Done") { onFinish(false) }, nil) }
            return (Action(title: "Set up AWS") { onFinish(true) }, Action(title: "Skip") { onFinish(false) })
        }
    }

    // MARK: Sign-in screens

    @ViewBuilder
    private var signInContent: some View {
        switch step {
        case .idle:
            if guide.step == .account {
                AccountScreen(guide: guide)
            } else if isFocusedWelcome, let edition = guide.focus.first {
                FocusedWelcomeScreen(edition: edition)
            } else {
                WelcomeScreen()
            }
        case .signingIn:
            signingInView
        case .pickInstance(let instances, _, _, _, _):
            instancePickerView(instances: instances)
        case .complete(let email, let planTier):
            completeView(email: email, planTier: planTier)
        case .error(let message):
            errorView(message: message)
        }
    }

    @ViewBuilder
    private var signingInView: some View {
        if browserIsOpen {
            message(title: "Finish in your browser",
                    detail: "A sign-in window has opened. This one carries on by itself once you're in.") {
                ClawMark(size: 24)
            }
        } else {
            message(title: "Getting your Mac ready", detail: "You're signed in. Making a key for this Mac.") {
                ClawMark(size: 24)
            }
        }
    }

    /// A short state with nothing to choose: a mark, a headline, a line.
    private func message<Mark: View>(title: String, detail: String, markGround: Color = LanternPalette.ground,
                                     @ViewBuilder mark: () -> Mark) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            mark()
                .frame(width: 56, height: 56)
                .background(markGround, in: Circle())
                .padding(.bottom, 20)
            Text(title)
                .font(BrandFonts.sans(30, weight: .heavy))
                .tracking(-0.9)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(BrandFonts.sans(15))
                .foregroundStyle(LanternPalette.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 8)
        }
        .padding(.horizontal, Self.sideMargin)
        .padding(.bottom, Self.topBar)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func instancePickerView(instances: [Instance]) -> some View {
        GuidePage(title: "Used LobsterOne before?",
                  detail: "Link this Mac to an earlier instance to keep its leaderboard history together, or start fresh.") {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(instances.enumerated()), id: \.element.id) { index, instance in
                        if index > 0 { GuideDivider() }
                        instanceRow(instance)
                    }
                }
                .lanternGroup()
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 340)
        }
    }

    private func instanceRow(_ instance: Instance) -> some View {
        let chosen = linkTo == instance.id
        return Button { linkTo = instance.id } label: {
            HStack(spacing: 12) {
                GuideRadio(chosen: chosen)
                VStack(alignment: .leading, spacing: 2) {
                    Text(instance.displayName)
                        .font(BrandFonts.sans(14, weight: .semibold))
                    if let sourceType = instance.sourceType {
                        Text(sourceType)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(PopoverPalette.secondary)
                    }
                }
                Spacer()
                if instance.isActive {
                    // Success carries a tick, never colour alone.
                    HStack(spacing: 3) {
                        LineGlyph(data: HorizonGlyphs.check, size: 12, lineWidth: 2.4)
                        Text("active")
                    }
                    .font(BrandFonts.sans(12, weight: .medium))
                    .foregroundStyle(PopoverPalette.successText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(PopoverPalette.successBackground, in: Capsule())
                } else {
                    Text(instance.orphaned == true ? "orphaned" : "revoked")
                        .font(BrandFonts.sans(12, weight: .medium))
                        .foregroundStyle(PopoverPalette.warningText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(PopoverPalette.warningBackground, in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func completeView(email: String, planTier: String) -> some View {
        message(title: "You're signed in", detail: "\(email), on the \(QuotaState.tierLabel(for: planTier)) plan.",
                markGround: PopoverPalette.successBackground) {
            LineGlyph(data: HorizonGlyphs.check, size: 24, lineWidth: 2.2).foregroundStyle(PopoverPalette.successText)
        }
    }

    private func errorView(message text: String) -> some View {
        message(title: "Sign-in didn't finish", detail: text, markGround: PopoverPalette.criticalBackground) {
            LineGlyph(data: HorizonGlyphs.warning, size: 24, lineWidth: 2).foregroundStyle(PopoverPalette.criticalText)
        }
    }

    // MARK: Sign-in

    /// "Skip" where signing in is offered: on to what works without an account, on to the
    /// summary, or out, when the Mac is already set up.
    private func skipSignIn() {
        let leadsOn = guide.skipLeadsOn
        step = .idle
        if guide.step == .signIn { guide.skipSignIn() } else { guide.skip() }
        if !leadsOn { onFinish(false) }
    }

    private func startSignIn(_ page: AuthService.Page = .login) {
        self.page = page
        step = .signingIn
        browserIsOpen = true
        Task {
            do {
                defer { browserIsOpen = false }
                let authResult = try await authService.signIn(page: page)
                browserIsOpen = false
                onBrowserClosed()

                let apiKeyResponse = try await authService.createAPIKeyWithRetry(
                    apiClient: apiClient,
                    idToken: authResult.idToken
                )

                // Fetch existing instances to offer linking
                let instances: [Instance]
                do {
                    let allInstances = try await apiClient.fetchInstances(bearerToken: authResult.idToken)
                    // Show all instances except the one we just created
                    instances = allInstances.filter { $0.id != apiKeyResponse.id }
                } catch {
                    instances = []
                }

                if instances.isEmpty {
                    // No existing instances — go straight to completion
                    finishSetup(newKey: apiKeyResponse, idToken: authResult.idToken, refreshToken: authResult.refreshToken, email: authResult.email)
                } else {
                    // Show instance picker
                    linkTo = nil
                    step = .pickInstance(
                        instances: instances,
                        newKeyResponse: apiKeyResponse,
                        idToken: authResult.idToken,
                        refreshToken: authResult.refreshToken,
                        email: authResult.email
                    )
                }
            } catch AuthError.cancelled {
                step = .idle
                onBrowserClosed()
            } catch {
                onBrowserClosed()
                step = .error(message: error.localizedDescription)
            }
        }
    }

    private func linkToInstance(instance: Instance, newKey: CreateAPIKeyResponse, idToken: String, refreshToken: String, email: String?) {
        step = .signingIn // Show spinner while merging
        Task {
            do {
                // Merge the old instance into the new key
                // This auto-revokes the old instance and links its historical data to the new key
                try await apiClient.mergeInstance(
                    sourceId: instance.id,
                    targetId: newKey.id,
                    bearerToken: idToken
                )

                // Inherit the old instance's label on the new key
                if let label = instance.label {
                    try? await apiClient.renameInstance(
                        id: newKey.id,
                        label: label,
                        bearerToken: idToken
                    )
                }

                finishSetup(newKey: newKey, idToken: idToken, refreshToken: refreshToken, email: email)
            } catch {
                // Merge failed — continue without merging rather than blocking setup
                DebugLog.shared.log("Instance merge failed: \(error). Continuing without merge.")
                finishSetup(newKey: newKey, idToken: idToken, refreshToken: refreshToken, email: email)
            }
        }
    }

    private func finishSetup(newKey: CreateAPIKeyResponse, idToken: String, refreshToken: String, email: String?) {
        Task {
            do {
                let keychain = KeychainService()
                try keychain.saveAPIKey(newKey.key)
                try keychain.saveAPIKeyId(newKey.id)
                try keychain.saveTokens(idToken: idToken, refreshToken: refreshToken)

                let configService = ConfigService()
                try configService.writeConfig(apiKey: newKey.key)

                // Configure Codex in the same setup flow so failures are surfaced.
                if configService.isCodexInstalled() && !configService.isCodexConfigured() {
                    let codexKey = try await authService.createAPIKeyWithRetry(
                        apiClient: apiClient,
                        idToken: idToken,
                        label: "LobsterOne Mac App — Codex",
                        sourceType: "codex"
                    )
                    try configService.writeCodexConfig(apiKey: codexKey.key)
                    DebugLog.shared.log("Codex detected — configured telemetry with key \(codexKey.keyPrefix)...")
                }

                apiClient.setAPIKey(newKey.key)
                let quota = try await apiClient.fetchQuota()

                onSignedIn()
                // A Mac set up before, or one that has seen the guide, goes straight to work.
                if guide.route == .skipped || SetupGuide.shouldShowAfterSignIn(guide.env.defaults) {
                    step = .idle
                    guide.begin()
                } else {
                    step = .complete(
                        email: email ?? "Unknown",
                        planTier: quota.planTier
                    )
                }
            } catch {
                step = .error(message: error.localizedDescription)
            }
        }
    }
}

/// One dot per step: the current one a short Lobster bar, the rest quiet.
struct StepDots: View {
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? PopoverPalette.brand
                          : index < current ? PopoverPalette.bar : LanternPalette.groundLine)
                    .frame(width: index == current ? 16 : 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}
