import SwiftUI

/// The popover: the launcher, or in a focused edition the one feature it is about.
struct PopoverRoot: View {
    let controller: StatusBarController
    @ObservedObject var toolbox = Toolbox.shared

    var body: some View {
        Group {
            if toolbox.isOpen {
                MenuPopoverView(controller: controller)
            } else {
                FocusedPopoverView(controller: controller, focus: toolbox.focus)
            }
        }
        .restsOffScreen()
    }
}

/// A focused edition's popover: its feature, how it stands, and the way to the rest.
struct FocusedPopoverView: View {
    @ObservedObject var controller: StatusBarController
    let focus: [Edition]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                ClawMark(size: 22)
                Text("LobsterOne").font(BrandFonts.sans(15, weight: .heavy)).tracking(-0.15)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)

            ForEach(focus, id: \.self) { edition in
                switch edition {
                case .screensaver: FocusedScreensaverCard(isShown: controller.popoverOpen) { controller.perform(.openURL(Constants.screensaverHelpURL)) }
                }
            }
            UnlockRow { controller.perform(.signIn) }
            HStack(spacing: 6) {
                LauncherOpenButton { controller.perform(.openApp) }
                more
            }
        }
        .padding(14)
        .frame(width: MenuPopoverView.width)
        .background(LauncherPalette.ground)
        .foregroundStyle(LanternPalette.text)
        .font(BrandFonts.sans(14))
        .background(shortcuts)
    }

    private var more: some View {
        Image(nsImage: MenuPopoverView.moreImage)
            .foregroundStyle(LanternPalette.text)
            .frame(width: 36, height: 36)
            .background(LanternPalette.card, in: Circle())
            .overlay(Circle().strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
            .overlay(PopUpMenuArea(items: [
                .init("Settings\u{2026}") { controller.perform(.settings) },
                .init("Help") { controller.perform(.openURL(Constants.helpURL)) },
                .init("Check for Updates\u{2026}") { controller.perform(.checkForUpdates) },
                .separator,
                .init("Quit LobsterOne") { controller.perform(.quit) },
            ]))
            .help("Settings, help, updates, quit")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("More")
            .accessibilityAddTraits(.isButton)
    }

    private var shortcuts: some View {
        ZStack {
            Button("") { controller.perform(.openApp) }.keyboardShortcut("o")
            Button("") { controller.perform(.settings) }.keyboardShortcut(",")
            Button("") { controller.perform(.quit) }.keyboardShortcut("q")
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// The screensaver as it is set, whether macOS uses it, and the next thing to do about it.
private struct FocusedScreensaverCard: View {
    let isShown: Bool
    let openHelp: () -> Void
    @State private var problem: String?
    @State private var installed = ScreensaverInstaller.isInstalled
    @State private var system = ScreensaverSystemState.read()

    private var style: ScreensaverStyle { ScreensaverInstaller.chosenStyle }
    private var inUse: Bool { installed && system.choice == .lobsterOne }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image = ScreensaverStill.image(style, snowing: ScreensaverInstaller.snow.isSnowing(at: Date())) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(!installed ? "Not installed yet" : inUse ? "Your screensaver" : "Installed, not chosen yet")
                        .font(BrandFonts.sans(14, weight: .bold))
                    Text(problem ?? (!installed ? "It takes a few seconds." : inUse ? ScreensaverSystemState.timingTitle(system.idleSeconds)
                         : "Choose LobsterOne in System Settings."))
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(problem == nil ? LanternPalette.secondary : PopoverPalette.criticalText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if inUse {
                    LanternButton(title: "Start now", primary: true) { ScreensaverInstaller.startNow() }
                } else {
                    LanternButton(title: installed ? "Choose" : "Install", primary: true) {
                        if installed { ScreensaverInstaller.openScreenSaverSettings() } else { install() }
                    }
                }
            }
            .padding(14)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            HelpLinkRow(title: "How to install it", action: openHelp)
        }
        .lanternGroup()
        .onChange(of: isShown) { _, shown in if shown { look() } }
        .onAppear { look() }
    }

    /// Installs, then opens the picker: only the person can choose the screensaver.
    private func install() {
        do {
            try ScreensaverInstaller.install()
            problem = nil
            look()
            if !inUse { ScreensaverInstaller.openScreenSaverSettings() }
        } catch {
            problem = "Couldn't install it: \(error.localizedDescription)"
        }
    }

    private func look() {
        #if DEBUG
        if let made = SettingsView.screensaverStateOverride {
            (installed, system) = (made.installed, made.system)
            return
        }
        #endif
        installed = ScreensaverInstaller.isInstalled
        system = .read()
    }
}

/// A line that opens a help article in the browser.
private struct HelpLinkRow: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(BrandFonts.sans(13, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(PopoverPalette.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(hovering ? LanternPalette.rowHover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Opens the help center in your browser")
        .accessibilityHint("Opens the help center in your browser")
    }
}

/// The way out of a focused edition: everything else is already here, and an account opens it.
struct UnlockRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unlock the full toolbox, free")
                        .font(BrandFonts.sans(13.5, weight: .bold))
                        .foregroundStyle(PopoverPalette.brandText)
                    Text("Limits, leaderboards, stay awake, sounds and more. Sign in to open them.")
                        .font(BrandFonts.sans(12))
                        .foregroundStyle(LauncherPalette.hotText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LauncherChevron(hot: true, hovering: hovering)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).fill(PopoverPalette.brand.opacity(hovering ? 0.06 : 0)).allowsHitTesting(false))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(LanternPress(depth: 0.985))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The same offer at the foot of the window's sidebar.
struct UnlockSidebarCard: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Unlock the full toolbox")
                .font(BrandFonts.sans(13, weight: .bold))
            Text("Everything else is already in this app. A free account opens it.")
                .font(BrandFonts.sans(12))
                .foregroundStyle(LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LanternButton(title: "Sign in", primary: true, action: action)
                .padding(.top, 6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(LanternPalette.text)
        .lanternGroup(12)
    }
}
