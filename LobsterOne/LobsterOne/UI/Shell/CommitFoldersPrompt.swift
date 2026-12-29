import SwiftUI

/// Under the popover's Lines board: commits in a guarded folder are not counted, and where to say yes.
struct CommitFoldersNotice: View {
    let folders: [String]
    let review: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("Commits in \(DiskAccess.list(folders)) aren\u{2019}t counted yet.")
                .font(BrandFonts.sans(12, weight: .medium))
                .foregroundStyle(LanternPalette.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: review) {
                Text("Review")
                    .font(BrandFonts.sans(12, weight: .semibold))
                    .foregroundStyle(PopoverPalette.onBrand)
                    .padding(.horizontal, 11)
                    .frame(height: 24)
                    .background(PopoverPalette.brand, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(LanternPress())
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .padding(.vertical, 7)
        .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// On the Leaderboard: asks to count commits in the folders macOS guards, or says in one line why
/// they are not counted. Nothing when there is nothing to say.
struct CommitFoldersPrompt: View {
    @ObservedObject var service: DashboardService
    @AppStorage(CommitFolders.declinedKey) private var declined = false
    /// The quiet line's Review was pressed: the whole question again.
    @State private var reviewing = false

    var body: some View {
        let folders = service.commitFolders
        if !folders.waiting.isEmpty {
            if declined && !reviewing {
                line("Commits in \(DiskAccess.list(folders.waiting)) aren\u{2019}t counted.", button: "Review") { reviewing = true }
            } else {
                question(DiskAccess.list(folders.waiting))
            }
        } else if !folders.blocked.isEmpty {
            line("macOS is not letting LobsterOne look in \(DiskAccess.list(folders.blocked)), so commits there aren\u{2019}t counted.",
                 button: "Open Settings", warning: true) { NSWorkspace.shared.open(DiskAccess.settingsURL) }
                .help("Allow it under Privacy & Security, Files and Folders.")
        }
    }

    /// Said before macOS asks: what is read, what is sent, and what follows.
    private func question(_ list: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Count your commits in \(list)?")
                .font(BrandFonts.sans(17, weight: .bold))
                .tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text("Claude Code worked there. Lines on the board come from its commits.")
                .font(BrandFonts.sans(13.5))
                .foregroundStyle(LanternPalette.secondary)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 9) {
                point("eye", "The app reads the git history of the repositories there, on this Mac.")
                point("arrow.up.circle", "It sends each commit\u{2019}s time and its lines added and removed. No code, names or messages.")
                point("hand.raised", "macOS may ask you to confirm, once per folder.")
            }
            .padding(.vertical, 16)
            HStack(spacing: 8) {
                LanternButton(title: service.checkingCommits ? "Checking" : "Count commits in \(list)", primary: true, busy: service.checkingCommits) {
                    Task { await service.countCommits() }
                }
                .disabled(service.checkingCommits)
                LanternButton(title: "Not now") {
                    declined = true
                    reviewing = false
                }
            }
        }
        .foregroundStyle(LanternPalette.text)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lanternGroup()
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PopoverPalette.brandText)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .font(BrandFonts.sans(13.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func line(_ text: String, button: String, warning: Bool = false, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text)
                .font(BrandFonts.sans(13, weight: .medium))
                .foregroundStyle(warning ? PopoverPalette.warningText : LanternPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            LanternButton(title: button, action: action)
        }
        .padding(.leading, 16)
        .padding(.trailing, 9)
        .padding(.vertical, 8)
        .background(warning ? PopoverPalette.warningBackground : PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
    }
}
