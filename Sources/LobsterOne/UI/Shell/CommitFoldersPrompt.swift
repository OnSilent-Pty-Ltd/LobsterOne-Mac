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
            CommitFoldersReview(height: 24, action: review)
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .padding(.vertical, 7)
        .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The orange "Review" that leads to the question.
private struct CommitFoldersReview: View {
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Review")
                .font(BrandFonts.sans(height / 2, weight: .semibold))
                .foregroundStyle(PopoverPalette.onBrand)
                .padding(.horizontal, height * 0.46)
                .frame(height: height)
                .background(PopoverPalette.brand, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
    }
}

private extension View {
    /// Tinted and outlined in the brand colour, so it stands out from the page's white cards.
    func commitFoldersCard() -> some View {
        background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(PopoverPalette.brand, lineWidth: 1.5).allowsHitTesting(false))
    }
}

/// At the top of the Dashboard: your lines in a guarded folder are not counted, and where to say
/// yes. Nothing once the person has answered.
struct CommitFoldersStrip: View {
    @ObservedObject var service: DashboardService
    let review: () -> Void
    @AppStorage(CommitFolders.declinedKey) private var declined = false

    var body: some View {
        let folders = service.commitFolders.waiting
        // Without a session the Leaderboard asks to sign in first, so Review would lead nowhere.
        if !folders.isEmpty && !declined && !service.boardsNeedSignIn {
            HStack(spacing: 12) {
                Text("Your lines in \(DiskAccess.list(folders)) aren\u{2019}t counted.")
                    .font(BrandFonts.sans(14, weight: .semibold))
                    .foregroundStyle(LanternPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                CommitFoldersReview(height: 30, action: review)
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .commitFoldersCard()
            .padding(.bottom, 8)
        }
    }
}

/// On the Leaderboard after "Not now", or when macOS refuses: one line on why commits are not
/// counted. Nothing when there is nothing to say.
struct CommitFoldersLine: View {
    let folders: CommitFolders
    let review: () -> Void

    var body: some View {
        if !folders.waiting.isEmpty {
            line("Commits in \(DiskAccess.list(folders.waiting)) aren\u{2019}t counted.", button: "Review", action: review)
        } else if !folders.blocked.isEmpty {
            line("macOS is not letting LobsterOne look in \(DiskAccess.list(folders.blocked)), so commits there aren\u{2019}t counted.",
                 button: "Open Settings", warning: true) { NSWorkspace.shared.open(DiskAccess.settingsURL) }
                .help("Allow it under Privacy & Security, Files and Folders.")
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

/// On the Leaderboard: asks to count commits in the folders macOS guards. Says before macOS asks
/// what is read, what is sent, and what follows.
struct CommitFoldersQuestion: View {
    @ObservedObject var service: DashboardService
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your lines in \(DiskAccess.list(service.commitFolders.waiting)) aren\u{2019}t counted")
                .font(BrandFonts.sans(20, weight: .bold))
                .tracking(-0.4)
                .fixedSize(horizontal: false, vertical: true)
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
                LanternButton(title: service.checkingCommits ? "Checking" : "Count my commits", cta: true, busy: service.checkingCommits) {
                    Task { await service.countCommits() }
                }
                .disabled(service.checkingCommits)
                LanternButton(title: "Not now", action: decline)
            }
        }
        .foregroundStyle(LanternPalette.text)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .commitFoldersCard()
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
}
