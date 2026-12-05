import Testing
import Foundation
@testable import LobsterOne

@Test func charterSettingsBlockIsLeftOut() {
    let raw = """
    ---
    name: copy-editor
    model: opus
    ---
    # Finn
    ### How I work
    ```
    swift build
    ```
    Read the strings.
    """
    let text = CrewFileView.readable(raw)
    #expect(!text.contains("model: opus"))
    #expect(text.contains("## Finn"))
    #expect(text.contains("## How I work"))
    #expect(!text.contains("```"))
    #expect(text.contains("swift build"))
    #expect(text.contains("Read the strings."))
}

@Test func fileWithoutSettingsBlockIsKept() {
    #expect(CrewFileView.readable("- one\n- two") == "- one\n- two")
}

@Test func digestCoversTheMembersWithASection() {
    let digest = CrewDigest(url: URL(fileURLWithPath: "/tmp/d.md"), date: .now,
                            text: "# Crew digest\n## In short\n- x\n## Wren\n- did\n## Decisions\n- [ ] y")
    #expect(digest.covers(["Finn", "Wren", "Cora"]) == ["Wren"])
}

@Test func remarkReadsRecheckVersionAndLabels() {
    let remark = CrewFindingRemark("(0.6.1 recheck of line 6, suspected) a cloned repo's charter overrides the person's.")
    #expect(remark.recheck == 6)
    #expect(remark.at == "0.6.1")
    #expect(remark.labels == ["suspected"])
    #expect(remark.isSuspected)
    #expect(remark.text == "A cloned repo's charter overrides the person's.")

    let commit = CrewFindingRemark("(72a3c04, by reading) The risky-key list misses lazy fetch.")
    #expect(commit.at == "72a3c04")
    #expect(commit.labels == ["by reading"])
    #expect(commit.recheck == nil)

    let plain = CrewFindingRemark("Setup says to pick any profile (or paste keys).")
    #expect(plain.text == "Setup says to pick any profile (or paste keys).")
    #expect(plain.labels.isEmpty)
}

@Test func acceptedRiskIsAddedOnceToTheIndex() {
    let finding = CrewFinding(status: .open, date: "2026-11-20", project: "Robocog---Mac", place: "a.swift:3", summary: "The temp file is world-readable.")
    let line = CrewRisks.line(finding, reason: "Only I use this Mac", on: "2026-12-05")
    #expect(line == "- 2026-12-05 | Robocog---Mac | a.swift:3 | Reviewer wrote: \"The temp file is world-readable.\" | Owner\u{2019}s reason: Only I use this Mac")

    let first = CrewRisks.adding(line, note: nil, index: "- [Env](env.md) — how to look")
    #expect(first.note.hasPrefix("---\nname: accepted-risks"))
    #expect(first.note.hasSuffix(line + "\n"))
    #expect(first.index == CrewRisks.indexLine + "\n- [Env](env.md) — how to look\n")
    #expect(CrewRisks.adding(line, note: nil, index: "# Notes\n- a\n").index == "# Notes\n" + CrewRisks.indexLine + "\n- a\n")

    let other = CrewFinding(status: .open, date: "2026-11-20", project: "Robocog---Mac", place: "b.swift:9", summary: "Other.")
    let both = CrewRisks.adding(CrewRisks.line(other, reason: "x", on: "2026-12-05"), note: first.note, index: nil).note
    let reopened = CrewRisks.removing(finding, from: both)
    #expect(!reopened.contains("world-readable"))
    #expect(reopened.contains("Other."))

    let second = CrewRisks.adding("- next", note: first.note, index: first.index)
    #expect(second.index == first.index)
    #expect(second.note == first.note + "- next\n")
}

@Test func reasonIsOneBoundedLine() {
    #expect(CrewRisks.cleaned("  \n ") == nil)
    #expect(CrewRisks.cleaned("only\nme   here") == "only me here")
    #expect(CrewRisks.cleaned(String(repeating: "a", count: 500))?.count == CrewRisks.reasonLimit)
}

