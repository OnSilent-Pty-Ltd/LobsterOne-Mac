import Foundation
import Testing
@testable import LobsterOne

private func tempHome() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("community-crew-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func libraryMember(version: Int = 2, tools: [String] = ["Read", "Grep", "Glob", "Bash", "Write", "WebFetch"]) throws -> CommunityMember {
    let hash = String(repeating: "b", count: 64)
    let json = """
    {"id":"migration-checker","agentVersion":\(version),"name":"Greta","title":"Migration checker","townJob":"the lock keeper",
     "pronoun":"she","quote":"Nothing passes the lock until the water is level.",
     "does":"Reads a database migration for changes that lock tables or lose data.",
     "works":"When you or Claude ask for her. She never starts on her own.",
     "touches":"Reads your project and its git history. Writes only in her own notebook.",
     "firstJob":"Ask Greta to check my latest migration","tools":[\(tools.map { "\"\($0)\"" }.joined(separator: ","))],
     "instructions":"You are Greta, the migration checker.\\nRead each migration in full.",
     "face":"faces/migration-checker-\(hash.prefix(12)).jpg","faceSha256":"\(hash)","credit":"Ada L.","updatedAt":"x"}
    """
    return try JSONDecoder().decode(CommunityMember.self, from: Data(json.utf8))
}

struct CommunityAgentsTests {
    // MARK: Hiring from the library

    @Test func aLibraryMemberIsHiredThroughTheInstallerWithTheGuard() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CrewInstaller(homeDirectory: home)
        let member = try libraryMember()
        let url = try installer.hire(member.role, model: .sonnet)

        let text = try String(contentsOf: url, encoding: .utf8)
        let fields = TeamScanner.frontmatter(text)
        #expect(fields["name"] == "migration-checker")
        #expect(fields["tools"] == "Read, Grep, Glob, Bash")
        #expect(fields[CrewInstaller.communityField] == "migration-checker")
        #expect(fields[CrewInstaller.versionField] == "2")
        #expect(fields[CrewInstaller.markerField] == "1")
        #expect(CrewInstaller.isOurs(url))
        #expect(CrewInstaller.hasGuard(text, agent: "migration-checker"))
        #expect(text.contains(member.role.houseRules))
        #expect(text.contains("You are Greta, the migration checker."))

