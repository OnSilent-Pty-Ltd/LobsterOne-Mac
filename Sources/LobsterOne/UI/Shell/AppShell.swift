import AppKit
import Combine
import SwiftUI

/// The app's one window: a sidebar of features, each opening to its pages, and the page on the
/// right. The menu bar's cards open it at the right page. Features move in one at a time; Settings
/// still has its own window and the sidebar's Settings row opens it.
enum ShellFeature: Hashable, CaseIterable {
    case awake, cleanUp

    var title: String {
        switch self {
        case .awake: "Awake"
        case .cleanUp: "Clean up"
        }
    }

    var symbol: String {
        switch self {
        case .awake: "moon"
        case .cleanUp: "internaldrive"
        }
    }
}

/// A page of the window: a feature and one of its pages.
enum ShellPlace: Hashable {
    case awake(AwakeView.Page)
    case cleanUp(DiskView.Page)

    var feature: ShellFeature {
        switch self {
        case .awake: .awake
        case .cleanUp: .cleanUp
        }
    }

    static func overview(_ feature: ShellFeature) -> ShellPlace {
        switch feature {
        case .awake: .awake(.overview)
        case .cleanUp: .cleanUp(.overview)
        }
    }
}

/// Where the window is, and the question it is asking, if any.
@MainActor
final class ShellRouter: ObservableObject {
    @Published var place: ShellPlace = .awake(.overview)
    @Published var question: DiskQuestion?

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

    func ask(_ question: DiskQuestion) { self.question = question }
}

@MainActor
final class AppShellWindow {
    static let shared = AppShellWindow()
    private var window: NSWindow?
    private let router = ShellRouter()

    /// Opens the window at `place`, or brings it forward and moves it there.
    func show(_ place: ShellPlace, awake: AwakeModel?, disk: DiskMonitor, openSettings: @escaping () -> Void) {
        router.question = nil
        router.place = place.feature == .awake && awake == nil ? .cleanUp(.overview) : place
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = AppShellView(router: router, awake: awake, disk: disk, openSettings: openSettings)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        // The content runs under the clear title bar, so the window is exactly the content's size.
        host.safeAreaRegions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.title = "LobsterOne"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = PopoverPalette.backgroundNS
        window.isReleasedWhenClosed = false
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct AppShellView: View {
    @ObservedObject var router: ShellRouter
    let awake: AwakeModel?
    @ObservedObject var disk: DiskMonitor
    let openSettings: () -> Void

    static let sidebarWidth: CGFloat = 232

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(LanternPalette.ground)
            Rectangle().fill(LanternPalette.groundLine).frame(width: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(DiskFont.sans(14))
        .overlay { if let question = router.question { DiskDialog(question: question) { router.question = nil } } }
        .animation(.easeOut(duration: 0.15), value: router.question?.id)
        .onChange(of: router.place.feature) { _, feature in
            if feature == .cleanUp { Task { await disk.refresh(ifOlderThan: 60) } }
        }
        .task { if router.place.feature == .cleanUp { await disk.refresh(ifOlderThan: 60) } }
    }

    @ViewBuilder
    private var content: some View {
        switch router.place {
        case .awake:
            if let awake { AwakeView(model: awake, page: router.awakePage, ask: router.ask) }
        case .cleanUp:
            DiskView(monitor: disk, page: router.cleanUpPage, ask: router.ask)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let awake {
                feature(.awake)
                if router.place.feature == .awake { AwakeSidebarPages(model: awake, page: router.awakePage) }
            }
            feature(.cleanUp)
            if router.place.feature == .cleanUp { DiskSidebarPages(page: router.cleanUpPage) }

            Spacer(minLength: 12)
            ShellFeatureRow(title: "Settings", symbol: "gearshape", open: false, action: openSettings)
            footer.padding(.top, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 52)
        .padding(.bottom, 14)
    }

    private func feature(_ feature: ShellFeature) -> some View {
        ShellFeatureRow(title: feature.title, symbol: feature.symbol, open: router.place.feature == feature) {
            router.place = .overview(feature)
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch router.place.feature {
        case .awake: if let awake { AwakeSidebarFooter(model: awake) }
        case .cleanUp: DiskSidebarFooter(monitor: disk)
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

/// A page under the open feature. Names only: what a page holds is said on the page.
struct ShellPageRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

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
                .background(selected ? LanternPalette.selected : hovering ? LanternPalette.rowHover : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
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
        var pages: [(AwakeView.Page, String)] = [
            (.overview, "Overview"), (.sessions, "Sessions"), (.agents, "Agents"), (.timer, "Timer"), (.apps, "Apps"),
        ]
        if model.lidAvailable { pages.append((.lid, "Lid closed")) }
        pages += [(.limits, "Limits"), (.log, "Log")]
        return ShellPages(pages: pages, page: $page)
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
        var pages: [(DiskView.Page, String)] = [(.overview, "Overview"), (.worktrees, "Worktrees")]
        pages += DiskView.kinds.map { (.items($0), DiskView.short($0)) }
        pages += [(.automation, "Automation"), (.sharing, "Sharing"), (.history, "History")]
        return ShellPages(pages: pages, page: $page)
    }
}

/// When the disk was last checked, and a way to check again.
struct DiskSidebarFooter: View {
    @ObservedObject var monitor: DiskMonitor

    var body: some View {
        HStack(spacing: 8) {
            if let activity = monitor.activity {
                DiskSpinner()
                Text(activity + "\u{2026}").lineLimit(1)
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
