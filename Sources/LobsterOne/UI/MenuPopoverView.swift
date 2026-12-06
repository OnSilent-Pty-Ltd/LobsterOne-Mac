import AppKit
import SwiftUI

/// The Horizon palette for the popover and the app's windows. Every colour has a light and a
/// dark value and resolves against the view's appearance, so the popover follows the system.
/// Light: white ground, Sand cards, Lobster accent, Seagrass second colour. Dark: Ink ground,
/// Ember in place of Lobster.
enum PopoverPalette {
    static let backgroundNS = dynamic(light: 0xFFFFFF, dark: 0x1A1614)
    static let background = Color(nsColor: backgroundNS)
    /// Sand cards.
    static let card = color(light: 0xF5F0EA, dark: 0x26201C)
    /// Hover on a row inside a card.
    static let cardHover = color(light: 0xEFE8DF, dark: 0x3A322C)
    /// Hover on the popover ground (footer buttons).
    static let hover = color(light: 0xF5F0EA, dark: 0x26201C)
    static let divider = color(light: 0xEFE8DF, dark: 0x3A322C)
    /// Control borders (Line strong).
    static let lineStrong = color(light: 0xE6DED4, dark: 0x3A322C)
    static let text = color(light: 0x1A1614, dark: 0xFFFFFF)
    static let secondary = color(light: 0x6B625A, dark: 0xCFC6BC)
    static let tertiary = color(light: 0x6B625A, dark: 0x9A9088)
    static let brandNS = dynamic(light: 0xC84B20, dark: 0xF0834F)
    static let brand = Color(nsColor: brandNS)
    /// Lobster dark on Blush.
    static let brandText = color(light: 0xA83C17, dark: 0xF0834F)
    static let blush = color(light: 0xFCEEE7, dark: 0x3A2A22)
    static let primaryHover = color(light: 0xA83C17, dark: 0xF39B70)
    /// Text on a Lobster (or Ember) button.
    static let onBrand = color(light: 0xFFFFFF, dark: 0x1A1614)
    static let seagrass = color(light: 0x3F7D66, dark: 0x7FC4A8)
    /// Non-current bars in the spend chart.
    static let bar = color(light: 0xF0B9A0, dark: 0x8A4A2E)
    static let track = color(light: 0xE6DED4, dark: 0x3A322C)
    static let logo = color(light: 0x0A0A0A, dark: 0xFFFFFF)
    static let border = Color(nsColor: NSColor(name: nil) { appearance in
        isDark(appearance) ? NSColor.white.withAlphaComponent(0.10) : NSColor(hex: 0x1A1614).withAlphaComponent(0.10)
    })
    // Status: errors and destructive actions only.
    static let criticalNS = dynamic(light: 0xA32A1D, dark: 0xFF9A8C)
    static let critical = Color(nsColor: criticalNS)
    static let criticalText = critical
    static let criticalBackground = color(light: 0xFBE5E1, dark: 0x3D2320)
    static let warningText = color(light: 0x8A5A00, dark: 0xE6B95C)
    static let warningBackground = color(light: 0xFBEFD2, dark: 0x3A2F17)
    /// Success always comes with a tick.
    static let successText = color(light: 0x2F6B3A, dark: 0x7BC88A)
    static let successBackground = color(light: 0xE6F1E6, dark: 0x1F2E22)
    // Tool status dots.
    static let dotActive = successText
    static let dotWaiting = warningText
    static let dotOff = color(light: 0x6B625A, dark: 0x9A9088)

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { isDark($0) ? NSColor(hex: dark) : NSColor(hex: light) }
    }

    private static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: dynamic(light: light, dark: dark))
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The status item popover. Observes StatusBarController's published state directly, so it
/// refreshes itself whenever polling updates quota, burn or sources. The Code page is a launcher:
/// the limits and the week in one card, then a tile per feature that opens the app window there.
/// Agents and Infra are the crew and the AWS bill, once those are on.
struct MenuPopoverView: View {
    @ObservedObject var controller: StatusBarController
    @AppStorage("screensaverInviteDismissed") private var screensaverInviteDismissed = false
    @State private var screensaverJustInstalled = false
    @State private var screensaverInstallError: String?
    @AppStorage("popoverPage") private var page: PopoverPage = .claude
    @AppStorage(TeamMonitor.enabledKey) private var teamEnabled = true

