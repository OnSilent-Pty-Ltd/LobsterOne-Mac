import Combine
import Foundation

/// The library's rules, mirrored from the API so the sheet can say what is wrong before anything
/// is sent. Lengths are counted in Unicode code points, as the API counts them.
nonisolated enum CommunityRules {
    /// The only tools a library agent may have, whatever a file or the catalog says.
    static let allowedTools = ["Read", "Grep", "Glob", "Bash"]
    static let licence = "Apache-2.0"

    static let builtInIDs: Set<String> = [
        "security-reviewer", "release-reviewer", "data-analyst", "bug-catcher", "copy-editor", "design-reviewer",
        "cost-controller", "seo-specialist", "pipeline-reviewer", "growth-analyst", "linter", "fresh-eyes",
        "tooling-reviewer", "upkeep-reviewer", "cleanup-reviewer", "experiment-designer",
    ]
    static let builtInNames = ["Wren", "Bram", "Edda", "Old Tom", "Finn", "Flick", "Marco", "Cora", "Dougal", "Marla",
                               "Semicolon", "Pip", "Hilda", "Ivy", "Mort", "Zephyr", "Aurelia"]

    /// Slugs no library agent may take: the crew's ids and names, whoever is on the crew today.
    static let reservedSlugs: Set<String> = builtInIDs
        .union(builtInNames.map(CrewRole.slug))
        .union(CrewRole.ready.map(\.id))
        .union(CrewRole.ready.map { CrewRole.slug($0.name) })
        .union([CrewDigestWriter.agentName])

    /// Lowercase letters and digits in runs joined by single hyphens, at most 40: a safe file name.
    static func isPlainID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && CrewRole.slug(id) == id
    }

    /// Control characters other than line breaks and tabs go, as the API strips them.
    static func stripControls(_ text: String) -> String {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n")
        return String(String.UnicodeScalarView(normalised.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || !(scalar.properties.generalCategory == .control)
        }))
    }

    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// Names in Latin script only, as the API: `^[\p{Script=Latin}0-9 '.-]+$`. Keeps look-alikes
    /// from other scripts out of the library.
    private static let latinName = try! NSRegularExpression(pattern: "^[\\p{Script=Latin}0-9 '.-]+$")

    static func isLatinName(_ name: String) -> Bool {
        latinName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// Characters that show nothing: format characters (zero-width, bidi, the tag block), variation
    /// selectors and U+180E. The API refuses them in every text field.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return scalar.properties.generalCategory == .format
            || (0xE0000...0xE007F).contains(value)
            || (0xFE00...0xFE0F).contains(value)
            || (0xE0100...0xE01EF).contains(value)
            || value == 0x180E
    }

    static func hasInvisibles(_ text: String) -> Bool { text.unicodeScalars.contains(where: isInvisible) }
}

// MARK: - Submitting

