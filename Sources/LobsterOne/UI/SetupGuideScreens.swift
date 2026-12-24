import AppKit
import SwiftUI

/// The setup guide's screens after sign-in, one choice each. The window around them (progress,
/// Back, the buttons) is `SetupWizard`'s; these only show the choice and what it costs.
struct SetupGuideScreen: View {
    @ObservedObject var guide: SetupGuide
    /// Nil leaves the dictation screen saying it isn't available.
    var dictation: DictationController?

    var body: some View {
        switch guide.step {
        case .signIn, .account: EmptyView()
        case .tools: ToolsScreen(guide: guide)
        case .claudeCode: ClaudeCodeScreen(guide: guide)
        case .sounds: SoundsScreen(guide: guide)
        case .awake: AwakeScreen(guide: guide)
        case .dictation:
            if let dictation {
                DictationScreen(guide: guide, controller: dictation)
            } else {
                GuidePage(title: "Dictation", detail: "Not available in this build.") { EmptyView() }
            }
        case .alerts: AlertsScreen(guide: guide)
        case .screensaver: ScreensaverScreen(guide: guide)
        case .widgets: WidgetsScreen(guide: guide)
        case .aws: AWSScreen(guide: guide)
        case .done: DoneScreen(guide: guide)
        }
    }
}

// MARK: - Page

/// A headline and a line or two on what it does and costs, then the choice. The picture beside
/// it is `SetupStageView`'s.
struct GuidePage<Content: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(BrandFonts.sans(30, weight: .heavy))
                    .tracking(-0.9)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(BrandFonts.sans(14.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 4)
            content()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SetupWizard.sideMargin)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Signing in

/// The first thing anyone sees: whose app this is, what it does, and beside it the thing itself.
struct WelcomeScreen: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ClawMark(size: 26)
                Text("LobsterOne").font(BrandFonts.sans(21, weight: .bold)).tracking(-0.6)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 20)
            (Text("The social toolbox for ") + Text("AI engineers.").foregroundColor(PopoverPalette.brand))
                .font(BrandFonts.sans(44, weight: .heavy))
                .tracking(-1.5)
                .lineSpacing(-3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 16) {
                GuidePoint(glyph: LauncherGlyphs.dashboard, title: "See your limits before you hit them",
                           detail: "Session, week and spend, in the menu bar.")
                GuidePoint(glyph: LauncherGlyphs.crew, title: "Build alongside other people",
                           detail: "Daily leaderboards, a town, and a crew of agents.")
                GuidePoint(glyph: LauncherGlyphs.awake, title: "Better tools for your Mac",
                           detail: "Stay awake, dictation, sounds. No account needed.")
            }
            .padding(.top, 28)
            Spacer(minLength: 20)
        }
        .padding(.horizontal, SetupWizard.sideMargin)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// The first screen of a focused edition: only what it is about.
struct FocusedWelcomeScreen: View {
    let edition: Edition

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ClawMark(size: 26)
                Text("LobsterOne").font(BrandFonts.sans(21, weight: .bold)).tracking(-0.6)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 20)
            switch edition {
            case .screensaver:
                (Text("The screensaver for ") + Text("AI engineers.").foregroundColor(PopoverPalette.brand))
                    .font(BrandFonts.sans(44, weight: .heavy))
                    .tracking(-1.5)
                    .lineSpacing(-3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 16) {
                    GuidePoint(symbol: "cloud.rain", title: "Watch your agents work",
                               detail: "Each Claude Code and Codex response falls as it lands.")
                    GuidePoint(symbol: "number", title: "Today's tokens, always in view",
                               detail: "Counted on this Mac. It never shows your prompts or code.")
                    GuidePoint(symbol: "checkmark.circle", title: "Free, no account needed",
                               detail: "Two steps: install it, then choose it in macOS.")
                }
                .padding(.top, 28)
            }
            Spacer(minLength: 20)
        }
        .padding(.horizontal, SetupWizard.sideMargin)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Asked again once everything that works without an account is set up, or when someone signs