    static let width: CGFloat = 344
    private let hPad: CGFloat = 14

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .frame(width: Self.width)
        .background(LauncherPalette.ground)
        .foregroundStyle(LanternPalette.text)
        .font(BrandFonts.sans(14))
        .background(shortcuts)
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(now: now)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 12) {
                if pages.count > 1 {
                    PopoverTabs(page: $page, pages: pages, team: controller.teamMonitor,
                                infraNeedsSignIn: controller.awsNote?.action == .signIn)
                        .padding(.horizontal, hPad)
                }
                if let note = connectionNote {
                    statusRow(note)
                }
                ForEach(controller.townInvites.filter { $0.isLive(at: now) }) { invite in
                    townInviteRow(invite)
                }

                if let monitor = awsMonitor, page == .aws {
                    AWSCostsView(monitor: monitor, now: now, perform: controller.perform,
                                 note: controller.awsNote, actions: actionsMonitor)
                } else if let actions = actionsMonitor, page == .aws {
                    // GitHub Actions is on without AWS: it is the whole page.
                    ActionsUsageSection(monitor: actions, now: now, perform: controller.perform, showsEmpty: true)
                } else if showsTeam {
                    TeamView(monitor: controller.teamMonitor, calendar: controller.calendarMonitor, weekTokens: controller.sevenDayBurn?.totalTokens,
                             now: now, perform: controller.perform)
                } else {
                    codePage(now: now)
                }
            }

            footer
                .padding(.top, 14)
        }
        .onChange(of: page) { _, page in
            if page == .aws, let monitor = awsMonitor {
                Task { await monitor.menuOpened() }
                controller.onAWSPageOpened?()
            }
            if page == .aws, let actions = actionsMonitor { Task { await actions.menuOpened() } }
            if page == .team, teamEnabled { Task { await controller.teamMonitor.menuOpened() } }
        }
    }

    /// Code always; Agents while its hidden switch is on; Infra once AWS is connected or
    /// GitHub Actions is switched on.
    private var pages: [PopoverPage] {
        [.claude] + (teamEnabled ? [.team] : []) + (awsMonitor != nil || actionsMonitor != nil ? [.aws] : [])
    }

    private var showsTeam: Bool { teamEnabled && page == .team }

    private var refreshAction: StatusBarController.PopoverAction {
        showsAWS ? .refreshCosts : showsTeam ? .refreshTeam : .refresh
    }

    /// The page is a choice only once AWS is connected; until then the popover is the Code page.
    private var awsMonitor: CostMonitor? {
        controller.awsConnected ? controller.costMonitor : nil
    }

    private var actionsMonitor: ActionsMonitor? {
        controller.actionsEnabled ? controller.actionsMonitor : nil
    }

    private var showsAWS: Bool { (awsMonitor != nil || actionsMonitor != nil) && page == .aws }

    // MARK: - Code

    @ViewBuilder
    private func codePage(now: Date) -> some View {
        let burn = controller.sevenDayBurn.flatMap { $0.totalTokens > 0 ? $0 : nil }
        if realQuota != nil || burn != nil {
            LauncherUsageCard(quota: realQuota, burn: burn, now: now) { controller.formatResetTime($0, now: now) }
                .padding(.horizontal, hPad)
        } else if controller.awaitingFirstPoll {
            LauncherUsageWaiting()
                .padding(.horizontal, hPad)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Open")
                    .font(BrandFonts.sans(13.5, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Click to jump in")
                    .font(BrandFonts.sans(11.5))
                    .foregroundStyle(LanternPalette.secondary)
            }
            .padding(.horizontal, 16)
            tiles
                .padding(.horizontal, hPad)
        }
        .padding(.top, 4)

        if !controller.sourceStatuses.isEmpty {
            toolChips
                .padding(.top, 2)
        }

        if showScreensaverInvite {
            screensaverInvite
        }
    }

    /// Two to a row. A feature that is off has no tile.
    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            LauncherDashboardTile(service: controller.dashboard, todayTokens: controller.quotaState.usedTokens,
                                  awaitingFirstPoll: controller.awaitingFirstPoll) {
                controller.perform(.dashboard)
            }
            if teamEnabled {
                LauncherCrewTile(team: controller.teamMonitor, calendar: controller.calendarMonitor, open: openCrew)
            }
            if let awake = controller.awakeModel {
                LauncherAwakeTile(model: awake) { controller.perform(.awake) }
            }
            LauncherCleanUpTile(monitor: controller.diskMonitor) { controller.perform(.disk) }
        }
    }

    /// Opens Crew where the first thing waiting is dealt with. Findings and a full notebook are
    /// ruled on in the Agents tab, so those stay in the popover.
    private func openCrew(_ attention: CrewAttention?) {
        switch attention?.kind {
        case .guardMissing, .charterEdited: controller.perform(.crewChanges(attention!.member))
        case .decisions: controller.perform(.crewDigest)
        case .findings, .notebookFull: page = .team
        case nil: controller.perform(.open(.crew(.overview)))
        }
    }

    private var realQuota: AnthropicQuotaState? {
        guard let anth = controller.quotaState.anthropicState, anth.source == .oauthAPI else { return nil }
        guard anth.fiveHourPct != nil || anth.sevenDayPct != nil else { return nil }
        return anth
    }

    // MARK: - Header

    private func header(now: Date) -> some View {
        HStack(alignment: .center, spacing: 9) {
            ClawMark(size: 22)
            Text("LobsterOne")
                .font(BrandFonts.sans(15, weight: .heavy))
                .tracking(-0.01 * 15)
                .lineLimit(1)
                .fixedSize()
            if let plan = planText {
                Text(plan)
                    .font(BrandFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(isOffline ? PopoverPalette.criticalText : PopoverPalette.brandText)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isOffline ? PopoverPalette.criticalBackground : PopoverPalette.blush, in: Capsule())
            }
            Spacer(minLength: 4)
            if let fresh = freshnessText(now: now) {
                Text(fresh)
                    .font(BrandFonts.sans(11.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(1)
                    .help("When your usage was last read")
            }
        }
    }

    private var isOffline: Bool {
        controller.quotaState.isOffline && !controller.quotaState.offlineReason.isEmpty
    }

    private var isConnected: Bool {
        !(controller.quotaState.planTier.isEmpty && controller.sourceStatuses.isEmpty)
    }

    /// "MAX 5×", in the code face.
    private var planText: String? {
        let q = controller.quotaState
        if isOffline { return "OFFLINE" }
        let label = q.anthropicState?.planLabel ?? (q.planTier.isEmpty ? nil : q.displayPlanTier)
        return label.map {
            $0.uppercased().replacingOccurrences(of: #"(\d)X\b"#, with: "$1\u{00D7}", options: .regularExpression)
        }
    }

    /// Nil while offline or not connected: the row under the header says why instead.
    private func freshnessText(now: Date) -> String? {
        guard !isOffline, isConnected else { return nil }
        let seconds = Int(now.timeIntervalSince(controller.quotaState.lastUpdated))
        if seconds < 60 { return "Just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(minutes / 60) h ago"
    }

    // MARK: - Connection

    private struct ConnectionNote {
        let text: String
        let action: String
        let perform: StatusBarController.PopoverAction
    }

    /// Offline says why and tries again; with nothing connected yet, it leads to the tools. While
    /// the first poll is on its way nothing is known to be wrong, so it says nothing.
    private var connectionNote: ConnectionNote? {
        if isOffline {
            return ConnectionNote(text: controller.quotaState.offlineReason, action: "Try again", perform: .refresh)
        }
        if !isConnected, !controller.awaitingFirstPoll {
            return ConnectionNote(text: "Connect Claude Code or Codex to see your usage here.", action: "Set up",
                                  perform: .open(.settings(.tools)))
        }
        return nil
    }

    private func statusRow(_ note: ConnectionNote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(note.text)
                .font(BrandFonts.sans(12.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(note.action) { controller.perform(note.perform) }
                .buttonStyle(.plain)
                .font(BrandFonts.sans(12.5, weight: .bold))
                .foregroundStyle(isOffline ? PopoverPalette.criticalText : PopoverPalette.brandText)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isOffline ? PopoverPalette.criticalBackground : PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
        .foregroundStyle(isOffline ? PopoverPalette.criticalText : LauncherPalette.hotText)
        .padding(.horizontal, hPad)
    }

    // MARK: - Screensaver invite

    /// Shown until the screensaver is installed or the invite is dismissed, and only on builds
    /// that carry the screensaver.
    private var showScreensaverInvite: Bool {
        !screensaverInviteDismissed && !screensaverJustInstalled
            && !ScreensaverWatch.isInstalled && ScreensaverInstaller.bundledURL != nil
    }

    private var screensaverInvite: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Try the screensaver")
                    .font(BrandFonts.sans(14, weight: .bold))
                Text("Your usage, live on screen while your Mac is idle. Four styles to pick from.")
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    do {
                        try ScreensaverInstaller.install()
                        screensaverJustInstalled = true
                        ScreensaverInstaller.openScreenSaverSettings()
                    } catch {
                        screensaverInstallError = error.localizedDescription
                    }
                } label: {
                    Text("Install")
                        .font(BrandFonts.sans(13, weight: .semibold))
                        .foregroundStyle(LanternPalette.onInk)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(LanternPalette.ink, in: Capsule())
                }
                .buttonStyle(LanternPress())
                Button { screensaverInviteDismissed = true } label: {
                    Text("Not now")
                        .font(BrandFonts.sans(13, weight: .medium))
                        .foregroundStyle(LanternPalette.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if let screensaverInstallError {
                Text(screensaverInstallError)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.criticalText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
        .padding(.horizontal, hPad)
    }

    // MARK: - Town

    /// "<Name> wants to chat in town · Join". The whole row joins.
    private func townInviteRow(_ invite: TownInvite) -> some View {
        Button { controller.perform(.joinTown(inviteId: invite.inviteId)) } label: {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PopoverPalette.brandText)
                (Text(invite.rowText)
                    + Text(" · ").foregroundColor(LanternPalette.secondary)
                    + Text("Join").fontWeight(.bold).foregroundColor(PopoverPalette.brandText))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
            }
            .font(BrandFonts.sans(13, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lanternGroup(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(LanternPress(depth: 0.985))
        .help(invite.notificationBody)
        .padding(.horizontal, hPad)
    }

    // MARK: - Tools

    private var toolChips: some View {
        FlowLayout(spacing: 6) {
            ForEach(controller.sourceStatuses) { source in
                HStack(spacing: 6) {
                    Circle().fill(dotColor(source.statusLevel)).frame(width: 7, height: 7)
                    Text(source.displayName).font(BrandFonts.sans(12, weight: .semibold))
                    if let detail = chipDetail(source) {
                        Text(detail)
                            .font(BrandFonts.mono(11))
                            .foregroundStyle(LanternPalette.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(LanternPalette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(LanternPalette.cardLine))
                .help(Self.chipHelp(source))
            }
        }
        .padding(.horizontal, hPad)
    }

    /// Claude Code's quota already shows in the meters, so its chip only repeats a percentage
    /// when no real quota is available. Other tools (Codex) show their own rate-limit %.
    /// The status needs no word, the dot says it; hovering the chip spells it out.
    private func chipDetail(_ source: SourceStatus) -> String? {
        let pct = controller.displayPercent(for: source)
        let showsPct = pct > 0 && !(source.id == "claude-code" && realQuota?.fiveHourPct != nil)
        return showsPct ? "\(Int(pct.rounded()))%" : nil
    }

    /// The chip's tooltip: the status in a word, then when the tool was last seen.
    static func chipHelp(_ source: SourceStatus) -> String {
        let seen = source.lastSeenText
        switch source.statusLevel {
        case .active: return "Active. \(seen)"
        case .waiting: return seen.hasPrefix("Last seen") ? "Waiting. \(seen)" : seen
        case .disconnected: return "Off"
        }
    }

    private func dotColor(_ level: SourceStatus.StatusLevel) -> Color {
        switch level {
        case .active: PopoverPalette.seagrass
        case .waiting: PopoverPalette.dotWaiting
        case .disconnected: PopoverPalette.dotOff
        }
    }

    // MARK: - Footer

    /// The update or notifications note and the unread messages note, when there are any, then
    /// the way into the window.
    private var footer: some View {
        VStack(spacing: 8) {
            if let text = controller.bannerText {
                noteRow(text, action: controller.clientPolicy.level == .soft ? "Update" : "View") {
                    controller.perform(.banner)
                }
            }
            if controller.messagesUnread > 0 {
                noteRow(DirectMessageAlert.unreadText(controller.messagesUnread), action: "Read") {
                    controller.perform(.openMessages)
                }
            }
            HStack(spacing: 6) {
                LauncherOpenButton { controller.perform(.openApp) }
                LauncherRoundButton(help: "Refresh (\u{2318}R)") { controller.perform(refreshAction) } label: {
                    LineGlyph(data: HorizonGlyphs.refresh, size: 16)
                }
                .accessibilityLabel("Refresh")
                moreMenu
            }
        }
        .padding(.horizontal, hPad)
        .padding(.bottom, 14)
    }

    /// The soft update nudge, new notifications or unread messages: one slim row, the action at its end.
    private func noteRow(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Circle().fill(PopoverPalette.brand).frame(width: 7, height: 7)
                Text(text)
                    .font(BrandFonts.sans(12.5))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(action)
                    .font(BrandFonts.sans(12.5, weight: .bold))
                    .foregroundStyle(PopoverPalette.brandText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lanternGroup(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(LanternPress(depth: 0.985))
    }

    private var moreMenu: some View {
        Menu {
            Button("Settings\u{2026}") { controller.perform(.settings) }
            Button("Diagnostics & Logs") { controller.perform(.diagnostics) }
            Button("Check for Updates\u{2026}") { controller.perform(.checkForUpdates) }
            Divider()
            Button("Sign Out") { controller.perform(.signOut) }
            Button("Quit LobsterOne") { controller.perform(.quit) }
        } label: {
            Image(nsImage: Self.moreImage)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 36, height: 36)
        .background(LanternPalette.card, in: Circle())
        .overlay(Circle().strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
        .contentShape(Circle())
        .help("Settings, diagnostics, updates, sign out, quit")
        .accessibilityLabel("More")
    }

    /// The menu button draws its label through AppKit, so the glyph goes in as a template image.
    private static let moreImage = HorizonGlyphs.templateImage(
        HorizonGlyphs.more, viewBox: 24, size: 17, lineWidth: 1.8, description: "More")

    /// Invisible buttons so the popover keeps the old menu's key equivalents.
    private var shortcuts: some View {
        ZStack {
            Button("") { controller.perform(refreshAction) }.keyboardShortcut("r")
            if pages.count > 1 {
                ForEach(Array(pages.enumerated()), id: \.element) { index, value in
                    Button("") { page = value }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
            Button("") { controller.perform(.openApp) }.keyboardShortcut("o")
            Button("") { controller.perform(.dashboard) }.keyboardShortcut("d")
            Button("") { controller.perform(.settings) }.keyboardShortcut(",")
            Button("") { controller.perform(.quit) }.keyboardShortcut("q")
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: - Formatting

    /// The whole pace warning as a sentence, for the tooltip and for VoiceOver.
    static func paceSentence(_ warning: SessionPace.Warning, limit: SessionPace.Limit) -> String {
        "At this pace you'll hit the \(limit == .session ? "session" : "weekly") cap in about \(duration(minutes: warning.minutesToCap)), \(duration(minutes: warning.minutesCappedBeforeReset)) before it resets."
    }

    /// The warning in the two short lines a meter has room for.
    static func paceLines(_ warning: SessionPace.Warning) -> (cap: String, gap: String) {
        ("Cap in \(duration(minutes: warning.minutesToCap))", "\(duration(minutes: warning.minutesCappedBeforeReset)) before reset")
    }

    static func duration(minutes: Int) -> String {
        if minutes >= 24 * 60 {
            let d = minutes / (24 * 60), h = (minutes % (24 * 60) + 30) / 60
            if h == 24 { return "\(d + 1)d" }
            return h == 0 ? "\(d)d" : "\(d)d \(h)h"
        }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func dollars(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}

/// The tabs, watching the crew so Agents can carry a dot while someone needs a look.
private struct PopoverTabs: View {
    @Binding var page: PopoverPage
    let pages: [PopoverPage]
    @ObservedObject var team: TeamMonitor
    let infraNeedsSignIn: Bool

    var body: some View {
        var alerts: Set<PopoverPage> = []
        if !team.report.attention.isEmpty { alerts.insert(.team) }
        if infraNeedsSignIn { alerts.insert(.aws) }
        return PopoverPageSwitch(page: $page, pages: pages, alerts: alerts)
    }
}

/// The one dark button: opens the window where it was left, else at the Dashboard.
private struct LauncherOpenButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Open LobsterOne")
                    .font(BrandFonts.sans(13.5, weight: .bold))
                Text("\u{2318}O")
                    .font(BrandFonts.mono(12))
                    .opacity(0.6)
            }
            .foregroundStyle(LanternPalette.onInk)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(hovering ? LanternPalette.ink.opacity(0.85) : LanternPalette.ink, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
        .help("Open the LobsterOne window (\u{2318}O)")
    }
}

/// A round white button beside the dark one.
private struct LauncherRoundButton<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(LanternPalette.text)
                .frame(width: 36, height: 36)
                .background(LanternPalette.card, in: Circle())
                .overlay(Circle().strokeBorder(hovering ? LanternPalette.cardLineHover : LanternPalette.cardLine))
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress(depth: 0.92))
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Left-to-right wrapping layout for the tool chips (a third tool must not overflow the width).
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width && !row.indices.isEmpty {
                let y = row.y + row.height + spacing
                rows.append(Row(indices: [i], y: y, width: size.width, height: size.height))
                continue
            }
            row.indices.append(i)
            row.width = needed
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