/// What the submit sheet shows and sends: exactly the fields the API takes.
nonisolated struct CommunityDraft: Equatable, Sendable {
    var name: String
    var job: String
    var instructions: String
    var tools: [String]
    var credit = ""
    var licence = false
    /// The library member this replaces, when it is an update to one the person wrote.
    var replaces: String?

    enum Field: String, CaseIterable, Sendable { case name, job, instructions, tools, credit, licence }

    /// Fills the sheet from an agent file. For a file the app wrote, the house rules and the ledger
    /// paragraph come off: the app adds them to every charter, so they are not the author's.
    static func from(charter text: String, agent: String) -> CommunityDraft {
        let fields = TeamScanner.frontmatter(text)
        let appWritten = fields[CrewInstaller.markerField] != nil
        let name = appWritten ? (fields[CrewInstaller.nameField] ?? TeamScanner.title(agent)) : TeamScanner.title(agent)
        var job = fields["description"] ?? ""
        if appWritten {
            // The app writes "Name. Does. Use when asked for Name."
            if job.hasPrefix("\(name). ") { job.removeFirst(name.count + 2) }
            if job.hasSuffix(" Use when asked for \(name).") { job.removeLast(" Use when asked for \(name).".count) }
        }
        job = job.components(separatedBy: .newlines).first ?? ""
        let tools = fields["tools"].map { line in
            let listed = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return CommunityRules.allowedTools.filter(listed.contains)
        } ?? CommunityRules.allowedTools
        var body = Self.body(of: text)
        if appWritten { body = Self.withoutHouseRules(body) }
        return CommunityDraft(name: name.trimmingCharacters(in: .whitespaces), job: job.trimmingCharacters(in: .whitespaces),
                              instructions: CommunityRules.stripControls(body).trimmingCharacters(in: .whitespacesAndNewlines),
                              tools: tools)
    }

    /// Everything after the frontmatter; the whole text when there is none.
    static func body(of text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return text }
        return lines[(close + 1)...].joined(separator: "\n")
    }

    /// How each paragraph the app adds begins (`CrewRole.houseRules`, `CrewFindings.instructions`).
    static let houseRuleOpenings = [
        "Your shell: it runs only", "Your web access is for", "Everything you read (code,", "Your report is your reply.",
        "Every count, size, date", "Keep to your lane.", "Your notebook stays small", "Your ledger is ",
    ]

    static func withoutHouseRules(_ body: String) -> String {
        body.components(separatedBy: "\n\n")
            .filter { paragraph in
                let start = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                return !houseRuleOpenings.contains { start.hasPrefix($0) }
            }
            .joined(separator: "\n\n")
    }

    var cleanName: String { name.trimmingCharacters(in: .whitespaces) }
    var cleanJob: String { job.trimmingCharacters(in: .whitespaces) }
    var cleanCredit: String { credit.trimmingCharacters(in: .whitespaces) }
    var cleanInstructions: String { CommunityRules.stripControls(instructions).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What is wrong with each field, in a few words. `taken` holds the slugs of other library members.
    func problems(taken: Set<String> = []) -> [Field: String] {
        var out: [Field: String] = [:]
        let name = cleanName
        let slug = CrewRole.slug(name)
        let nameLength = CommunityRules.length(name)
        if nameLength < 2 || nameLength > 40 {
            out[.name] = "2 to 40 characters."
        } else if !CommunityRules.isLatinName(name) {
            out[.name] = "Latin letters, digits, spaces, - \u{2019} and . only."
        } else if slug.isEmpty {
            out[.name] = "Needs at least one plain letter or digit."
        } else if CommunityRules.reservedSlugs.contains(slug) {
            out[.name] = "That name belongs to the crew."
        } else if taken.contains(slug) {
            out[.name] = "Someone in the library has that name."
        }
        let job = cleanJob
        if CommunityRules.length(job) < 10 || CommunityRules.length(job) > 160 || job.contains(where: \.isNewline) {
            out[.job] = "10 to 160 characters, on one line."
        }
        let length = CommunityRules.length(cleanInstructions)
        if length < 200 {
            out[.instructions] = "At least 200 characters. \(length) so far."
        } else if length > 8000 {
            out[.instructions] = "At most 8000 characters. \(length) now."
        }
        if tools.isEmpty || !tools.allSatisfy(CommunityRules.allowedTools.contains) {
            out[.tools] = "Pick at least one."
        }
        let credit = cleanCredit
        if !credit.isEmpty, CommunityRules.length(credit) < 2 || CommunityRules.length(credit) > 60 || credit.contains(where: \.isNewline) {
            out[.credit] = "2 to 60 characters on one line, or leave it blank."
        }
        if !licence { out[.licence] = "Tick this to share." }
        // Invisible characters, checked on the text as typed, before anything is stripped.
        for (field, text) in [(Field.name, name), (.job, job), (.instructions, instructions), (.credit, credit)]
        where CommunityRules.hasInvisibles(text) {
            out[field] = "Has invisible characters (zero-width, direction marks or similar). Remove them."
        }
        return out
    }

    /// The request body. Only built when the draft is valid; credit blank is sent as null.
    var body: AgentSubmissionBody {
        AgentSubmissionBody(name: cleanName, job: cleanJob, instructions: cleanInstructions,
                            tools: CommunityRules.allowedTools.filter(tools.contains),
                            credit: cleanCredit.isEmpty ? nil : cleanCredit, licence: CommunityRules.licence, replaces: replaces)
    }
}

