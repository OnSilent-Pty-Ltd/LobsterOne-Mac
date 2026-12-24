import AppKit
import SwiftUI

/// The right-hand side of every setup screen: the brand's coast as a Mac's desktop, with the
/// thing being offered drawn on it. The shore slides along as the steps go by, from the open
/// beach to the lighthouse; the account and the last screen are the lighthouse in fog.
///
/// Everything on it is made up and marked as an example. Nothing is read from disk or the network.
struct SetupStage<Content: View>: View {
    var photo: SetupPhoto = .lateMorning
    /// 0 at the first step, 1 at the last: how far along the shore.
    var along: CGFloat = 0
    /// The LobsterOne item in the drawn menu bar stands out, for the screens about finding it.
    var pointsAtMenuBar = false
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { room in
                if let image = photo.image {
                    let width = max(room.size.width, room.size.height * image.size.width / image.size.height)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: width, height: width * image.size.height / image.size.width)
                        .offset(x: -(width - room.size.width) * min(max(along, 0), 1))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: along)
                } else {
                    LanternPalette.ground
                }
            }
            if colorScheme == .dark { Color.black.opacity(0.38) }
            content
                .padding(.top, SetupMenuBar.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SetupMenuBar(highlighted: pointsAtMenuBar)
        }
        .clipped()
    }
}

enum SetupPhoto: String {
    case lateMorning = "coast-late-morning", seaFog = "coast-sea-fog"

    @MainActor private static var cache: [SetupPhoto: NSImage] = [:]

    @MainActor var image: NSImage? {
        if let known = Self.cache[self] { return known }
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: rawValue, withExtension: "jpg", subdirectory: "Setup")
        #else
        // The Xcode project flattens resources into Contents/Resources.
        let url = Bundle.main.url(forResource: rawValue, withExtension: "jpg")
        #endif
        guard let url, let image = NSImage(contentsOf: url), image.size.width > 0 else { return nil }
        Self.cache[self] = image
        return image
    }
}

/// A drawn menu bar with the LobsterOne item in it, so the first thing learned is where the app lives.
private struct SetupMenuBar: View {
    static let height: CGFloat = 30
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 13) {
            Spacer()
            HStack(spacing: 5) {
                ClawMark(size: 14, color: highlighted ? .white : Self.ink)
                Text("41%").font(BrandFonts.sans(12.5, weight: .semibold))
            }
            .foregroundStyle(highlighted ? .white : Self.ink)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(highlighted ? Self.orange : .clear, in: RoundedRectangle(cornerRadius: 6))
            Image(systemName: "wifi").font(.system(size: 12, weight: .semibold))
            Image(systemName: "battery.75percent").font(.system(size: 14, weight: .medium))
            Text("10:12").font(BrandFonts.sans(12.5, weight: .medium))
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 14)
        .frame(height: Self.height)
        .background(Color.white.opacity(0.5))
        .accessibilityHidden(true)
    }

    // The same in dark mode: it sits on the photo, not on the window.
    private static let ink = Color(nsColor: NSColor(hex: 0x1A1614))
    private static let orange = Color(nsColor: NSColor(hex: 0xC84B20))
}

/// What a setup screen shows on the coast. One per step.
struct SetupStageView: View {
    @ObservedObject var guide: SetupGuide

    var body: some View {
        let last = max(1, guide.steps.count - 1)
        SetupStage(photo: guide.step == .account || guide.step == .done ? .seaFog : .lateMorning,
                   along: guide.step == .account ? 0.12 : guide.step == .done ? 0.2
                       : CGFloat(guide.stepNumber - 1) / CGFloat(last),
                   pointsAtMenuBar: (guide.step == .signIn && guide.route != .focused) || guide.step == .done) {
            picture
                .id(guide.step)
                .transition(.opacity)
        }
        .accessibilityElement(children: guide.step == .sounds ? .contain : .ignore)
        .accessibilityLabel("Example picture")
        .accessibilityHidden(guide.step != .sounds)
    }