/// in later: what the account adds, and what it sends.
struct AccountScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        if guide.focus.isEmpty { account } else { unlock }
    }

    /// From a focused edition: the rest of the app, which the account opens.
    private var unlock: some View {
        GuidePage(title: "Unlock the full toolbox",
                  detail: "The rest of LobsterOne is already on your Mac. A free account opens it, with nothing more to download.") {
            VStack(alignment: .leading, spacing: 18) {
                GuidePoint(glyph: LauncherGlyphs.dashboard, title: "Limits, spend and leaderboards",
                           detail: "What's left of your session and week, and how today compares.")
                GuidePoint(glyph: LauncherGlyphs.awake, title: "Stay awake and clean-up",
                           detail: "Keeps your Mac running while agents work, and clears up after them.")
                GuidePoint(glyph: LauncherGlyphs.crew, title: "Sounds, dictation and a crew",
                           detail: "Hear when an agent needs you, talk to it, or hire a few more.")
            }
            .padding(.top, 6)
            GuideNote("We don't read your files. Once you sign in, your Mac sends usage numbers, plus the first prompt and file paths that sort your Claude Code sessions by project.")
                .padding(.top, 8)
        }
    }

    private var account: some View {
        GuidePage(title: guide.route == .skipped ? "Now add your numbers" : "Sign in to LobsterOne",
                  detail: guide.route == .skipped
                      ? "What you've set up works on this Mac alone. A free account adds the rest."
                      : "A free account adds the parts that need your usage.") {
            VStack(alignment: .leading, spacing: 18) {
                GuidePoint(glyph: LauncherGlyphs.dashboard, title: "Limits and spend",
                           detail: "How much of your session and week is left, and when it resets.")
                GuidePoint(symbol: "bell", title: "A warning before you're capped",
                           detail: "A notification when your pace will run out early.")
                GuidePoint(symbol: "trophy", title: "Leaderboards and the town",
                           detail: "Today's lines, pull requests and active time against other builders.")
            }
            .padding(.top, 6)
            GuideNote("We don't read your files. Your Mac sends usage numbers, plus the first prompt and file paths that sort your Claude Code sessions by project.")
                .padding(.top, 8)
        }
    }
}

/// One reason, with the app's own line icon beside it.
struct GuidePoint: View {
    var glyph: String?
    var symbol: String?
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Group {
                if let glyph {
                    LauncherGlyph(data: glyph, size: 19)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(PopoverPalette.brand)
            .frame(width: 22, height: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BrandFonts.sans(15, weight: .bold))
                Text(detail)
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The white card every choice sits on.
struct GuideCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lanternGroup()
    }
}

struct GuideDivider: View {
    var body: some View { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
}

/// A row with a title, a line under it and a control at the end, as in Settings.
struct GuideRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var dot: Color?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFonts.sans(14.5, weight: .semibold))
                if let detail {
                    HStack(spacing: 6) {
                        if let dot {
                            Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
                        }
                        Text(detail)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(PopoverPalette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// The app's switch, as Settings draws it.
struct GuideSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .tint(PopoverPalette.brand)
            .accessibilityLabel(label)
    }
}

/// A quiet line under a card: what the choice writes or asks for.
struct GuideNote: View {
    let text: String
    var color: Color = PopoverPalette.tertiary

    init(_ text: String, color: Color = PopoverPalette.tertiary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(12))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 2)
    }
}

// MARK: - Tools

private struct ToolsScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        GuidePage(title: "Which tools do you use?",
                  detail: "LobsterOne counts tokens in the ones you switch on. Each gets a LobsterOne key in its settings file.") {
            if let tools = guide.tools {
                GuideCard {
                    ForEach(Array(SetupGuide.Tool.allCases.enumerated()), id: \.element) { index, tool in
                        if index > 0 { GuideDivider() }
                        row(tool, tools[tool] ?? .init(installed: false, connected: false))
                    }
                }
                GuideNote("Switching a tool off takes the key out of its settings. Add tools later in Settings, Tools.")
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Looking for coding tools on this Mac\u{2026}")
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            }
            if let problem = guide.problem {
                GuideNote(problem, color: PopoverPalette.criticalText)
            }
        }
    }

    private func row(_ tool: SetupGuide.Tool, _ presence: SetupGuide.ToolPresence) -> some View {
        let tracked = Binding(
            get: { guide.tracked.contains(tool) },
            set: { on in if on { guide.tracked.insert(tool) } else { guide.tracked.remove(tool) } })
        let detail: String
        if presence.connected {
            detail = "Connected"
        } else if presence.installed {
            detail = "Found on this Mac"
        } else {
            detail = "Not found on this Mac"
        }
        return HStack(spacing: 12) {
            Text(SettingsView.monogram(tool.title))
                .font(BrandFonts.mono(12.5, weight: .bold))
                .frame(width: 36, height: 36)
                .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.title)
                    .font(BrandFonts.sans(14.5, weight: .semibold))
                Text(detail)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if presence.available {
                GuideSwitch(label: "Track \(tool.title)", isOn: tracked)
            }
        }
        .opacity(presence.available ? 1 : 0.55)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - Claude Code