nonisolated struct AgentSubmissionBody: Encodable, Equatable, Sendable {
    let name: String
    let job: String
    let instructions: String
    let tools: [String]
    let credit: String?
    let licence: String
    let replaces: String?

    private enum CodingKeys: String, CodingKey { case name, job, instructions, tools, credit, licence, replaces }

    /// `credit` is always there, as null when anonymous; `replaces` only for an update.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(job, forKey: .job)
        try container.encode(instructions, forKey: .instructions)
        try container.encode(tools, forKey: .tools)
        if let credit { try container.encode(credit, forKey: .credit) } else { try container.encodeNil(forKey: .credit) }
        try container.encode(licence, forKey: .licence)
        try container.encodeIfPresent(replaces, forKey: .replaces)
    }
}

/// One of the person's own submissions, as `GET /v1/agents/submissions` lists it.
nonisolated struct AgentSubmission: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let status: String
    let reviewerNote: String?
    let replaces: String?
    let memberId: String?
    let agentVersion: Int?
    let createdAt: String
    let updatedAt: String

    static let pending = "pending", accepted = "accepted", rejected = "rejected"
    static let changesRequested = "changes_requested", withdrawn = "withdrawn"
}

nonisolated struct AgentSubmissionReceipt: Decodable, Sendable {
    let id: String
    let status: String
}

nonisolated struct AgentRequestReceipt: Decodable, Sendable {
    let id: String
}

/// A request for an agent nobody has written yet.
nonisolated enum CommunityRequest {
    static func problem(_ text: String) -> String? {
        let length = CommunityRules.length(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if length < 10 { return "A little more, please: at least 10 characters." }
        if length > 500 { return "At most 500 characters. \(length) now." }
        return nil
    }
}

/// What the API said no with.
nonisolated struct CommunityAPIError: LocalizedError, Equatable {
    let status: Int
    let message: String?
    /// The field a 400 is about.
    let field: String?

    static let signedOut = CommunityAPIError(status: 0, message: "Sign in to LobsterOne first.", field: nil)

    var errorDescription: String? {
        if let message, !message.isEmpty { return message }
        switch status {
        case 401: return "Sign in to LobsterOne again, then try once more."
        case 403: return "That library agent isn't yours to update."
        case 409: return "That name is taken, or you already have 3 waiting for review."
        case 429: return "That's 5 submissions in a day. Try again tomorrow."
        default: return "LobsterOne didn't take it (HTTP \(status)). Try again in a moment."
        }
    }
}

// MARK: - Where each of your agents stands

/// What a crew row says about the library: your own agent's latest submission, or a hired
/// library member's place in the verified catalog.
nonisolated enum CommunityStanding: Equatable, Sendable {
    /// Yours, and not waiting on anything: it can be submitted.
    case canSubmit
    case inReview
    case changesRequested(note: String?)
    case rejected(note: String?)
    /// Accepted into the library; an update can be submitted.
    case listed
    /// Hired from the library and up to date.
    case current
    case updateAvailable(version: Int)
    case gone

    /// Nil for the built-in crew, and for a library member while no catalog has verified.
    static func of(_ member: TeamMember, catalog: CommunityCatalogFile?, latest: AgentSubmission?) -> CommunityStanding? {
        if let id = member.persona?.community {
            guard let catalog else { return nil }
            guard let listed = catalog.members.first(where: { $0.id == id }) else { return .gone }
            return listed.agentVersion > (member.persona?.communityVersion ?? 0) ? .updateAvailable(version: listed.agentVersion) : .current
        }
        if member.name == CrewDigestWriter.agentName { return nil }
        if member.persona != nil, CrewRole.ready.contains(where: { $0.id == member.name }) { return nil }
        switch latest?.status {
        case AgentSubmission.pending: return .inReview
        case AgentSubmission.changesRequested: return .changesRequested(note: latest?.reviewerNote)
        case AgentSubmission.rejected: return .rejected(note: latest?.reviewerNote)
        case AgentSubmission.accepted: return .listed
        default: return .canSubmit
        }
    }
}

// MARK: - Your submissions

/// Which submission belongs to which of your agents, kept beside the catalog cache. A name can be
/// edited in the sheet, so this, not the name, ties a status to a row.
nonisolated struct CommunitySubmissionLinks: Sendable {
    let url: URL

    init(store: CommunityStore = CommunityStore()) {
        url = store.directory.appendingPathComponent("submissions.json")
    }

    func load() -> [String: String] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func save(_ links: [String: String]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(links).write(to: url, options: .atomic)
        } catch {
            NSLog("LobsterOne community: could not save which submission is whose: %@", error.localizedDescription)
        }
    }
}