    @ViewBuilder
    private var picture: some View {
        switch guide.step {
        case .signIn:
            if guide.route == .focused {
                switch guide.focus.first {
                case .screensaver, nil: StageScreensaver(style: .standard, moving: guide.env.previewsMove)
                }
            } else {
                StagePopover().stagePinnedTop()
            }
        case .tools: StageToolsCard(tracked: guide.tracked)
        case .claudeCode: StageClaudeCode()
        case .sounds: StageSounds(guide: guide)
        case .awake: StageAwake(on: guide.awakeOn, minutes: guide.awakeQuietMinutes)
        case .dictation: StageDictation()
        case .alerts:
            AlertPreview()
                .padding(.horizontal, 20)
                .opacity(guide.paceAlertsOn ? 1 : 0.55)
                .stagePinnedTop()
        case .screensaver: StageScreensaver(style: guide.screensaverStyle, moving: guide.env.previewsMove)
        case .widgets: StageWidgets()
        case .aws: AWSExample().stageShadow().padding(.horizontal, 24)
        case .account: StageBoard()
        case .done: StageMenuBarNote().stagePinnedTop()
        }
    }
}

private extension View {
    /// Hangs from the menu bar, as the popover and notifications do.
    func stagePinnedTop() -> some View {
        padding(.top, 12).frame(maxHeight: .infinity, alignment: .top)
    }

    func stageShadow() -> some View { compositingGroup().shadow(color: .black.opacity(0.16), radius: 22, y: 10) }
}

/// The one word that says a figure isn't yours.
private struct StageExampleTag: View {
    var body: some View { Chip(text: "Example") }
}

// MARK: - Pictures

/// The menu bar popover's own cards, on made-up figures.
private struct StagePopover: View {
    private static let burn: SevenDayBurn = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let tokens = [1_310_000, 2_620_000, 1_770_000, 3_390_000, 2_430_000, 940_000, 2_180_000]
        let days = tokens.enumerated().map { index, count in
            SevenDayBurn.Day(date: formatter.string(from: Date().addingTimeInterval(Double(index - 6) * 86_400)),
                             tokens: count, costUsd: Double(count) / 100_000)
        }
        return SevenDayBurn(bars: tokens, totalTokens: tokens.reduce(0, +), costUsd: 146, days: days)
    }()

    private static let quota: AnthropicQuotaState = {
        var quota = AnthropicQuotaState()
        quota.fiveHourPct = 41
        quota.fiveHourResetsAt = Date().addingTimeInterval(2 * 3600 + 13 * 60 + 30)
        quota.sevenDayPct = 58
        quota.sevenDayResetsAt = Date().addingTimeInterval(2 * 86_400)
        return quota
    }()

    private static let rows = [("Leaderboard", "2nd today"), ("Crew", "3 jobs done"), ("Awake", "While agents work")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ClawMark(size: 20)
                Text("LobsterOne").font(BrandFonts.sans(15, weight: .heavy)).tracking(-0.15)
                Spacer(minLength: 4)
                StageExampleTag()
            }
            LauncherUsageCard(quota: Self.quota, burn: Self.burn, now: Date(),
                              resetText: { $0.flatMap { DashboardSession.until($0, now: Date()) } })
            VStack(spacing: 0) {
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { GuideDivider() }
                    HStack(spacing: 9) {
                        LauncherGlyph(data: [LauncherGlyphs.dashboard, LauncherGlyphs.crew, LauncherGlyphs.awake][index], size: 15)
                        Text(row.0).font(BrandFonts.sans(13, weight: .semibold))
                        Spacer(minLength: 8)
                        Text(row.1).font(BrandFonts.sans(12.5)).foregroundStyle(LanternPalette.secondary)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 40)
                }
            }
            .lanternGroup()
        }
        .padding(14)
        .background(LauncherPalette.ground, in: RoundedRectangle(cornerRadius: 18))
        .stageShadow()
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
    }
}

/// Today's tokens by tool; a tool switched off leaves the count.
private struct StageToolsCard: View {
    let tracked: Set<SetupGuide.Tool>
    private static let today: [(tool: SetupGuide.Tool, tokens: Int)] = [(.claudeCode, 1_420_000), (.codex, 610_000), (.mistralVibe, 150_000)]

    var body: some View {
        let shown = Self.today.filter { tracked.contains($0.tool) }
        let total = shown.map(\.tokens).reduce(0, +)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Today").font(BrandFonts.sans(14, weight: .bold))
                Spacer()
                StageExampleTag()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(total == 0 ? "0" : SevenDayBurn.formatTokens(total))
                    .font(BrandFonts.sans(38, weight: .heavy))
                    .tracking(-1.2)
                    .contentTransition(.numericText())
                Text(shown.isEmpty ? "tokens. No tool is switched on." : "tokens")
                    .font(BrandFonts.sans(13)).foregroundStyle(LanternPalette.secondary)
            }
            ForEach(shown, id: \.tool) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(entry.tool.title).font(BrandFonts.sans(13, weight: .semibold))
                        Spacer()
                        Text(SevenDayBurn.formatTokens(entry.tokens)).font(BrandFonts.sans(13))
                    }
                    GeometryReader { room in
                        Capsule().fill(LauncherPalette.meterTrack)
                        Capsule().fill(entry.tool == .claudeCode ? PopoverPalette.brand : PopoverPalette.seagrass)
                            .frame(width: room.size.width * CGFloat(entry.tokens) / CGFloat(max(total, 1)))
                    }
                    .frame(height: 7)
                }
            }
        }
        .padding(18)
        .lanternGroup(18)
        .stageShadow()
        .padding(.horizontal, 32)
        .animation(.easeOut(duration: 0.25), value: tracked)
    }
}