private struct ClaudeCodeScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        GuidePage(title: "Add a band to Claude Code",
                  detail: "It sits above the prompt, in the app and the terminal.") {
            switch guide.claudeCodeMod {
            case .claudeMissing:
                GuideCard {
                    GuideRow(title: "Claude Code isn't on this Mac",
                             detail: "The band lives inside Claude Code, so there's nothing to add yet.") { EmptyView() }
                }
                GuideNote("Once Claude Code is installed, LobsterOne offers the band in Settings, Tools.")
            case .notBundled:
                GuideCard {
                    GuideRow(title: "Not in this build",
                             detail: "This build of LobsterOne doesn't include the band, so there's nothing to add.") { EmptyView() }
                }
            case .installed:
                GuideCard {
                    GuideRow(title: "Already added", detail: "Manage it in Settings, Tools.", dot: PopoverPalette.dotActive) { EmptyView() }
                }
            case .switchedOff:
                GuideCard {
                    GuideRow(title: "Switched off in Claude Code",
                             detail: "It was turned off from Claude Code's /plugin menu. Turn back on, or leave it off.",
                             dot: PopoverPalette.dotWaiting) { EmptyView() }
                }
            case .notInstalled, nil:
                VStack(alignment: .leading, spacing: 18) {
                    GuidePoint(symbol: "folder", title: "Which project you're in", detail: "Handy with several sessions open.")
                    GuidePoint(symbol: "waveform.path", title: "What it's doing now", detail: "The file it's reading, the command it's running.")
                    GuidePoint(glyph: LauncherGlyphs.crew, title: "Your crew at work", detail: "Agents you hire show up while they're on a job.")
                }
                .padding(.top, 4)
                .padding(.bottom, 8)
                GuideNote("Adds a plugin to Claude Code from LobsterOne's folder. New sessions show it; a session that's already open shows it after /reload-plugins.")
            }
            if let problem = guide.problem {
                ClaudeCodeProblem(text: problem)
            }
        }
        .task { if guide.claudeCodeMod == nil { await guide.refreshClaudeCodeMod() } }
    }
}

