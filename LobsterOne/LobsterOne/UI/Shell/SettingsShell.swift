import SwiftUI

/// Settings' pages in the sidebar. Diagnostics and Logs open from About, so About stays lit on them.
/// Screensaver, Sounds and AWS are features of their own in the sidebar, so they are not listed here.
struct SettingsSidebarPages: View {
    @Binding var tab: SettingsTab

    static let pages: [(SettingsTab, String)] = [
        (.preferences, "General"), (.notifications, "Notifications"), (.tools, "Tools"), (.account, "Account"), (.about, "About"),
    ]

    var body: some View {
        VStack(spacing: 1) {
            ForEach(Self.pages, id: \.0) { target, title in
                ShellPageRow(title: title, selected: tab == target || (target == .about && tab.isUnderAbout)) { tab = target }
            }
        }
        .padding(.top, 2)
    }
}
