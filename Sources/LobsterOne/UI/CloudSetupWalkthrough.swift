import AppKit
import SwiftUI

/// The cloud sessions setup, shown one click at a time. claude.ai/code's environment settings are
/// three menus deep and people miss them, so each step plays a short loop of a simplified
/// claude.ai/code (drawn here, not a screenshot) with a pointer doing the click, next to the button
/// that copies what that step needs.
struct CloudSetupWalkthrough: View {
    /// The settings to paste, while this window still has them; nil offers a new key instead.
    let environmentVariables: String?
    let makeNewKey: () -> Void
    let done: () -> Void

    @State private var step = 0
    @State private var copied: String?

    private struct Step {
        let title: String
        let detail: String
    }

    private let steps: [Step] = [
        Step(title: "Click the cloud button",
             detail: "On claude.ai/code, under the message box. It may say Auto."),
        Step(title: "Open your environment's settings",
             detail: "Under Cloud, hover your environment (Default unless you made others) and click the settings icon on its right."),
        Step(title: "Paste into Environment variables",
             detail: "Open Environment variables and paste the LobsterOne settings. \(CloudSessionsSetup.sharedEnvironmentWarning)"),
        Step(title: "Allow \(CloudSessionsSetup.ingestHost)",
             detail: "Open Network access, keep Limited and add it to Allowed domains."),
        Step(title: "Save, then start a new session",
             detail: "Click Save changes. Sessions started from now on count; ones already open don't."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Step \(step + 1) of \(steps.count)")
                    .font(BrandFonts.sans(12, weight: .semibold))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
                Button("Open claude.ai/code") { NSWorkspace.shared.open(CloudSessionsSetup.environmentsURL) }
                    .buttonStyle(.link)
                    .font(BrandFonts.sans(12.5, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(steps[step].title)
                    .font(BrandFonts.sans(20, weight: .bold))
                Text(steps[step].detail)
                    .font(BrandFonts.sans(13.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            WalkthroughScene(step: step)
                .frame(width: 460, height: 250)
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

    /// What the step needs on the clipboard, if anything.
    @ViewBuilder
    private var stepAction: some View {
        switch step {
        case 2:
            if let environmentVariables {
                Button(copied == "env" ? "Copied" : "Copy settings") { copy(environmentVariables, as: "env") }
            } else {
                Button("New key and copy") { makeNewKey() }
            }
        case 3:
            Button(copied == "host" ? "Copied" : "Copy domain") { copy(CloudSessionsSetup.ingestHost, as: "host") }
        default:
            EmptyView()
        }
    }

    private func copy(_ text: String, as what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }
}

/// A simplified claude.ai/code for one step, with a pointer that moves to the control and clicks
/// it, on a loop.
private struct WalkthroughScene: View {
    let step: Int

    @Environment(\.isOnScreen) private var onScreen

    private static let cycle = 3.4

    var body: some View {
        TimelineView(.animation(paused: !onScreen)) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.cycle) / Self.cycle
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(nsColor: .textBackgroundColor))
                browserBar
                scene(t: t)
                pointer(t: t)
            }
        }
    }

    // MARK: Pieces

    private var browserBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.gray.opacity(0.35)).frame(width: 8, height: 8) }
            Text("claude.ai/code")
                .font(BrandFonts.sans(10.5))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Color.gray.opacity(0.12), in: Capsule())
                .padding(.leading, 8)
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .background(Color.gray.opacity(0.08))
    }

    /// Where the pointer ends up, in the scene's coordinates.
    private var target: CGPoint {
        switch step {
        case 0: CGPoint(x: 72, y: 226)
        case 1: CGPoint(x: 254, y: 147)
        case 2: CGPoint(x: 230, y: 162)
        case 3: CGPoint(x: 230, y: 98)
        default: CGPoint(x: 362, y: 214)
        }
    }

    /// 0...1 progress of the pointer's trip, then the click.
    private func travel(_ t: Double) -> Double { min(1, max(0, (t - 0.1) / 0.45)) }
    private func clicked(_ t: Double) -> Bool { t > 0.6 }

    private func pointer(t: Double) -> some View {
        let p = travel(t)
        let eased = p * p * (3 - 2 * p)
        let start = CGPoint(x: 400, y: 70)
        let x = start.x + (target.x - start.x) * eased
        let y = start.y + (target.y - start.y) * eased
        return ZStack {
            if clicked(t) {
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
        .position(x: x, y: y)
    }

    @ViewBuilder
    private func scene(t: Double) -> some View {
        switch step {
        case 0: composer(highlight: clicked(t))
        case 1: environmentMenu(hoverGear: travel(t) > 0.7, pressed: clicked(t))
        case 2: environmentDialog(open: clicked(t) ? .variables : nil)
        case 3: environmentDialog(open: clicked(t) ? .network : nil)
        default: environmentDialog(open: nil, saveHighlighted: clicked(t))
        }
    }

    private func composer(highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.gray.opacity(0.35))
                .frame(height: 40)
                .overlay(alignment: .leading) {
                    Text("Describe a task or ask a question")
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(Color.gray)
                        .padding(.leading, 14)
                }
            HStack(spacing: 14) {
                Label("Auto", systemImage: "cloud")
                    .font(BrandFonts.sans(11.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(highlight ? PopoverPalette.blush : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                Label("Repo", systemImage: "book.closed")
                    .font(BrandFonts.sans(11.5))
                    .foregroundStyle(PopoverPalette.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
        .padding(.top, 40)
    }

    private func environmentMenu(hoverGear: Bool, pressed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Cloud")
                .font(BrandFonts.sans(10.5, weight: .semibold))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            HStack {
                Image(systemName: "cloud")
                Text("Default").font(BrandFonts.sans(12, weight: .semibold))
                Spacer()
                Image(systemName: "gearshape")
                    .opacity(hoverGear ? 1 : 0)
                    .foregroundStyle(pressed ? PopoverPalette.brand : PopoverPalette.text)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(hoverGear ? Color.gray.opacity(0.12) : Color.clear)
            Divider()
            Text("New environment")
                .font(BrandFonts.sans(11.5))
                .foregroundStyle(PopoverPalette.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(width: 240)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.3)))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        .offset(x: 30, y: 100)
    }

    private enum Section { case variables, network }

    private func environmentDialog(open: Section?, saveHighlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Edit cloud environment")
                .font(BrandFonts.sans(12.5, weight: .bold))
                .padding(.bottom, 8)
            dialogRow("Network access", value: open == .network ? "Limited · \(CloudSessionsSetup.ingestHost)" : "Limited",
                      highlighted: open == .network)
            dialogRow("Setup script", value: "None", highlighted: false)
            dialogRow("Environment variables", value: open == .variables ? "CLAUDE_CODE_ENABLE_TELEMETRY=1 …" : "None",
                      highlighted: open == .variables)
            HStack {
                Spacer()
                Text("Save changes")
                    .font(BrandFonts.sans(11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(saveHighlighted ? PopoverPalette.brand : Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(.top, 10)
        }
        .padding(14)
        .frame(width: 380)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.3)))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .offset(x: 40, y: 44)
    }

    private func dialogRow(_ title: String, value: String, highlighted: Bool) -> some View {
        HStack {
            Text(title).font(BrandFonts.sans(11.5, weight: .semibold))
            Spacer()
            Text(value)
                .font(BrandFonts.mono(10))
                .foregroundStyle(highlighted ? PopoverPalette.brandText : PopoverPalette.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Color.gray)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(highlighted ? PopoverPalette.blush : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }
}
