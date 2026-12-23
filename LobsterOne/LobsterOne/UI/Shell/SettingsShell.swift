import SwiftUI

/// Settings' pages in the sidebar. Diagnostics and Logs open from About, so About stays lit on them.
/// Screensaver, Sounds and AWS are features of their own in the sidebar, so they are not listed here.
struct SettingsSidebarPages: View {
    @Binding var tab: SettingsTab

    private static let all: [(SettingsTab, String)] = [
        (.preferences, "General"), (.notifications, "Notifications"), (.tools, "Tools"), (.account, "Account"), (.about, "About"),
    ]

    /// Notifications and Tools are about features a focused edition doesn't have open.
    @MainActor static var pages: [(SettingsTab, String)] {
        Toolbox.shared.isOpen ? all : all.filter { $0.0 != .notifications && $0.0 != .tools }
    }

    var body: some View {
        VStack(spacing: 1) {
            ForEach(Self.pages, id: \.0) { target, title in
                ShellPageRow(title: title, selected: tab == target || (target == .about && tab.isUnderAbout)) { tab = target }
            }
        }
        .padding(.top, 2)
    }
}
