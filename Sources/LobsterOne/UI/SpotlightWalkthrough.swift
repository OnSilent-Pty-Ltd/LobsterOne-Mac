import AppKit
import SwiftUI

/// Leaving a folder out of Spotlight, one click at a time. The list Spotlight obeys sits behind a
/// button at the bottom of its settings page, in a sheet macOS opens no other way, so each step plays
/// a short loop of a simplified System Settings (drawn here, not a screenshot) with a pointer doing
/// the click, next to the button that does that step's part from here.
struct SpotlightWalkthrough: View {
    let folders: [SpotlightGuard.Folder]
    /// The person pressed Done: count these folders again over the next minutes.
    let done: () -> Void

    @State private var step = 0

    private struct Step {
        let title: String
        let detail: String
    }

    private var steps: [Step] {
        [
            Step(title: "Open Spotlight settings",
                 detail: "System Settings opens on Spotlight."),
            Step(title: "Click Search Privacy\u{2026}",
                 detail: "It's the button at the very bottom right of the Spotlight page, below the switches."),
            Step(title: folders.count == 1 ? "Drag the folder into the list" : "Drag the folders into the list",
                 detail: "Show \(folders.count == 1 ? "it" : "them") in Finder, then drag into the list. Or press + under the list and pick \(folders.count == 1 ? "it" : "each one")."),
            Step(title: "Enter your password, then Done",
                 detail: "macOS asks for it to change the list. LobsterOne counts again over the next few minutes and marks \(folders.count == 1 ? "the folder" : "each folder") Not indexed."),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Step \(step + 1) of \(steps.count)")
                    .font(BrandFonts.sans(12, weight: .semibold))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
                Text(folders.map(\.title).joined(separator: ", "))
                    .font(BrandFonts.sans(12))
                    .foregroundStyle(PopoverPalette.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(steps[step].title)
                    .font(BrandFonts.sans(20, weight: .bold))
                Text(steps[step].detail)
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SpotlightScene(step: step, folder: folders.first.map { URL(fileURLWithPath: $0.paths[0]).lastPathComponent } ?? "Code")
                .frame(width: 460, height: 270)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(PopoverPalette.lineStrong))
                .id(step)
                .accessibilityHidden(true)

            HStack(spacing: 10) {
                stepAction
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<steps.count, id: \.self) { i in
                        Circle()
                            .fill(i == step ? PopoverPalette.brand : PopoverPalette.lineStrong)
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                if step < steps.count - 1 {
                    Button("Next") { step += 1 }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { done() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 508)
    }

    /// What this app can do for the step.
    @ViewBuilder
    private var stepAction: some View {
        switch step {
        case 0, 1:
            Button("Open Spotlight settings") { NSWorkspace.shared.open(SpotlightGuard.settingsURL) }
        case 2:
            Button(folders.count == 1 ? "Show it in Finder" : "Show them in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(folders.flatMap(\.paths).map { URL(fileURLWithPath: $0) })
            }
        default:
            EmptyView()
        }
    }
}

/// A simplified System Settings for one step, with a pointer that moves to the control and clicks
/// it (or drags the folder in), on a loop.
private struct SpotlightScene: View {
    let step: Int
    let folder: String

    @Environment(\.isOnScreen) private var onScreen

    private static let cycle = 3.4

    var body: some View {
        TimelineView(.animation(paused: !onScreen)) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.cycle) / Self.cycle
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(nsColor: .windowBackgroundColor))
                settingsWindow(t: t)
                if step >= 2 { privacySheet(t: t) }
                if step == 2 { draggedFolder(t: t) }
                pointer(t: t)
            }
        }
    }

    /// Where the pointer ends up, in the scene's coordinates.
    private var target: CGPoint {
        switch step {
        case 0: CGPoint(x: 55, y: 68)
        case 1: CGPoint(x: 392, y: 240)
        case 2: CGPoint(x: 250, y: 132)
        default: CGPoint(x: 345, y: 192)
        }
    }

    private var start: CGPoint { step == 2 ? CGPoint(x: 20, y: 240) : CGPoint(x: 300, y: 60) }

    private func travel(_ t: Double) -> Double { min(1, max(0, (t - 0.1) / 0.45)) }
    private func clicked(_ t: Double) -> Bool { t > 0.6 }

    private func position(_ t: Double) -> CGPoint {
        let p = travel(t)
        let eased = p * p * (3 - 2 * p)
        return CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
    }

    private func pointer(t: Double) -> some View {
        let at = position(t)
        return ZStack {
            if clicked(t) && step != 2 {
                Circle()
                    .stroke(PopoverPalette.brand.opacity(1.0 - (t - 0.6) / 0.4), lineWidth: 2)
                    .frame(width: 14 + 30 * (t - 0.6), height: 14 + 30 * (t - 0.6))
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.black)
                .shadow(color: .white, radius: 0.5)
                .offset(x: 5, y: 8)
        }
        .position(x: at.x, y: at.y)
    }

    /// The folder, carried by the pointer until it is dropped in the list.
    @ViewBuilder
    private func draggedFolder(t: Double) -> some View {
        if !clicked(t) {
            let at = position(t)
            Label(folder, systemImage: "folder.fill")
                .font(BrandFonts.sans(10.5, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 5))
                .position(x: at.x + 34, y: at.y + 22)
        }
    }

    // MARK: Pieces

    private func settingsWindow(t: Double) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.gray.opacity(0.35)).frame(width: 7, height: 7) }
                }
                .padding(.bottom, 8)
                ForEach(["Siri", "Spotlight", "Wallpaper", "Notifications"], id: \.self) { name in
                    let selected = name == "Spotlight" && (step > 0 || clicked(t))
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(selected ? Color.white.opacity(0.8) : Color.gray.opacity(0.35)).frame(width: 11, height: 11)
                        Text(name).font(BrandFonts.sans(10.5, weight: selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? .white : PopoverPalette.text)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 120)
            .background(Color.gray.opacity(0.1))

            VStack(alignment: .leading, spacing: 6) {
                Text("Spotlight").font(BrandFonts.sans(12, weight: .bold)).padding(.bottom, 4)
                ForEach(["Apps", "Files", "Folders", "Menu Items"], id: \.self) { row in
                    HStack {
                        Text(row).font(BrandFonts.sans(10.5))
                        Spacer()
                        Capsule().fill(Color.accentColor).frame(width: 22, height: 12)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                }
                Spacer()
                HStack {
                    Spacer()
                    Text("Search Privacy\u{2026}")
                        .font(BrandFonts.sans(10.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(step == 1 && clicked(t) ? PopoverPalette.blush : Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(step == 1 ? PopoverPalette.brand : Color.clear, lineWidth: 1.5))
                }
            }
            .padding(12)
            .opacity(step == 0 && !clicked(t) ? 0.25 : 1)
        }
        .frame(width: 440, height: 250)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.3)))
        .offset(x: 10, y: 10)
    }

    private func privacySheet(t: Double) -> some View {
        let added = step == 3 || (step == 2 && clicked(t))
        return VStack(alignment: .leading, spacing: 6) {
            Text("Privacy").font(BrandFonts.sans(11.5, weight: .bold))
            Text("Prevent Spotlight from searching these locations:")
                .font(BrandFonts.sans(9.5))
                .foregroundStyle(PopoverPalette.secondary)
            VStack(alignment: .leading, spacing: 0) {
                if added {
                    Label(folder, systemImage: "folder.fill")
                        .font(BrandFonts.sans(10.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PopoverPalette.blush)
                }
                Spacer()
            }
            .frame(height: 70)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(step == 2 ? PopoverPalette.brand : Color.gray.opacity(0.35),
                                                             style: StrokeStyle(lineWidth: step == 2 ? 1.5 : 1, dash: step == 2 && !added ? [4, 3] : [])))
            HStack(spacing: 2) {
                Text("+").font(BrandFonts.sans(11, weight: .bold)).frame(width: 18, height: 16).background(Color.gray.opacity(0.15))
                Text("\u{2212}").font(BrandFonts.sans(11, weight: .bold)).frame(width: 18, height: 16).background(Color.gray.opacity(0.15))
                Spacer()
                Text("Done")
                    .font(BrandFonts.sans(10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(step == 3 && clicked(t) ? PopoverPalette.brand : Color.accentColor, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.3)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
        .offset(x: 120, y: 56)
    }
}