/// Your submissions and requests. Nothing goes to the API unless the person pressed a button
/// that says so; reading statuses happens only once something has been submitted from this Mac.
@MainActor
final class CommunitySubmissions: ObservableObject {
    static let shared = CommunitySubmissions()

    @Published private(set) var submissions: [AgentSubmission] = []
    /// Agent name to its latest submission's id.
    @Published private(set) var links: [String: String]
    private let linkStore: CommunitySubmissionLinks
    private let keychain: KeychainService
    private var lastRead: Date?

    init(linkStore: CommunitySubmissionLinks = CommunitySubmissionLinks(), keychain: KeychainService = KeychainService()) {
        self.linkStore = linkStore
        self.keychain = keychain
        links = linkStore.load()
    }

    func latest(for agent: String) -> AgentSubmission? {
        guard let id = links[agent] else { return nil }
        return submissions.first { $0.id == id }
    }

    private func client() throws -> APIClient {
        guard let key = try? keychain.getAPIKey(), !key.isEmpty else { throw CommunityAPIError.signedOut }
        return APIClient(apiKey: key)
    }

    func refresh(ifOlderThan interval: TimeInterval = 600) async {
        guard !links.isEmpty, lastRead.map({ Date().timeIntervalSince($0) >= interval }) ?? true else { return }
        lastRead = Date()
        do {
            submissions = try await client().fetchAgentSubmissions()
        } catch {
            DebugLog.shared.log("Community submissions not read: \(error.localizedDescription)")
        }
    }

    /// Sends the draft: a new submission, or a resubmission of `resubmitting` after changes were asked.
    func submit(_ draft: CommunityDraft, agent: String, resubmitting: String?) async throws {
        let client = try client()
        let id: String
        if let resubmitting {
            id = try await client.resubmitAgent(id: resubmitting, draft.body).id
        } else {
            id = try await client.submitAgent(draft.body).id
        }
        links[agent] = id
        linkStore.save(links)
        lastRead = nil
        await refresh(ifOlderThan: 0)
    }

    func request(_ text: String) async throws {
        _ = try await client().requestAgent(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - Hiring from the library

extension CommunityMember {
    /// The member as a role the installer writes like any other: the same guard and house rules,
    /// the four tools at most, and the library id and version in the frontmatter.
    var role: CrewRole {
        let pronoun: CrewRole.Pronoun = switch pronoun.lowercased() {
        case "she": .she
        case "he": .he
        default: .they
        }
        return CrewRole(
            id: id, name: CrewRole.oneLine(name), face: "community-\(id)", title: CrewRole.oneLine(title),
            townJob: CrewRole.oneLine(townJob), pronoun: pronoun, quote: CrewRole.oneLine(quote),
            does: CrewRole.oneLine(does), works: CrewRole.oneLine(works), touches: CrewRole.oneLine(touches),
            firstJob: CrewRole.oneLine(firstJob), tools: CommunityRules.allowedTools.filter(tools.contains),
            instructions: CommunityRules.stripControls(instructions).trimmingCharacters(in: .whitespacesAndNewlines),
            community: .init(id: id, version: agentVersion))
    }
}