@Test func acceptedRiskIsWrittenBesideTheLedger() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crew-risks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let finding = CrewFinding(status: .open, date: "2026-11-20", project: "p", place: "-", summary: "s")
    try CrewRisks.record(finding, reason: "   ", in: folder)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(CrewRisks.fileName).path))
    try CrewRisks.record(finding, reason: "fine", in: folder)
    let index = try String(contentsOf: folder.appendingPathComponent("MEMORY.md"), encoding: .utf8)
    #expect(index == CrewRisks.indexLine + "\n")
    let notebook = CrewNotebook(index: folder.appendingPathComponent("MEMORY.md"))
    #expect(notebook.pages.map(\.id) == [CrewRisks.fileName])
    #expect(notebook.pages.first?.type == "feedback")
    #expect(notebook.pages.first?.body.hasSuffix("| p | - | Reviewer wrote: \"s\" | Owner\u{2019}s reason: fine") == true)
    try CrewRisks.forget(finding, in: folder)
    #expect(try String(contentsOf: folder.appendingPathComponent(CrewRisks.fileName), encoding: .utf8).contains("Owner") == false)
}

@Test func charterKeepsItsWordsAndShape() {
    let charter = CrewCharter("""
    ---
    name: security-reviewer
    tools: Read, Grep, Glob, Bash
    model: opus
    memory: user
    ---
    You are Wren. You never edit the code.

    How you work:
    1. Find the change: `git status`, then `git diff`.
    2. Check, in this order:
       - Secrets: keys or tokens in code.
       - Input: checked and bounded.
    3. Report findings most serious first. For each: the file and line.

    Your ledger: add one line per finding, in exactly this form:
    - [open] YYYY-MM-DD | project folder | file:line | the finding
    Never remove a line.
    """)
    #expect(charter.lead == "You are Wren. You never edit the code.")
    #expect(charter.tools == ["Read", "Grep", "Glob", "Bash"])
    #expect(charter.fields["model"] == "opus")
    #expect(charter.blocks.count == 7)
    #expect(charter.blocks[0] == .label("How you work"))
    #expect(charter.blocks[1] == .step(number: 1, title: "Find the change", text: "`git status`, then `git diff`.", items: []))
    #expect(charter.blocks[2] == .step(number: 2, title: "Check, in this order", text: "",
                                       items: [.init(term: "Secrets", text: "keys or tokens in code."),
                                               .init(term: "Input", text: "checked and bounded.")]))
    #expect(charter.blocks[3] == .step(number: 3, title: nil, text: "Report findings most serious first. For each: the file and line.", items: []))
    #expect(charter.blocks[4] == .paragraph(.init(term: "Your ledger", text: "add one line per finding, in exactly this form:")))
    #expect(charter.blocks[5] == .bullets([.init(term: nil, text: "[open] YYYY-MM-DD | project folder | file:line | the finding")]))
    #expect(charter.blocks[6] == .paragraph(.init(term: nil, text: "Never remove a line.")))
}

@Test func notebookOpensOnlyNotesInItsFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crew-notebook-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try "outside".write(to: folder.deletingLastPathComponent().appendingPathComponent("outside-\(folder.lastPathComponent).md"),
                        atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.md"),
                                               withDestinationURL: folder.deletingLastPathComponent().appendingPathComponent("outside-\(folder.lastPathComponent).md"))
    try "---\nname: env\ndescription: How to look\nmetadata:\n  type: reference\n---\n\n- use git show".write(
        to: folder.appendingPathComponent("env.md"), atomically: true, encoding: .utf8)
    try """
    - [Env](env.md) — how to look
    - [Up](../outside-\(folder.lastPathComponent).md) — escapes
    - [Link](link.md) — a link out
    Remember the hook.
    """.write(to: folder.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
    let notebook = CrewNotebook(index: folder.appendingPathComponent("MEMORY.md"))
    #expect(notebook.pages.map(\.id) == ["env.md", "link.md"])
    #expect(notebook.pages[0].type == "reference")
    #expect(notebook.pages[0].description == "How to look")
    #expect(notebook.pages[0].body == "- use git show")
    #expect(notebook.pages[1].body.isEmpty)
    #expect(notebook.loose.count == 2)
    #expect(notebook.loose.contains("Remember the hook."))
}
