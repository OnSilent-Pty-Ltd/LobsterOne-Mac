import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One of a crew member's own files. Shown in the window rather than handed to the Mac's default
/// app for Markdown, which on a developer's Mac is often Xcode.
enum CrewFileKind: Hashable {
    case ledger, charter, notebook

    var title: String {
        switch self {
        case .ledger: "Ledger"
        case .charter: "Charter"
        case .notebook: "Notebook"
        }
    }

    var caption: String {
        switch self {
        case .ledger: "What they found, and what you ruled."
        case .charter: "Who they are and how they work. Claude Code reads it on every run."
        case .notebook: "What they keep between runs."
        }
    }

    func url(for member: TeamMember) -> URL? {
        switch self {
        case .ledger: CrewFindings.url(for: member)
        case .charter: member.charterURL
        case .notebook: member.notebook?.url
        }
    }
}

/// A crew member's file, read in place: the same plain rendering as the digest, with the
/// charter's settings block left out. Editing goes to the Mac's text editor, by choice.
struct CrewFileView: View {
    let name: String
    let face: String?
    let kind: CrewFileKind
    let url: URL?
    let close: () -> Void
    @State private var text: String?
    @State private var missing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    CrewFace(face: face, name: name, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(name)\u{2019}s \(kind.title.lowercased())")
                            .font(BrandFonts.sans(34, weight: .heavy))
                            .tracking(-0.03 * 34)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(kind.caption)
                            .font(BrandFonts.sans(13))
                            .foregroundStyle(PopoverPalette.secondary)
                    }
                }
                if let text {
                    ScrollView {
                        DigestText(text: text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: .infinity)
                } else if missing {
                    Text("This file isn\u{2019}t there any more. It comes back on the next run.")
                        .font(BrandFonts.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                } else {
                    LanternLoader(label: "Opening the \(kind.title.lowercased())")
                }
            }
            .padding(.horizontal, LanternPage.side)
            .padding(.top, LanternPage.top)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            HStack(spacing: 8) {
                if let url, !missing {
                    button("Show in Finder", filled: false) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    if let editor = Self.textEditor {
                        button("Edit in \(editor.deletingPathExtension().lastPathComponent)", filled: false) {
                            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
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
        .task(id: url) { load() }
    }

    private func load() {
        guard let url, let raw = try? String(contentsOf: url, encoding: .utf8) else {
            text = nil
            missing = true
            return
        }
        missing = false
        text = Self.readable(raw)
    }

    /// The Mac's plain-text editor (TextEdit unless changed), never the source-code app.
    private static var textEditor: URL? { NSWorkspace.shared.urlForApplication(toOpen: .plainText) }

    /// The file as DigestText reads it: no settings block, every heading level as a heading,
    /// code fences dropped so their lines read as text.
    static func readable(_ raw: String) -> String {
        var lines = raw.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }
        return lines.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { return nil }
            if let hashes = trimmed.firstIndex(where: { $0 != "#" }), trimmed[..<hashes].count >= 1,
               trimmed[hashes] == " " {
                return "## " + trimmed[hashes...].trimmingCharacters(in: .whitespaces)
            }
            return line
        }
        .joined(separator: "\n")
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
