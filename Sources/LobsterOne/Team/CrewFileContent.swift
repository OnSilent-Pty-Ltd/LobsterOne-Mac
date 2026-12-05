import Foundation

/// A charter read for the page: its opening sentence, its numbered steps and the rest of its
/// prose, in the charter's own words. Nothing is rewritten; only the shape is read.
nonisolated struct CrewCharter: Equatable, Sendable {
    /// One point in a list. "Secrets: keys, tokens…" has the term "Secrets".
    struct Item: Equatable, Sendable {
        var term: String?
        var text: String
    }

    enum Block: Equatable, Sendable {
        /// A short line ending in a colon, or a heading: "How you work:".
        case label(String)
        /// A numbered step, with the points written under it.
        case step(number: Int, title: String?, text: String, items: [Item])
        case bullets([Item])
        /// A paragraph; "Your notebook: record risks…" has the term "Your notebook".
        case paragraph(Item)
    }

    /// The charter's first paragraph: who the member is.
    var lead: String?
    var blocks: [Block] = []
    /// The settings block's top-level fields: model, tools, memory, description.
    var fields: [String: String] = [:]

    init(_ raw: String) {
        fields = TeamScanner.frontmatter(raw)
        var lines = raw.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }
        var paragraph: [String] = []

        func endParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: " ")
            paragraph = []
            if lead == nil, blocks.isEmpty {
                lead = text
            } else if text.hasSuffix(":"), text.split(separator: " ").count <= 6 {
                blocks.append(.label(String(text.dropLast())))
            } else {
                blocks.append(.paragraph(Self.item(text, termLimit: 24)))
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { continue }
            if trimmed.isEmpty { endParagraph(); continue }
            let indented = line.prefix { $0 == " " || $0 == "\t" }.count >= 2
            if let heading = Self.heading(trimmed) {
                endParagraph()
                blocks.append(.label(heading))
            } else if let (number, rest) = Self.numbered(trimmed) {
                endParagraph()
                let item = Self.item(rest, termLimit: 40)
                blocks.append(.step(number: number, title: item.term, text: item.text, items: []))
            } else if let rest = Self.bullet(trimmed) {
                endParagraph()
                let item = Self.item(rest, termLimit: 30)
                if indented, case .step(let number, let title, let text, var items)? = blocks.last {
                    items.append(item)
                    blocks[blocks.count - 1] = .step(number: number, title: title, text: text, items: items)
                } else if case .bullets(var items)? = blocks.last {
                    items.append(item)
                    blocks[blocks.count - 1] = .bullets(items)
                } else {
                    blocks.append(.bullets([item]))
                }
            } else {
                paragraph.append(trimmed)
            }
        }
        endParagraph()
    }

    /// The tools line split up; empty when the charter leaves it out, which means every tool.
    var tools: [String] {
        (fields["tools"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func heading(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        let text = line.drop { $0 == "#" }
        guard text.first == " " else { return nil }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func numbered(_ line: String) -> (Int, String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (number, rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    private static func bullet(_ line: String) -> String? {
        guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
        return line.dropFirst(2).trimmingCharacters(in: .whitespaces)
    }

    /// "Secrets: keys, tokens…" as a term and its text, when the part before the colon is short
    /// and plain; otherwise the whole line as text.
    static func item(_ line: String, termLimit: Int) -> Item {
        guard let colon = line.range(of: ": ") ?? (line.hasSuffix(":") ? line.range(of: ":", options: .backwards) : nil) else {
            return Item(term: nil, text: line)
        }
        let term = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, term.count <= termLimit, !term.contains(where: { "`[(|*_".contains($0) }) else {
            return Item(term: nil, text: line)
        }
        return Item(term: term, text: line[colon.upperBound...].trimmingCharacters(in: .whitespaces))
    }
}

/// A member's notebook: MEMORY.md, the index Claude Code loads, and the notes it points to.
nonisolated struct CrewNotebook: Equatable, Sendable {
    struct Page: Identifiable, Equatable, Sendable {
        /// The note's file name, in the notebook folder.
        let id: String
        let title: String
        /// What the index says about it.
        let hook: String?
        let description: String?
        /// "reference", "feedback", "project", "user".
        let type: String?
        let modified: Date?
        /// The note without its settings block.
        let body: String
    }

    var pages: [Page] = []
    /// Index lines that point at no note: things written straight into MEMORY.md.
    var loose: [String] = []

    /// One index line: "- [Title](file.md) — hook".
    struct Entry: Equatable, Sendable {
        let title: String
        let file: String
        let hook: String?
    }

    init() {}

    static func entry(_ line: String) -> Entry? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- ["), let close = trimmed.range(of: "]("),
              let end = trimmed[close.upperBound...].firstIndex(of: ")") else { return nil }
        let title = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 3)..<close.lowerBound])
        let file = String(trimmed[close.upperBound..<end])
        var hook = trimmed[trimmed.index(after: end)...].trimmingCharacters(in: .whitespaces)
        for dash in ["\u{2014}", "\u{2013}", "-", ":"] where hook.hasPrefix(dash) {
            hook = hook.dropFirst(dash.count).trimmingCharacters(in: .whitespaces)
            break
        }
        return Entry(title: title, file: file, hook: hook.isEmpty ? nil : hook)
    }

    /// Reads the index at `url` and each note it names. Only plain `.md` names in the same folder
    /// are opened, and nothing a link leads out of the folder.
    init(index url: URL, fileManager: FileManager = .default) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard let entry = Self.entry(trimmed), Self.isPlainNote(entry.file) else {
                loose.append(trimmed.hasPrefix("- ") ? String(trimmed.dropFirst(2)) : trimmed)
                continue
            }
            let file = folder.appendingPathComponent(entry.file).resolvingSymlinksInPath().standardizedFileURL
            guard file.deletingLastPathComponent().path == folder.path,
                  let raw = try? String(contentsOf: file, encoding: .utf8) else {
                pages.append(Page(id: entry.file, title: entry.title, hook: entry.hook, description: nil, type: nil, modified: nil,
                                  body: ""))
                continue
            }
            let fields = TeamScanner.frontmatter(raw)
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            pages.append(Page(id: entry.file, title: entry.title, hook: entry.hook, description: fields["description"],
                              type: fields["type"] ?? Self.nestedType(raw), modified: modified, body: Self.withoutSettings(raw)))
        }
    }

    private static func isPlainNote(_ name: String) -> Bool {
        name.hasSuffix(".md") && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".") && name != "MEMORY.md"
    }

    /// `type` under `metadata:`, which the flat settings reader skips.
    static func nestedType(_ raw: String) -> String? {
        let lines = raw.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { return nil }
            if trimmed.hasPrefix("type:") {
                let value = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    static func withoutSettings(_ raw: String) -> String {
        var lines = raw.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