/// A Claude Code window with the band above its prompt, running off the edge as a window would.
private struct StageClaudeCode: View {
    private static let ground = Color(nsColor: NSColor(hex: 0x23201D))
    private static let ink = Color(nsColor: NSColor(hex: 0xF5F0EA))
    private static let muted = Color(nsColor: NSColor(hex: 0xA8A097))

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Self.muted.opacity(0.45)).frame(width: 10, height: 10) }
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("> fix the login redirect").foregroundStyle(Self.muted)
                Text("Read auth.ts")
                Text("Edited auth.ts, +12 \u{2212}4")
                Text("Running the tests\u{2026}")
            }
            .font(BrandFonts.mono(12))
            .foregroundStyle(Self.ink)
            .padding(.top, 6)
            Spacer(minLength: 0)
            ClaudeCodeBand()
            HStack {
                Text(">").foregroundStyle(Self.muted)
                Rectangle().fill(Self.ink).frame(width: 7, height: 14)
            }
            .font(BrandFonts.mono(12))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 38)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Self.muted.opacity(0.35)))
        }
        .padding(14)
        .frame(width: 540, height: 316, alignment: .topLeading)
        .background(Self.ground, in: RoundedRectangle(cornerRadius: 14))
        .stageShadow()
        .padding(.leading, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(width: SetupWizard.stageWidth, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }
}

/// The chosen pack's cover, with a button for each moment it plays at.
private struct StageSounds: View {
    @ObservedObject var guide: SetupGuide
    private static let moments: [(cue: SoundCue, title: String)] = [
        (.sessionStart, "Session starts"), (.waiting, "Needs you"), (.finished, "Finished"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let pack = guide.chosenPack {
                if let art = SoundPackCover.art(pack.id) {
                    Image(nsImage: art).resizable().interpolation(.high).scaledToFill()
                        .frame(width: 316, height: 208)
                        .clipped()
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    ForEach(Array(Self.moments.enumerated()), id: \.offset) { index, moment in
                        if index > 0 { GuideDivider() }
                        StagePlayRow(title: moment.title) { guide.playSample(pack, cue: moment.cue) }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "speaker.slash").font(.system(size: 30, weight: .medium)).foregroundStyle(PopoverPalette.secondary)
                    Text(guide.packID == nil ? "Quiet" : "Your own sounds").font(BrandFonts.sans(16, weight: .bold))
                }
                .frame(width: 316, height: 208)
            }
        }
        .frame(width: 316)
        .lanternGroup(18)
        .stageShadow()
    }
}

private struct StagePlayRow: View {
    let title: String
    let play: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: play) {
            HStack {
                Text(title).font(BrandFonts.sans(13.5, weight: .semibold))
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: 26, height: 26)
                    .background(PopoverPalette.blush, in: Circle())
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(hovering ? LanternPalette.cardQuiet : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Play the sound for: \(title)")
    }
}

private struct StageAwake: View {
    let on: Bool
    let minutes: Int

    var body: some View {
        VStack(spacing: 18) {
            AwakeArt(kind: on ? .lighthouse : .moon, width: 150, glow: on)
                .frame(height: 176)
            VStack(spacing: 4) {
                Text(on ? "2 agents working" : "Sleeps as usual").font(BrandFonts.sans(17, weight: .bold)).tracking(-0.3)
                Text(on ? "Awake until \(minutes) minutes after they finish." : "Agents stop when your Mac sleeps.")
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(LanternPalette.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(width: 300)
        .lanternGroup(18)
        .stageShadow()
    }
}

/// Words typed into a note, and the pill that shows while the key is held.
private struct StageDictation: View {
    var body: some View {
        VStack(spacing: 34) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 7) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(LanternPalette.cardLine).frame(width: 10, height: 10) }
                }
                (Text("Fix the login redirect, run the tests, then open a pull request")
                    + Text("|").foregroundColor(PopoverPalette.brand))
                    .font(BrandFonts.sans(18, weight: .medium))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(width: 308, alignment: .leading)
            .lanternGroup(16)
            .stageShadow()

            HStack(spacing: 11) {
                DictationLevelMeter(level: 0.8, live: true, reduceMotion: false)
                Text("then open a pull request").font(BrandFonts.sans(13.5, weight: .medium))
            }
            .foregroundStyle(PopoverPalette.text)
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .frame(height: 38)
            .background(PopoverPalette.background, in: Capsule())
            .environment(\.colorScheme, .dark)
            .stageShadow()
        }
    }
}

