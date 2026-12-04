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
