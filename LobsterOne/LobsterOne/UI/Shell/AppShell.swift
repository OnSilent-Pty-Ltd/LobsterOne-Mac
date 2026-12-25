import AppKit
import Combine
import SwiftUI

/// The app's one window: a sidebar of features, each opening to its pages, and the page on the
/// right; Settings sits at the bottom of the sidebar. The menu bar opens it at the right page.
enum ShellFeature: Hashable, CaseIterable {
    case dashboard, leaderboard, awake, cleanUp, crew, aws, screensaver, sounds, widgets, settings

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .leaderboard: "Leaderboard"
        case .awake: "Awake"
        case .cleanUp: "Clean up"
        case .crew: "Crew"
        case .aws: "Infra costs"
        case .screensaver: "Screensaver"
        case .sounds: "Sounds"
        case .widgets: "Widgets"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "chart.bar"
        case .leaderboard: "trophy"
        case .awake: "moon"
        case .cleanUp: "internaldrive"
        case .crew: "person.2"
        case .aws: "dollarsign.circle"
        case .screensaver: "display"
        case .sounds: "speaker.wave.2"
        case .widgets: "rectangle.3.group"
        case .settings: "gearshape"
        }
    }
}

/// A page of the window: a feature and one of its pages. Screensaver, Sounds and Infra costs are
/// Settings tabs of their own, shown as features.
enum ShellPlace: Hashable {
    /// One page: your own day, each tile opening its page on the web.
    case dashboard
    /// One page: you against everyone, today's race and your ranks.
    case leaderboard
    case awake(AwakeView.Page)
    case cleanUp(DiskView.Page)
    case crew(CrewPage)
    /// One page: the desktop widgets, and how to add one.
    case widgets
    case settings(SettingsTab)

    var feature: ShellFeature {
        switch self {
        case .dashboard: .dashboard
        case .leaderboard: .leaderboard
        case .awake: .awake
        case .cleanUp: .cleanUp
        case .crew: .crew
        case .widgets: .widgets
        case .settings(.aws): .aws
        case .settings(.screensaver): .screensaver
        case .settings(.sounds): .sounds
        case .settings: .settings
        }
    }

    static func overview(_ feature: ShellFeature) -> ShellPlace {
        switch feature {
        case .dashboard: .dashboard
        case .leaderboard: .leaderboard
        case .awake: .awake(.overview)
        case .cleanUp: .cleanUp(.overview)
        case .crew: .crew(.overview)
        case .aws: .settings(.aws)
        case .screensaver: .settings(.screensaver)
        case .sounds: .settings(.sounds)
        case .widgets: .widgets
        case .settings: .settings(.preferences)
        }
    }
}

/// What the window shows, handed over by the app when the window opens.
@MainActor
struct ShellParts {
    var dashboard: DashboardService
    var awake: AwakeModel?
    var disk: DiskMonitor
    var team: TeamMonitor
    var calendar: CrewCalendarMonitor
    /// False while the crew is switched off; the sidebar leaves Crew out.
    var crewEnabled: Bool
    var settingsRouter: SettingsRouter
    /// Builds Settings with the app's hooks. Called each time the window opens, so the pages read
    /// fresh account and tool state.
    var makeSettings: () -> SettingsView
    /// Opens the sign-in window, for the pages that need an account.
    var signIn: () -> Void
}

/// Where the window is, and the question it is asking, if any. Keeps Settings' own tab in step,
/// both ways, so its in-page links (About to Diagnostics, AWS to Notifications) move the sidebar.
@MainActor
final class ShellRouter: ObservableObject {
    @Published var place: ShellPlace = .awake(.overview) {
        didSet {
            if case .settings(let tab) = place, settings?.tab != tab { settings?.tab = tab }
        }
    }
    @Published var question: DiskQuestion?
    private weak var settings: SettingsRouter?
    private var follow: AnyCancellable?

    func attach(_ settings: SettingsRouter) {
        guard self.settings !== settings else { return }
        self.settings = settings
        follow = settings.$tab.sink { [weak self] tab in
            guard let self, case .settings(let shown) = self.place, shown != tab else { return }
            self.place = .settings(tab)
        }
    }

    var awakePage: Binding<AwakeView.Page> {
        Binding(
            get: { if case .awake(let page) = self.place { page } else { .overview } },
            set: { self.place = .awake($0) })
    }