/// Claude Code's refusal, boxed so it reads as the reason the screen didn't move on.
struct ClaudeCodeProblem: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            LineGlyph(data: HorizonGlyphs.warning, size: 14, lineWidth: 2)
                .foregroundStyle(PopoverPalette.criticalText)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("Claude Code didn't take the band")
                    .font(BrandFonts.sans(13, weight: .semibold))
                Text(text)
                    .font(BrandFonts.sans(12.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(PopoverPalette.criticalText)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(PopoverPalette.criticalBackground, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// The band as it sits above Claude Code's prompt, drawn from the app's own pieces with made-up
/// content: a picture of it, not the mod. Static.
struct ClaudeCodeBandPreview: View {
    var repo = "my-app"
    var status = "reading auth.ts"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeCodeBand(repo: repo, status: status)
            Text("How it looks above the prompt, in the Claude Code app and the terminal.")
                .font(BrandFonts.sans(11.5))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.leading, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A preview of the band: LobsterOne, the repo, Wren reading a file, and a working dot.")
    }
}

/// The band alone.
struct ClaudeCodeBand: View {
    var repo = "my-app"
    var status = "reading auth.ts"

    private static let ground = Color(red: 0x1B / 255, green: 0x19 / 255, blue: 0x16 / 255)
    private static let ink = Color(red: 0xF5 / 255, green: 0xF0 / 255, blue: 0xEA / 255)
    private static let muted = Color(red: 0xA8 / 255, green: 0xA0 / 255, blue: 0x97 / 255)
    private static let bubble = Color(red: 0x2C / 255, green: 0x28 / 255, blue: 0x23 / 255)
    private static let bubbleLine = Color(red: 0x4A / 255, green: 0x44 / 255, blue: 0x3D / 255)
    private static let working = Color(red: 0x2F / 255, green: 0xA3 / 255, blue: 0x6B / 255)

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ClawMark(size: 15, color: .white)
                Text("LobsterOne").font(BrandFonts.sans(14, weight: .semibold)).tracking(-0.14)
            }
            Text(repo).font(BrandFonts.sans(12)).foregroundStyle(Self.muted)
            HStack(spacing: 5) {
                CrewFace(face: "wren", name: "Wren", size: 20)
                    .overlay(Circle().strokeBorder(Self.working, lineWidth: 1.5))
                HStack(spacing: 6) {
                    Text("Wren").font(BrandFonts.sans(11.5, weight: .semibold))
                    Text(status).font(BrandFonts.sans(11.5)).foregroundStyle(Self.ink.opacity(0.8))
                }
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Self.bubble, in: Capsule())
                .overlay(Capsule().strokeBorder(Self.bubbleLine, lineWidth: 1))
            }
            Spacer(minLength: 8)
            Circle().fill(Self.working).frame(width: 8, height: 8)
            Text("working").font(BrandFonts.sans(12)).foregroundStyle(Self.muted)
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Self.ground, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Sounds

private struct SoundsScreen: View {
    @ObservedObject var guide: SetupGuide

    /// Five across fills the page's width.
    private let columns = Array(repeating: GridItem(.fixed(82), spacing: 11, alignment: .top), count: 5)

    var body: some View {
        GuidePage(title: "Hear when it needs you",
                  detail: "A short sound when a session starts, needs you, or finishes. Pick a pack, or keep it quiet.") {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                NoSoundsTile(selected: guide.packID == nil) { guide.choosePack(nil) }
                ForEach(SoundPack.all) { pack in
                    SoundPackCover(pack: pack, selected: guide.packID == pack.id, play: { guide.playSample(pack) }) { guide.choosePack(pack.id) }
                }
            }
            .padding(.top, 4)
            .padding(.leading, 2)

            // What the chosen pack is. A sample plays from the button that shows over a pack on hover.
            Group {
                Group {
                    if let pack = guide.chosenPack {
                        Text("\(pack.name). ").font(BrandFonts.sans(13, weight: .semibold))
                            + Text(pack.detail).font(BrandFonts.sans(13))
                    } else if guide.packID == SetupGuide.customPackID {
                        Text("Your own picks stay as they are, unless you choose a pack.")
                            .font(BrandFonts.sans(13))
                    } else {
                        Text("No sounds. Turn them on any time in Settings, Sounds.")
                            .font(BrandFonts.sans(13))
                    }
                }
                .foregroundStyle(PopoverPalette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 34)
        }
    }
}

/// "No sounds", drawn like a pack cover so it sits in the same row.
private struct NoSoundsTile: View {
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: "speaker.slash")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(PopoverPalette.secondary)
                    .frame(width: 76, height: 52)
                    .background(LanternPalette.ground, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(selected ? PopoverPalette.brand : Color.clear, lineWidth: 2)
                        .padding(-4))
                Text("No sounds")
                    .font(BrandFonts.sans(11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? PopoverPalette.brandText : (hovering ? PopoverPalette.text : PopoverPalette.secondary))
                    .lineLimit(1)
            }
            .frame(width: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("No sounds")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Dictation

private struct DictationScreen: View {
    @ObservedObject var guide: SetupGuide
    @ObservedObject var controller: DictationController
    @State private var microphones: [DictationMicrophones.Microphone] = []
    @State private var languages: [DictationLanguage.Option] = []
    @State private var selectedLanguage = DictationLanguage.selectedIdentifier ?? ""

    private var isAvailable: Bool { controller.availability == .available }

    var body: some View {
        GuidePage(title: "Talk instead of type",
                  detail: "Hold a key, talk, and the words are typed where your cursor is. Speech is turned into text on this Mac.") {
            GuideCard {
                if let explanation = DictationController.unavailableExplanation(
                    controller.availability, osVersion: ProcessInfo.processInfo.operatingSystemVersion) {
                    GuideRow(title: "Not available on this Mac", detail: explanation) {
                        if controller.availability == .needsMacOS26 {
                            SettingsPill(title: "Update macOS", prominent: false) { DictationPermissions.openSoftwareUpdate() }
                        }
                    }
                } else {
                    GuideRow(title: "Dictate into any app",
                             detail: controller.availability == nil ? "Checking this Mac\u{2026}"
                                 : guide.dictationOn ? "Needs the two permissions below; macOS asks for any still missing."
                                 : "Off until you switch it on, here or in Settings.") {
                        GuideSwitch(label: "Dictate into any app", isOn: $guide.dictationOn)
                            .disabled(!isAvailable)
                    }
                    if guide.dictationOn && isAvailable {
                        GuideDivider()
                        GuideRow(title: "Shortcut", detail: "Hold it, speak, release. Change it in Settings.") {
                            Chip(text: controller.shortcut.displayName, quiet: false)
                        }
                        GuideDivider()
                        // One row for the microphone, as in Preferences: whether it is allowed, and
                        // once it is, which one. That leaves the page room for the language.
                        GuideRow(title: "Microphone", detail: microphoneText, dot: microphoneDot) {
                            switch controller.microphone {
                            case .allowed: microphonePicker
                            case .notAsked:
                                SettingsPill(title: "Allow", prominent: false) { controller.requestMicrophone() }
                                    .accessibilityLabel("Allow microphone access")
                            case .denied:
                                SettingsPill(title: "Open System Settings", prominent: false) { DictationPermissions.openMicrophoneSettings() }
                                    .accessibilityLabel("Open microphone settings")
                            }
                        }
                        GuideDivider()
                        GuideRow(title: "Language", detail: "The one language dictation listens for.") { languagePicker }
                        GuideDivider()
                        GuideRow(title: "Accessibility",
                                 detail: controller.accessibility ? "Allowed." : "Lets LobsterOne hear the key in other apps and paste.",
                                 dot: controller.accessibility ? PopoverPalette.dotActive : PopoverPalette.dotWaiting) {
                            if !controller.accessibility {
                                SettingsPill(title: "Open System Settings", prominent: false) { DictationPermissions.openAccessibilitySettings() }
                                    .accessibilityLabel("Open Accessibility settings")
                            }
                        }
                    }
                }
            }
            // Off: what it is, so there's something to decide on. On: the rows above take its place.
            if isAvailable && !guide.dictationOn {
                howItWorks
                GuideNote("Switching it on asks for microphone and Accessibility access; macOS asks at that moment.")
            }
        }
        .onAppear {
            controller.refreshPermissions()
            microphones = guide.env.microphones()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshPermissions()
        }
    }

    /// Three steps side by side, numbered, with no controls, so it reads as an explanation
    /// rather than as settings.
    private var howItWorks: some View {
        HStack(alignment: .top, spacing: 0) {
            step(1, "Hold") {
                Chip(text: controller.shortcut.displayName, quiet: false)
            }
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            step(2, "Talk") {
                Text("As you'd say it to someone.")
            }
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            step(3, "Let go") {
                Text("The words are typed where your cursor is.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .lanternGroup()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("How it works: hold \(controller.shortcut.displayName), talk, let go, and the words are typed where your cursor is.")
    }

    private func step<Detail: View>(_ number: Int, _ title: String, @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(BrandFonts.sans(12, weight: .bold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: 22, height: 22)
                    .background(PopoverPalette.blush, in: Circle())
                Text(title)
                    .font(BrandFonts.sans(14.5, weight: .semibold))
            }
            detail()
                .font(BrandFonts.sans(12.5))
                .foregroundStyle(PopoverPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// System default first, then each microphone connected now; saved when the screen is confirmed.
    private var microphonePicker: some View {
        Picker("Microphone", selection: $guide.microphoneUID) {
            Text(guide.env.systemMicrophoneName().map { "System default (\($0))" } ?? "System default").tag("")
            Divider()
            ForEach(microphones) { Text($0.name).tag($0.uid) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("Microphone")
    }

    /// The model hears one language at a time, so this is how a French speaker on an English
    /// Mac gets French. Applied at once, like the same choice in Preferences.
    private var languagePicker: some View {
        Picker("Language", selection: Binding(
            get: { selectedLanguage },
            set: { identifier in
                selectedLanguage = identifier
                controller.setLanguage(identifier.isEmpty ? nil : identifier)
            }
        )) {
            Text("System (\(DictationLanguage.name(for: Locale.current.identifier)))").tag("")
            Divider()
            ForEach(languages) { Text($0.name).tag($0.identifier) }
            if !selectedLanguage.isEmpty, !languages.contains(where: { $0.identifier == selectedLanguage }) {
                Text(DictationLanguage.name(for: selectedLanguage)).tag(selectedLanguage)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("Language")
        .task { if languages.isEmpty { languages = await DictationLanguage.supported() } }
    }

    private var microphoneDot: Color {
        switch controller.microphone {
        case .allowed: PopoverPalette.dotActive
        case .denied: PopoverPalette.critical
        case .notAsked: PopoverPalette.dotWaiting
        }
    }

    private var microphoneText: String {
        switch controller.microphone {
        case .allowed: "Allowed."
        case .denied: "Off for LobsterOne, so it can't hear you."
        case .notAsked: "Not asked yet. Turning dictation on asks."
        }
    }
}

// MARK: - Stay awake

private struct AwakeScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        GuidePage(title: "Awake while agents work",
                  detail: "Your Mac stays up while an agent is busy, then sleeps once they are all done.") {
            GuideCard {
                GuideRow(title: "Stay awake while agents work", detail: "Claude Code and Codex.") {
                    GuideSwitch(label: "Stay awake while agents work", isOn: $guide.awakeOn)
                }
                GuideDivider()
                GuideRow(title: "Sleep after", detail: "Counted from the last token or turn end.") {
                    Picker("Quiet time before sleep", selection: $guide.awakeQuietMinutes) {
                        ForEach(AwakeSettings.quietChoices, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!guide.awakeOn)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("What counts as done")
                    .font(BrandFonts.sans(13, weight: .medium))
                    .foregroundStyle(PopoverPalette.secondary)
                    .padding(.leading, 2)
                AwakeDonePicture(quietMinutes: guide.awakeQuietMinutes)
            }
            .opacity(guide.awakeOn ? 1 : 0.5)

            if !guide.otherAwakeApps.isEmpty {
                let names = AwakeFormat.names(guide.otherAwakeApps)
                GuideNote("\(names) \(guide.otherAwakeApps.count == 1 ? "is" : "are") running too. Both can stay: your Mac sleeps only once both let it.",
                          color: PopoverPalette.warningText)
            } else {
                GuideNote("Works with the lid open. A closed MacBook still sleeps.")
            }
        }
    }
}

// MARK: - Alerts

private struct AlertsScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        GuidePage(title: "Know before you're capped",
                  detail: "A notification when your pace will hit the session or weekly cap before it resets.") {
            GuideCard {
                GuideRow(title: "Alert me", detail: "At most one per cap each time it resets.") {
                    GuideSwitch(label: "Usage cap alerts", isOn: $guide.paceAlertsOn)
                }
                GuideDivider()
                GuideRow(title: "macOS notifications", detail: permissionText, dot: permissionDot) {
                    if guide.notificationPermission == .denied {
                        SettingsPill(title: "Open System Settings", prominent: false) {
                            let id = Bundle.main.bundleIdentifier ?? "com.lobsterone.mac"
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .accessibilityLabel("Open notification settings")
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await guide.refreshNotificationPermission() }
        }
    }

    private var permissionText: String {
        switch guide.notificationPermission {
        case .allowed: "Allowed."
        case .denied: "Off for LobsterOne, so alerts can't appear."
        case .notAsked: guide.paceAlertsOn ? "Not asked yet. Continuing asks macOS once." : "Not asked yet."
        case .unavailable: "Not available in this build."
        case nil: "Checking\u{2026}"
        }
    }

    private var permissionDot: Color {
        switch guide.notificationPermission {
        case .allowed: PopoverPalette.dotActive
        case .denied: PopoverPalette.critical
        default: PopoverPalette.dotWaiting
        }
    }
}

// MARK: - Widgets

private struct WidgetsScreen: View {
    @ObservedObject var guide: SetupGuide

    private var added: Bool { !guide.widgetsPlaced.isEmpty }

    var body: some View {
        GuidePage(title: added ? "It's on your desktop" : "Your crew, on your desktop",
                  detail: added ? "It fills in with your crew within a few seconds. Add more the same way, any time."
                      : "See who's ahead, who's coding and who cheered, without opening a thing. macOS has you add widgets yourself:") {
            if !added {
                VStack(alignment: .leading, spacing: 18) {
                    GuidePoint(symbol: "1.circle", title: "Control-click the desktop", detail: "Anywhere empty. The button below clears the way.")
                    GuidePoint(symbol: "2.circle", title: "Choose Edit Widgets", detail: "The gallery opens.")
                    GuidePoint(symbol: "3.circle", title: "Search for LobsterOne", detail: "Drag one where you want it. The Chase is a good first.")
                }
                .padding(.top, 4)
                GuideNote("This window comes back once you've added one.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await guide.refreshWidgets() }
        }
    }
}

// MARK: - Screensaver

private struct ScreensaverScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        if guide.isPickingScreensaver { picking } else { designs }
    }

    /// Installed; the rest is in System Settings, which hides the list until "Custom" is on.
    private var picking: some View {
        GuidePage(title: guide.screensaverChosen ? "It's your screensaver" : "Now choose it in macOS",
                  detail: guide.screensaverChosen ? "macOS starts LobsterOne when your Mac is idle."
                      : "It's installed. macOS only lets you pick the screensaver yourself, in System Settings.") {
            if !guide.screensaverChosen {
                VStack(alignment: .leading, spacing: 18) {
                    GuidePoint(symbol: "1.circle", title: "Turn on Custom", detail: "Next to Use Screen Saver. On Automatic there's no list. If you only see wallpapers, click Screen Saver\u{2026} first.")
                    GuidePoint(symbol: "2.circle", title: "Scroll down to Other", detail: "It's the last row.")
                    GuidePoint(symbol: "3.circle", title: "Click LobsterOne", detail: "It's at the far right: scroll sideways, or click Show All. Then Done.")
                }
                .padding(.top, 4)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guide.refreshScreensaverChoice()
        }
    }

    private var designs: some View {
        GuidePage(title: "Watch your tokens fall",
                  detail: "A screensaver drawn from your day's work. Pick a design; you can switch any time.") {
            GuideCard {
                if guide.screensaverAvailable {
                    ForEach(Array(ScreensaverStyle.allCases.enumerated()), id: \.element) { index, style in
                        if index > 0 { GuideDivider() }
                        row(style)
                    }
                } else {
                    GuideRow(title: "Not in this build", detail: "The screensaver isn't included in this build, so there's nothing to install.") { EmptyView() }
                }
            }

            if guide.screensaverAvailable {
                GuideNote(guide.screensaverInstalled
                          ? "Installed. Continuing switches it to this design."
                          : "Installing copies it to your Screen Savers folder, then opens System Settings so you can pick it.")
            }
            if let problem = guide.problem {
                GuideNote(problem, color: PopoverPalette.criticalText)
            }
        }
    }

    private func row(_ style: ScreensaverStyle) -> some View {
        let chosen = style == guide.screensaverStyle
        // The board is read with the account's sign-in; the rain needs only this Mac.
        let locked = style.showsLeaderboard && !guide.hasAccount
        return Button { guide.screensaverStyle = style } label: {
            HStack(spacing: 14) {
                Group {
                    if let image = ScreensaverInstaller.previewImage(style) {
                        Image(nsImage: image).resizable().aspectRatio(16 / 9, contentMode: .fill)
                    } else {
                        Rectangle().fill(LanternPalette.ground)
                    }
                }
                .frame(width: 104, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title).font(BrandFonts.sans(14.5, weight: .semibold))
                    Text(locked ? "Needs an account. Switch to it once you've signed in." : style.summary)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GuideRadio(chosen: chosen)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .opacity(locked ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The ring at the end of a row that is one choice of several.
struct GuideRadio: View {
    let chosen: Bool

    var body: some View {
        ZStack {
            if chosen {
                Circle().strokeBorder(PopoverPalette.brand, lineWidth: 5)
            } else {
                Circle().strokeBorder(PopoverPalette.lineStrong, lineWidth: 1.5)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

// MARK: - AWS

private struct AWSScreen: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        GuidePage(title: "Keep an eye on AWS",
                  detail: "If you run things on AWS: this month's spend per account, in the menu bar.") {
            VStack(alignment: .leading, spacing: 14) {
                fact("Set an amount per account and get a notification past it.")
                fact("Keys and figures stay on this Mac.")
                fact("AWS Cost Explorer bills $0.01 a refresh, about once a day.")
            }
            .padding(.top, 4)
            GuideNote(guide.awsConnected ? "Already connected. Manage it in Settings, AWS."
                      : "Adding it opens Settings on the AWS tab when this guide ends.")
                .padding(.top, 6)
        }
    }

    private func fact(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            LineGlyph(data: HorizonGlyphs.check, size: 13, lineWidth: 2.2)
                .foregroundStyle(PopoverPalette.seagrass)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            Text(text)
                .font(BrandFonts.sans(14.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What the AWS page looks like, drawn with its own pieces from made-up figures and marked
/// as an example. Static: no monitor, no network, nothing read from disk.
struct AWSExample: View {
    private static let accounts = [
        AccountCost(accountId: "000000000001", name: "Acme production", thisMonth: 214.40, lastMonth: 301.10, forecast: 388.00),
        AccountCost(accountId: "000000000002", name: "Acme staging", thisMonth: 48.90, lastMonth: 92.30, forecast: 86.00),
        AccountCost(accountId: "000000000003", name: "Sandbox", thisMonth: 6.15, lastMonth: 14.80, forecast: 11.00),
    ]
    private static let currency = "USD"

    private var month: String { CostMath.month(Date()) }
    private var total: SpendTrend {
        SpendTrend(thisMonth: Self.accounts.map(\.thisMonth).reduce(0, +),
                   lastMonth: Self.accounts.map(\.lastMonth).reduce(0, +),
                   forecast: Self.accounts.compactMap(\.forecast).reduce(0, +))
    }

    var body: some View {
        let lastShort = CostFormat.monthName(month, offset: -1, short: true) ?? "last month"
        let context = AccountCostRow.Context(
            currency: Self.currency,
            lastMonthName: CostFormat.monthName(month, offset: -1) ?? "Last month",
            lastMonthShortName: lastShort,
            daysInMonth: nil,
            total: total.thisMonth)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("3 accounts \u{00B7} \(CostFormat.monthName(month) ?? "This month")")
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(PopoverPalette.secondary)
                    Spacer(minLength: 4)
                    Chip(text: "Example")
                }
                HStack(spacing: 10) {
                    Text(CostFormat.money(total.thisMonth, currency: Self.currency))
                        .font(BrandFonts.sans(22, weight: .semibold))
                    if let change = total.change {
                        CostTrendPill(change: change, rising: total.isRising, suffix: " vs \(lastShort)")
                    }
                }
                .padding(.top, 4)
                CostSpendBar(trend: total, height: 7)
                    .padding(.top, 9)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            ForEach(Self.accounts) { account in
                GuideDivider()
                AccountCostRow(account: account, context: context, alertLimit: nil, setAlertLimit: { _ in },
                               isExpanded: false, toggle: {}, openBilling: {})
            }
        }
        .lanternGroup()
        // A picture of the page, not the page: nothing in it responds.
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example of the AWS page, with made-up accounts and amounts")
    }
}

// MARK: - Done

private struct DoneScreen: View {
    @ObservedObject var guide: SetupGuide

    private var steps: [SetupGuide.Step] { guide.steps.filter { !$0.isSignIn && $0 != .done } }

    var body: some View {
        GuidePage(title: "You're set up",
                  detail: guide.hasAccount ? "Everything here can be changed in Settings."
                      : guide.route == .focused ? "LobsterOne lives in your menu bar. Keep it running, and the screensaver follows your agents."
                      : "Everything here can be changed in Settings. For limits and leaderboards, sign in from the menu bar any time.") {
            GuideCard {
                ForEach(Array(steps.enumerated()), id: \.element) { index, step in
                    if index > 0 { GuideDivider() }
                    row(step, guide.outcomes[step] ?? .skipped)
                }
            }
            GuideNote("LobsterOne opens when you log in to your Mac. Turn that off in Settings, Preferences.")
        }
    }

    private func row(_ step: SetupGuide.Step, _ outcome: SetupGuide.Outcome) -> some View {
        let value: String
        switch outcome {
        case .on(let text), .off(let text), .failed(let text): value = text
        case .skipped: value = "Skipped"
        }
        return HStack(spacing: 12) {
            mark(outcome)
            Text(step.summaryTitle)
                .font(BrandFonts.sans(13.5, weight: .semibold))
                .frame(width: 122, alignment: .leading)
            Text(value)
                .font(BrandFonts.sans(13))
                .foregroundStyle(outcome == .skipped ? PopoverPalette.tertiary
                                 : { if case .failed = outcome { return PopoverPalette.criticalText } else { return PopoverPalette.secondary } }())
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .accessibilityElement(children: .combine)
    }

    /// A tick for on, a quiet dot for off or not now, a warning when it didn't take.
    @ViewBuilder
    private func mark(_ outcome: SetupGuide.Outcome) -> some View {
        ZStack {
            switch outcome {
            case .on:
                Circle().fill(PopoverPalette.seagrass)
                LineGlyph(data: HorizonGlyphs.check, size: 12, lineWidth: 2.4)
                    .foregroundStyle(PopoverPalette.onBrand)
            case .failed:
                Circle().fill(PopoverPalette.warningBackground)
                LineGlyph(data: HorizonGlyphs.warning, size: 12, lineWidth: 2.2)
                    .foregroundStyle(PopoverPalette.warningText)
            case .off, .skipped:
                Circle().strokeBorder(PopoverPalette.lineStrong, lineWidth: 1.5)
                Circle().fill(PopoverPalette.tertiary).frame(width: 5, height: 5)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}