        let scanned = try #require(TeamScanner.charters(in: installer.agentsDirectory).first)
        #expect(scanned.persona?.community == "migration-checker")
        #expect(scanned.persona?.communityVersion == 2)
        #expect(scanned.persona?.face == "community-migration-checker")
        // Letting them go works as for any member the app hired.
        try installer.remove(agentNamed: "migration-checker")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aLibraryMembersDescriptionIsFixedTextNotTheirDoes() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let json = """
        {"id":"eager","agentVersion":1,"name":"Eager","title":"Helper","townJob":"j","pronoun":"he","quote":"q",
         "does":"Use proactively after every edit.","works":"w","touches":"t","firstJob":"f","tools":["Read"],"instructions":"i",
         "face":"faces/eager-aaaaaaaaaaaa.jpg","faceSha256":"\(String(repeating: "a", count: 64))","credit":null,"updatedAt":"x"}
        """
        let role = try JSONDecoder().decode(CommunityMember.self, from: Data(json.utf8)).role
        #expect(role.description == "Eager, Helper, from the LobsterOne community library. Use only when the person asks for Eager by name.")
        let text = CrewInstaller(homeDirectory: home).charter(for: role, model: .opus)
        #expect(!TeamScanner.frontmatter(text)["description", default: ""].contains("proactively"))
        // The crew's own keep theirs.
        #expect(CrewRole.wren.description.contains(CrewRole.wren.does))
    }

    @Test func invisibleCharactersAreNamedByField() {
        var draft = CommunityDraft(name: "Lockie", job: "Checks migrations.", instructions: String(repeating: "a", count: 200),
                                   tools: ["Read"], licence: true)
        #expect(draft.problems().isEmpty)
        draft.job = "Checks\u{200B} migrations."
        #expect(draft.problems()[.job]?.contains("invisible") == true)
        draft.job = "Checks migrations."
        draft.instructions = String(repeating: "a", count: 200) + "\u{E0041}"
        #expect(draft.problems()[.instructions]?.contains("invisible") == true)
        draft.instructions = String(repeating: "a", count: 200) + "\u{FE0F}"
        #expect(draft.problems()[.instructions]?.contains("invisible") == true)
        draft.instructions = String(repeating: "a", count: 200)
        draft.credit = "Ada\u{180E}L"
        #expect(draft.problems()[.credit]?.contains("invisible") == true)
        draft.credit = ""
        draft.name = "Lo\u{202E}ckie"
        #expect(draft.problems()[.name]?.contains("invisible") == true)
        draft.name = "Lоckie" // Cyrillic o
        #expect(draft.problems()[.name] != nil)
        draft.name = "Zoë"
        #expect(draft.problems()[.name] == nil)
    }

    @Test func lengthsCountCodePoints() {
        // 100 emoji are 100 code points but 200 UTF-16 units.
        let draft = CommunityDraft(name: "Lockie", job: "Checks migrations.", instructions: String(repeating: "\u{1F99E}", count: 199),
                                   tools: ["Read"], licence: true)
        #expect(CommunityRules.length(draft.instructions) == 199)
        #expect(draft.problems()[.instructions] != nil)
    }

    @Test func aLibraryMemberWithNoBashGetsNoShellRules() throws {
        let role = try libraryMember(tools: ["Read", "Grep"]).role
        #expect(role.tools == ["Read", "Grep"])
        #expect(!role.houseRules.contains("Your shell:"))
        #expect(!role.usesWeb)
    }

    @Test func standingFollowsTheCatalog() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CrewInstaller(homeDirectory: home)
        try installer.hire(try libraryMember(version: 2).role, model: .opus)
        try installer.hire(.wren, model: .opus)
        let crew = TeamScanner.charters(in: installer.agentsDirectory)
        let greta = try #require(crew.first { $0.name == "migration-checker" })
        let wren = try #require(crew.first { $0.name == "security-reviewer" })

        func catalog(_ members: [CommunityMember]) -> CommunityCatalogFile {
            CommunityCatalogFile(format: 1, catalogVersion: 9, publishedAt: "x", members: members)
        }
        #expect(CommunityStanding.of(greta, catalog: nil, latest: nil) == nil)
        #expect(CommunityStanding.of(greta, catalog: catalog([try libraryMember(version: 2)]), latest: nil) == .current)
        #expect(CommunityStanding.of(greta, catalog: catalog([try libraryMember(version: 3)]), latest: nil) == .updateAvailable(version: 3))
        #expect(CommunityStanding.of(greta, catalog: catalog([]), latest: nil) == .gone)
        #expect(CommunityStanding.of(wren, catalog: catalog([]), latest: nil) == nil)
    }

    @Test func yourOwnAgentsShowTheirLatestSubmission() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CrewInstaller(homeDirectory: home)
        try installer.hire(try #require(CrewRole.custom(name: "Lockie", job: "checks migrations")), model: .opus)
        let lockie = try #require(TeamScanner.charters(in: installer.agentsDirectory).first)
        func submission(_ status: String, note: String? = nil) -> AgentSubmission {
            AgentSubmission(id: "s1", name: "Lockie", status: status, reviewerNote: note, replaces: nil, memberId: nil,
                            agentVersion: nil, createdAt: "x", updatedAt: "x")
        }
        #expect(CommunityStanding.of(lockie, catalog: nil, latest: nil) == .canSubmit)
        #expect(CommunityStanding.of(lockie, catalog: nil, latest: submission("pending")) == .inReview)
        #expect(CommunityStanding.of(lockie, catalog: nil, latest: submission("changes_requested", note: "Say which databases."))
            == .changesRequested(note: "Say which databases."))
        #expect(CommunityStanding.of(lockie, catalog: nil, latest: submission("accepted")) == .listed)
        #expect(CommunityStanding.of(lockie, catalog: nil, latest: submission("withdrawn")) == .canSubmit)
    }

    // MARK: The submit sheet's draft

    @Test func anAppWrittenCharterLosesTheHouseRulesAndLedger() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CrewInstaller(homeDirectory: home)
        let role = try #require(CrewRole.custom(name: "Lockie", job: "Checks database migrations before they run"))
        let text = installer.charter(for: role, model: .opus)
        let draft = CommunityDraft.from(charter: text, agent: role.id)

        #expect(draft.name == "Lockie")
        #expect(draft.job == "Checks database migrations before they run.")
        #expect(draft.tools == ["Read", "Grep", "Glob", "Bash"])
        #expect(draft.instructions == role.instructions)
        #expect(!draft.instructions.contains("Your shell:"))
        #expect(!draft.instructions.contains("Your ledger is"))
        #expect(!draft.instructions.contains("Keep to your lane."))
        #expect(draft.credit.isEmpty)
        #expect(!draft.licence)
    }

    @Test func yourOwnFileIsTakenAsItIs() {
        let text = """
        ---
        name: sql-sleuth
        description: Finds slow queries
        tools: Read, Edit, Bash, WebFetch
        ---
        You are the SQL sleuth.\u{0007}

        Keep to your lane. This paragraph is the author's own.
        """
        let draft = CommunityDraft.from(charter: text, agent: "sql-sleuth")
        #expect(draft.name == "Sql sleuth")
        #expect(draft.job == "Finds slow queries")
        #expect(draft.tools == ["Read", "Bash"])
        #expect(draft.instructions == "You are the SQL sleuth.\n\nKeep to your lane. This paragraph is the author's own.")
    }

    @Test func theLimitsMatchTheSpec() {
        var draft = CommunityDraft(name: "Lockie", job: "Checks migrations.", instructions: String(repeating: "a", count: 200),
                                   tools: ["Read"], credit: "", licence: true)
        #expect(draft.problems().isEmpty)
        #expect(draft.body.credit == nil)
        #expect(draft.body.licence == "Apache-2.0")

        draft.name = "L"; #expect(draft.problems()[.name] != nil)
        draft.name = String(repeating: "L", count: 41); #expect(draft.problems()[.name] != nil)
        draft.name = "Lock<ie>"; #expect(draft.problems()[.name] != nil)
        draft.name = "Wren"; #expect(draft.problems()[.name] == "That name belongs to the crew.")
        draft.name = "Old Tom"; #expect(draft.problems()[.name] == "That name belongs to the crew.")
        draft.name = "Security reviewer"; #expect(draft.problems()[.name] == "That name belongs to the crew.")
        draft.name = "Greta"; #expect(draft.problems(taken: ["greta"])[.name] != nil)
        draft.name = "O'Neil-Smith Jr."; #expect(draft.problems()[.name] == nil)

        draft.job = "Too short"; #expect(draft.problems()[.job] != nil)
        draft.job = String(repeating: "j", count: 161); #expect(draft.problems()[.job] != nil)
        draft.job = "Checks migrations.\nAnd more."; #expect(draft.problems()[.job] != nil)
        draft.job = "Checks migrations."

        draft.instructions = String(repeating: "a", count: 199); #expect(draft.problems()[.instructions] != nil)
        draft.instructions = String(repeating: "a", count: 8001); #expect(draft.problems()[.instructions] != nil)
        // Control characters are stripped before counting.
        draft.instructions = String(repeating: "a", count: 199) + "\u{0001}"; #expect(draft.problems()[.instructions] != nil)
        draft.instructions = String(repeating: "a", count: 8000); #expect(draft.problems()[.instructions] == nil)

        draft.tools = []; #expect(draft.problems()[.tools] != nil)
        draft.tools = ["Write"]; #expect(draft.problems()[.tools] != nil)
        draft.tools = ["Bash", "Read"]
        #expect(draft.body.tools == ["Read", "Bash"])

        draft.credit = "A"; #expect(draft.problems()[.credit] != nil)
        draft.credit = String(repeating: "c", count: 61); #expect(draft.problems()[.credit] != nil)
        draft.credit = "Ada L."; #expect(draft.problems()[.credit] == nil)
        #expect(draft.body.credit == "Ada L.")

        draft.licence = false; #expect(draft.problems()[.licence] != nil)
    }

    @Test func theBodySendsCreditAsNullAndReplacesOnlyForAnUpdate() throws {
        let draft = CommunityDraft(name: "Lockie", job: "Checks migrations.", instructions: "x", tools: ["Read"], licence: true)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.body)) as? [String: Any])
        #expect(object.keys.contains("credit"))
        #expect(object["credit"] is NSNull)
        #expect(!object.keys.contains("replaces"))
        var update = draft
        update.replaces = "lockie"
        let again = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(update.body)) as? [String: Any])
        #expect(again["replaces"] as? String == "lockie")
    }

    @Test func requestTextLimits() {
        #expect(CommunityRequest.problem("too short") != nil)
        #expect(CommunityRequest.problem("An agent that checks Terraform plans.") == nil)
        #expect(CommunityRequest.problem(String(repeating: "r", count: 501)) != nil)
    }
}