    var cleanUpPage: Binding<DiskView.Page> {
        Binding(
            get: { if case .cleanUp(let page) = self.place { page } else { .overview } },
            set: { self.place = .cleanUp($0) })
    }

    var crewPage: Binding<CrewPage> {
        Binding(
            get: { if case .crew(let page) = self.place { page } else { .overview } },
            set: { self.place = .crew($0) })
    }

    var settingsTab: Binding<SettingsTab> {
        Binding(
            get: { if case .settings(let tab) = self.place { tab } else { .preferences } },
            set: { self.place = .settings($0) })
    }

    func ask(_ question: DiskQuestion) { self.question = question }
}

@MainActor
final class AppShellWindow {
    static let shared = AppShellWindow()
    /// Set by the app at launch.
    var parts: (() -> ShellParts?)?
    /// Where the window opens. Tests put theirs off screen.
    var position: @MainActor (NSWindow) -> Void = { $0.center() }
    private var window: RestingWindow?
    /// Held by the window, which lets it go when it closes on a page that is not kept.
    private weak var host: NSHostingController<AppShellView>?
    private let router = ShellRouter()

    /// Opens the window at `place`, or brings it forward and moves it there.
    func show(_ place: ShellPlace) {
        guard let parts = parts?() else { return }
        router.attach(parts.settingsRouter)
        router.question = nil
        let left = router.place
        // In a focused edition, a page that isn't open gives way to the feature it is about.
        let toolbox = Toolbox.shared
        let place = toolbox.offers(place.feature) ? place : toolbox.focus.first.map { .overview($0.feature) } ?? place
        router.place = switch place.feature {
        case .awake where parts.awake == nil: .cleanUp(.overview)
        case .crew where !parts.crewEnabled: .cleanUp(.overview)
        default: place
        }
        // Closed on this page earlier today, the window comes back as it was left, down to a
        // half-typed line. A page from another day is made again, so the calendar opens on this week.
        let comesBack = left == router.place && keepsPage && window?.closedAt.map(Calendar.current.isDateInToday) == true
        if let window, let host, window.isOpen || comesBack {
            if !window.isOpen {
                host.rootView = AppShellView(router: router, parts: parts, settings: parts.makeSettings())
                position(window)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = AppShellView(router: router, parts: parts, settings: parts.makeSettings())
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        // The content runs under the clear title bar, so the window is exactly the content's size.
        host.safeAreaRegions = []
        let window = RestingWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.title = "LobsterOne"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = PopoverPalette.backgroundNS
        window.isReleasedWhenClosed = false
        window.keepsContent = { [weak self] in self?.keepsPage ?? false }
        self.window = window
        self.host = host
        position(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() { window?.close() }

    /// Settings is not kept: it holds what it read when the window opened, and the keys typed or
    /// made there go with the window. Nor is Widgets, which has nothing to keep.
    private var keepsPage: Bool {
        switch router.place {
        case .settings, .widgets: false
        default: true
        }
    }

    /// After signing in with the window open: Settings holds what it read when the window opened,
    /// so it is made again. The page on show stays put.
    func accountChanged() {
        guard let host, window?.isOpen == true, let parts = parts?() else { return }
        host.rootView = AppShellView(router: router, parts: parts, settings: parts.makeSettings())
    }

    /// Where the window is, or nil before it has first opened. The popover's Open button goes back here.
    var place: ShellPlace? { window == nil ? nil : router.place }
}

struct AppShellView: View {
    @ObservedObject var router: ShellRouter
    let parts: ShellParts
    let settings: SettingsView
    @ObservedObject private var disk: DiskMonitor
    @ObservedObject private var toolbox = Toolbox.shared
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(router: ShellRouter, parts: ShellParts, settings: SettingsView) {
        self.router = router
        self.parts = parts
        self.settings = settings
        self.disk = parts.disk
    }

    static let sidebarWidth: CGFloat = 188
    /// Collapsed, the sidebar is a rail of feature icons: one click still reaches any feature.
    /// Wide enough that the window's three buttons (about 74 points from the edge) stay on it.
    static let railWidth: CGFloat = 78
    @AppStorage("shellSidebarCollapsed") private var collapsed = false
    /// Whether the page on show has an action bar along its foot.
    @State private var barShown = false

    /// The features in the sidebar, top to bottom; Settings sits apart at the bottom.
    private var features: [ShellFeature] {
        var features: [ShellFeature] = [.dashboard, .leaderboard]
        if parts.crewEnabled { features.append(.crew) }
        if parts.awake != nil { features.append(.awake) }
        features += [.cleanUp, .aws, .screensaver, .sounds, .widgets]
        return features.filter(toolbox.offers)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: collapsed ? Self.railWidth : Self.sidebarWidth)
                .clipped()
                .frame(maxHeight: .infinity, alignment: .top)
                .background(LanternPalette.ground)
            Rectangle().fill(LanternPalette.groundLine).frame(width: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // Each page fades in over the last, so moving around reads as one place changing.
                .id(router.place)
                .transition(.opacity)
                // Kept above the page's action bar, when it has one.
                .overlay(alignment: .bottomTrailing) { if collapsed { pager.padding(18).padding(.bottom, barShown ? 64 : 0) } }
                .onPreferenceChange(LanternActionBarShown.self) { barShown = $0 }
        }
        .environment(\.shellPill, pill)
        // The sidebar's pill glides to the new page and the open feature unfolds, together.
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: router.place)
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        // Warmer than white, so cards stand off the page on every screen.
        .background(LanternPalette.canvas)
        .foregroundStyle(PopoverPalette.text)
        .font(DiskFont.sans(14))
        .overlay { if let question = router.question { DiskDialog(question: question) { router.question = nil } } }
        .animation(.easeOut(duration: 0.15), value: router.question?.id)
        .onChange(of: router.place.feature) { _, feature in
            if feature == .cleanUp { Task { await disk.refresh(ifOlderThan: 60) } }
        }
        .task { if router.place.feature == .cleanUp { await disk.refresh(ifOlderThan: 60) } }
        .restsOffScreen()
    }

    @ViewBuilder
    private var content: some View {
        switch router.place {
        case .dashboard:
            DashboardView(service: parts.dashboard, signIn: parts.signIn) { router.place = $0 }
        case .leaderboard:
            LeaderboardView(service: parts.dashboard, signIn: parts.signIn) { router.place = $0 }
        case .awake:
            if let awake = parts.awake { AwakeView(model: awake, page: router.awakePage, ask: router.ask) }
        case .cleanUp:
            DiskView(monitor: disk, page: router.cleanUpPage, ask: router.ask)
        case .crew:
            CrewView(team: parts.team, calendar: parts.calendar, page: router.crewPage, ask: router.ask)
        case .widgets:
            WidgetsPage(service: parts.dashboard, signIn: parts.signIn)
        case .settings:
            settings
        }
    }

    // MARK: Paging, while the sidebar is folded

    /// The open feature's pages, in sidebar order.
    private var siblings: [(place: ShellPlace, title: String)] {
        switch router.place.feature {
        case .awake: AwakeSidebarPages.pages(lid: parts.awake?.lidAvailable ?? false).map { (.awake($0.0), $0.1) }
        case .cleanUp: DiskSidebarPages.pages.map { (.cleanUp($0.0), $0.1) }
        case .crew: CrewSidebarPages.pages.map { (.crew($0.0), $0.1) }
        case .settings: SettingsSidebarPages.pages.map { (.settings($0.0), $0.1) }
        case .dashboard, .leaderboard, .aws, .screensaver, .sounds, .widgets: []
        }
    }

    /// Where the open page sits among them. Diagnostics and Logs count as About; a page with no
    /// row of its own (a crew member's changes) has no place, and the pager hides.
    private var position: Int? {
        if case .settings(let tab) = router.place, tab.isUnderAbout {
            return siblings.firstIndex { $0.place == .settings(.about) }
        }
        return siblings.firstIndex { $0.place == router.place }
    }

    @ViewBuilder
    private var pager: some View {
        let pages = siblings
        if pages.count > 1, let index = position {
            ShellPager(title: pages[index].title,
                       previous: index > 0 ? { router.place = pages[index - 1].place } : nil,
                       next: index < pages.count - 1 ? { router.place = pages[index + 1].place } : nil)
        }
    }

    // MARK: Sidebar

    @ViewBuilder
    private var sidebar: some View {
        if collapsed { rail } else { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                collapseButton
            }
            .frame(height: 24)
            .padding(.top, 8)
            .padding(.bottom, 20)

            ForEach(features, id: \.self) { feature in
                featureRow(feature)
                if router.place.feature == feature { pages(feature) }
            }

            Spacer(minLength: 12)
            if !toolbox.isOpen { UnlockSidebarCard(action: parts.signIn).padding(.bottom, 12) }
            featureRow(.settings)
            if router.place.feature == .settings { pages(.settings) }
            footer.padding(.top, 10)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
    }

    /// The collapsed sidebar: the toggle under the window's buttons, then one icon per feature.
    private var rail: some View {
        VStack(spacing: 4) {
            collapseButton.padding(.bottom, 10)
            ForEach(features, id: \.self) { railButton($0) }
            Spacer(minLength: 12)
            if !toolbox.isOpen {
                ShellRailButton(title: "Unlock the full toolbox, free", symbol: "lock.open", open: false, action: parts.signIn)
            }
            railButton(.settings)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
        .padding(.bottom, 14)
    }

    private var collapseButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9)) { collapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(PopoverPalette.secondary)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(LanternPress(depth: 0.9))
        .help(collapsed ? "Show the sidebar" : "Hide the sidebar")
        .accessibilityLabel(collapsed ? "Show the sidebar" : "Hide the sidebar")
    }

    private func railButton(_ feature: ShellFeature) -> some View {
        ShellRailButton(title: feature.title, symbol: feature.symbol, open: router.place.feature == feature) {
            router.place = .overview(feature)
        }
    }

    private func featureRow(_ feature: ShellFeature) -> some View {
        ShellFeatureRow(title: feature.title, symbol: feature.symbol, open: router.place.feature == feature) {
            router.place = .overview(feature)
        }
    }

    /// The open feature's pages. A feature that is one page shows none.
    @ViewBuilder
    private func pages(_ feature: ShellFeature) -> some View {
        switch feature {
        case .awake: if let awake = parts.awake { AwakeSidebarPages(model: awake, page: router.awakePage) }
        case .cleanUp: DiskSidebarPages(page: router.cleanUpPage)
        case .crew: CrewSidebarPages(page: router.crewPage)
        case .settings: SettingsSidebarPages(tab: router.settingsTab)
        case .dashboard, .leaderboard, .aws, .screensaver, .sounds, .widgets: EmptyView()
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch router.place.feature {
        case .awake: if let awake = parts.awake { AwakeSidebarFooter(model: awake) }
        case .cleanUp: DiskSidebarFooter(monitor: disk)
        default: EmptyView()
        }
    }
}

// MARK: - Sidebar rows

/// A feature in the sidebar. The open one is bold, its symbol in the brand colour.
struct ShellFeatureRow: View {
    let title: String
    let symbol: String
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(open ? PopoverPalette.brand : PopoverPalette.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(BrandFonts.sans(14, weight: open ? .bold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(hovering ? LanternPalette.rowHover : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .foregroundStyle(LanternPalette.text)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// The page before and after, with the open page's name between, for when the sidebar is folded.
/// ⌘[ and ⌘] do the same.
struct ShellPager: View {
    let title: String
    let previous: (() -> Void)?
    let next: (() -> Void)?

    var body: some View {
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous page", previous).keyboardShortcut("[", modifiers: .command)
            Text(title)
                .font(BrandFonts.sans(12.5, weight: .semibold))
                .foregroundStyle(LanternPalette.text)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .contentTransition(.opacity)
            arrow("chevron.right", "Next page", next).keyboardShortcut("]", modifiers: .command)
        }
        .padding(4)
        .background(LanternPalette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }

    private func arrow(_ symbol: String, _ label: String, _ action: (() -> Void)?) -> some View {
        ShellPagerArrow(symbol: symbol, action: action ?? {})
            .disabled(action == nil)
            .help(label)
            .accessibilityLabel(label)
    }
}

private struct ShellPagerArrow: View {
    let symbol: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LanternPalette.text)
                .frame(width: 28, height: 28)
                .background(hovering && enabled ? LanternPalette.rowHover : .clear, in: Circle())
                .opacity(enabled ? 1 : 0.3)
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress(depth: 0.9))
        .onHover { hovering = $0 }
    }
}

/// A feature in the collapsed sidebar: its icon, its name as a tooltip.
struct ShellRailButton: View {
    let title: String
    let symbol: String
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(open ? PopoverPalette.brand : PopoverPalette.secondary)
                .frame(width: 40, height: 36)
                .background(open ? LanternPalette.selected : hovering ? LanternPalette.rowHover : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(LanternPress(depth: 0.94))
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// A page under the open feature. Names only: what a page holds is said on the page.
struct ShellPageRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.shellPill) private var pill

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? LanternPalette.text : LanternPalette.secondary)
                .lineLimit(1)
                .padding(.leading, 37)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8).fill(LanternPalette.selected).pillGeometry(pill)
                    } else if hovering {
                        RoundedRectangle(cornerRadius: 8).fill(LanternPalette.rowHover)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A list of pages under a feature.
struct ShellPages<Page: Hashable>: View {
    let pages: [(Page, String)]
    @Binding var page: Page

    var body: some View {
        VStack(spacing: 1) {
            ForEach(pages, id: \.0) { target, title in
                ShellPageRow(title: title, selected: page == target) { page = target }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
    }
}

// MARK: - Each feature's pages and footer

struct AwakeSidebarPages: View {
    @ObservedObject var model: AwakeModel
    @Binding var page: AwakeView.Page

    var body: some View {
        ShellPages(pages: Self.pages(lid: model.lidAvailable), page: $page)
    }

    static func pages(lid: Bool) -> [(AwakeView.Page, String)] {
        var pages: [(AwakeView.Page, String)] = [
            (.overview, "Overview"), (.sessions, "Sessions"), (.agents, "Agents"), (.timer, "Timer"), (.apps, "Apps"),
        ]
        if lid { pages.append((.lid, "Lid closed")) }
        return pages + [(.limits, "Limits"), (.log, "Log")]
    }
}

struct AwakeSidebarFooter: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        let power = model.power
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(power.onPower ? "On power" : "On battery")
                Spacer(minLength: 0)
                Text("\(power.battery)%").font(BrandFonts.mono(12))
            }
            .font(BrandFonts.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(LanternPalette.groundLine)
                    Capsule()
                        .fill(power.battery <= 20 && !power.onPower ? PopoverPalette.critical : PopoverPalette.seagrass)
                        .frame(width: geo.size.width * CGFloat(min(100, max(0, power.battery))) / 100)
                }
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }
}

struct DiskSidebarPages: View {
    @Binding var page: DiskView.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShellPages(pages: Self.cleanUp, page: $page)
            Text("Keep it fast")
                .font(BrandFonts.sans(10.5, weight: .bold))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(PopoverPalette.tertiary)
                .padding(.leading, 37)
                .padding(.top, 4)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ShellPages(pages: Self.fast, page: $page)
        }
    }

    @MainActor static var cleanUp: [(DiskView.Page, String)] {
        [(.overview, "Overview"), (.worktrees, "Worktrees")]
            + DiskView.kinds.filter { $0 != .simulator }.map { (.items($0), DiskView.short($0)) }
            + [(.automation, "Automation"), (.sharing, "Sharing"), (.history, "History")]
    }

    /// Things macOS does behind the agents' backs.
    @MainActor static var fast: [(DiskView.Page, String)] {
        [(.spotlight, "Spotlight"), (.backups, "Backups"), (.icloud, "iCloud"), (.items(.simulator), "Simulators")]
    }

    @MainActor static var pages: [(DiskView.Page, String)] { cleanUp + fast }
}

/// When the disk was last checked, and a way to check again.
struct DiskSidebarFooter: View {
    @ObservedObject var monitor: DiskMonitor

    var body: some View {
        HStack(spacing: 8) {
            if let activity = monitor.activity {
                LanternDots(size: 5)
                Text(activity).lineLimit(1)
            } else {
                Text(monitor.scannedAt.map { "Checked \(TeamFormat.when($0, now: Date()))" } ?? "").lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { Task { await monitor.refresh() } } label: {
                LineGlyph(data: HorizonGlyphs.refresh, size: 14).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(monitor.isBusy)
            .opacity(monitor.isBusy ? 0.35 : 1)
            .help("Check again")
            .accessibilityLabel("Check again")
        }
        .font(BrandFonts.sans(12))
        .foregroundStyle(PopoverPalette.secondary)
        .padding(.leading, 10)
    }
}

// MARK: - The sidebar's pill

private struct ShellPillKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Shared by every page row, so the one pill moves between them instead of blinking.
    var shellPill: Namespace.ID? {
        get { self[ShellPillKey.self] }
        set { self[ShellPillKey.self] = newValue }
    }
}

private extension View {
    @ViewBuilder
    func pillGeometry(_ namespace: Namespace.ID?) -> some View {
        if let namespace { matchedGeometryEffect(id: "shell.pill", in: namespace) } else { self }
    }
}
