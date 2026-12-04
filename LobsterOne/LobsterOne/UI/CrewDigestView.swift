import AppKit
import SwiftUI

/// Aurelia's digest: the decisions as a checklist, then what she wrote.
struct CrewDigestView: View {
    @ObservedObject var monitor: TeamMonitor
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    CrewFace(face: CrewDigestWriter.face, name: CrewDigestWriter.displayName, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Aurelia's digest")
                            .font(BrandFonts.sans(34, weight: .heavy))
                            .tracking(-0.03 * 34)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(monitor.digest.map { "Written \(TeamFormat.when($0.date, now: Date()))" } ?? "Not written yet")
                            .font(BrandFonts.sans(13))
                            .foregroundStyle(PopoverPalette.secondary)
                    }
                }
                if let digest = monitor.digest {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if !digest.decisions.isEmpty { decisions(digest.decisions) }
                            DigestText(text: digest.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: .infinity)
                } else if monitor.isPreparingDigest {
                    LanternLoader(label: "Aurelia is reading the notebooks")
                } else {
                    Text("There is no digest yet. Once asked, Aurelia reads every charter, notebook and ledger and tells you what needs your eye.")
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = monitor.digestProblem {
                    Text(problem)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.criticalText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.top, LanternPage.top)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            HStack(spacing: 8) {
                if let digest = monitor.digest {
                    button("Open the file", filled: false) { NSWorkspace.shared.open(digest.url) }
                }
                // Runs Claude Code once on the person's plan, so it is only ever started from here or Today.
                if monitor.keeper != nil {
                    button(monitor.isPreparingDigest ? "Writing\u{2026}" : monitor.digest == nil ? "Ask for a digest" : "Write a new one",
                           filled: false) { Task { await monitor.prepareDigest() } }
                        .disabled(monitor.isPreparingDigest)
                }
                Spacer()
                button("Done", filled: true, action: close)
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(BrandFonts.sans(14))
    }

    private func decisions(_ decisions: [CrewDigest.Decision]) -> some View {
        let open = decisions.filter { !$0.done }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text(open == 0 ? "Decisions, all made" : open == 1 ? "1 decision for you" : "\(open) decisions for you")
                .font(BrandFonts.sans(14, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(decisions.enumerated()), id: \.element.id) { index, decision in
                    if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                    Button { Task { await monitor.setDecision(decision.id, done: !decision.done) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            ZStack {
                                Circle().stroke(decision.done ? PopoverPalette.successText : PopoverPalette.lineStrong, lineWidth: 1.5)
                                if decision.done {
                                    LineGlyph(data: HorizonGlyphs.check, size: 11, lineWidth: 2.4)
                                        .foregroundStyle(PopoverPalette.successText)
                                }
                            }
                            .frame(width: 18, height: 18)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                            (Text(decision.member.map { "\($0): " } ?? "").fontWeight(.semibold) + DigestText.inline(decision.text))
                                .font(BrandFonts.sans(13))
                                .strikethrough(decision.done)
                                .foregroundStyle(decision.done ? PopoverPalette.secondary : PopoverPalette.text)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(decision.member.map { "\($0): " } ?? "")\(decision.text)")
                    .accessibilityValue(decision.done ? "Decided" : "Waiting")
                    .accessibilityHint(decision.done ? "Marks it as waiting again" : "Marks it as decided")
                }
            }
            .background(PopoverPalette.blush, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func button(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13, weight: .semibold))
                .foregroundStyle(filled ? LanternPalette.onInk : PopoverPalette.text)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(filled ? LanternPalette.ink : LanternPalette.ground, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The digest's own text: headings, bullets and paragraphs, with bold and code kept. Nothing fancier;
/// the digest is asked for in that shape.
struct DigestText: View {
    let text: String

    private struct Block: Identifiable {
        enum Kind { case heading, bullet(indent: Int), paragraph }
        let id: Int
        let kind: Kind
        let text: String
    }

    private var blocks: [Block] {
        var result: [Block] = []
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("# ") else { continue } // the page has its own title
            let indent = line.prefix { $0 == " " }.count / 2
            if trimmed.hasPrefix("## ") {
                result.append(Block(id: result.count, kind: .heading, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                result.append(Block(id: result.count, kind: .bullet(indent: indent), text: String(trimmed.dropFirst(2))))
            } else {
                result.append(Block(id: result.count, kind: .paragraph, text: trimmed))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading:
                    Text(block.text)
                        .font(BrandFonts.sans(14, weight: .semibold))
                        .padding(.top, block.id == 0 ? 0 : 10)
                case .bullet(let indent):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\u{2022}").foregroundStyle(PopoverPalette.secondary)
                        Self.inline(block.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(BrandFonts.sans(13))
                    .padding(.leading, CGFloat(indent) * 16)
                case .paragraph:
                    Self.inline(block.text)
                        .font(BrandFonts.sans(13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    /// Bold, italics and `code` from the digest's Markdown; plain text if it will not parse.
    static func inline(_ markdown: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)).map(Text.init) ?? Text(markdown)
    }
}