/// Three widgets as they sit on a desktop, with made-up people in them.
private struct StageWidgets: View {
    private let sample = WidgetSnapshot.sample(at: Calendar.current.date(bySettingHour: 14, minute: 47, second: 0, of: Date()) ?? Date())

    var body: some View {
        VStack(spacing: 16) {
            tile(.chase, .medium, 344)
            HStack(spacing: 16) {
                tile(.codingNow, .small, 164)
                tile(.kudos, .small, 164)
            }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ kind: WidgetKind, _ size: WidgetTile.Size, _ width: CGFloat) -> some View {
        WidgetTile(kind: kind, size: size, snapshot: sample, date: sample.updatedAt, faces: nil)
            .environment(\.colorScheme, .light)
            .frame(width: width, height: 164)
            .background(WidgetLook(dark: false, flat: false).ground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .stageShadow()
    }
}

/// The design picked, moving, on a drawn screen.
private struct StageScreensaver: View {
    let style: ScreensaverStyle
    let moving: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let still = ScreensaverInstaller.previewImage(style) {
                    Image(nsImage: still).resizable().aspectRatio(contentMode: .fill)
                }
                if moving, SaverPreviewView.available {
                    LiveScreensaver(style: style, snow: .off, cornerRadius: 6).id(style)
                }
            }
            .frame(width: 316, height: 197.5)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(9)
            .background(Color(nsColor: NSColor(hex: 0x14110F)), in: RoundedRectangle(cornerRadius: 14))
            UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                .fill(Color(nsColor: NSColor(hex: 0xD9D3CB)))
                .frame(width: 364, height: 11)
        }
        .stageShadow()
        .allowsHitTesting(false)
    }
}

/// Today's race on the popover's own departure board.
private struct StageBoard: View {
    private static let race = DashboardRace(yourRank: 2, rows: [
        .init(rank: 1, name: "tidepool", value: 3977, isYou: false), .init(rank: 2, name: "You", value: 3561, isYou: true),
        .init(rank: 3, name: "brine", value: 2940, isYou: false),
    ])
    private static let session = DashboardSession(percent: 41, isReal: true, plan: "Max 5x",
                                                  resetsAt: Date().addingTimeInterval(2 * 3600 + 13 * 60 + 30),
                                                  tokensPerMinute: 10_400, weekPercent: 58)

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                DashboardSessionRing(session: Self.session, size: 84)
                VStack(alignment: .leading, spacing: 3) {
                    Text("On pace").font(BrandFonts.sans(17, weight: .bold)).tracking(-0.3)
                    Text("Session resets in 2h 13m").font(BrandFonts.sans(13)).foregroundStyle(LanternPalette.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .lanternGroup(18)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Lines today").font(BrandFonts.sans(13.5, weight: .bold))
                    Spacer()
                    StageExampleTag()
                }
                DepartureBoard(metric: BoardMetric.all[0], race: Self.race, message: nil, moves: [:],
                               reactions: BoardReactions(), reacting: nil, onReactTap: { _ in })
            }
            .padding(14)
            .lanternGroup(18)
        }
        .stageShadow()
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
    }
}

/// Points at the menu bar item: the app has no Dock icon, so this is how it's found again.
private struct StageMenuBarNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LobsterOne lives up here").font(BrandFonts.sans(16, weight: .bold)).tracking(-0.3)
            Text("Click the claw for your tools and settings. There's no Dock icon.")
                .font(BrandFonts.sans(13))
                .foregroundStyle(LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 268, alignment: .leading)
        .lanternGroup(16)
        .overlay(alignment: .topTrailing) {
            Triangle().fill(LanternPalette.card).frame(width: 20, height: 10).offset(x: -130, y: -9)
        }
        .stageShadow()
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 24)
        .padding(.top, 8)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}
