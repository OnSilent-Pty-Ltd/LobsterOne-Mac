import Combine
import CryptoKit
import Foundation

// MARK: - Pinned public keys
//
// ┌──────────────────────────────────────────────────────────────────────────────────────────┐
// │ THE CATALOG'S PUBLIC KEYS. The one place they live.                                      │
// │                                                                                          │
// │ Paste the output of the backend's `scripts/print-catalog-public-keys.sh` here, as base64: │
// │ - ecdsaP256: the P-256 key, DER SubjectPublicKeyInfo (as KMS GetPublicKey gives it) or    │
// │   x9.63. Either is read.                                                                 │
// │ - mldsa65: the 1952-byte raw ML-DSA-65 key, with the SPKI header stripped.                │
// │                                                                                          │
// │ While either is a placeholder, every catalog fails verification and no community member  │
// │ is shown, fetched or hired. Change both source trees.                                    │
// └──────────────────────────────────────────────────────────────────────────────────────────┘
nonisolated enum CommunityPinnedKeys {
    static let ecdsaP256 = "PASTE-THE-P256-PUBLIC-KEY-HERE"
    static let mldsa65 = "PASTE-THE-ML-DSA-65-PUBLIC-KEY-HERE"
}

/// The two keys the catalog is checked against. Either is nil when what was pinned is not a key,
/// and then nothing verifies.
nonisolated struct CommunityKeys: @unchecked Sendable {
    let ecdsa: P256.Signing.PublicKey?
    /// Raw ML-DSA-65 key bytes. Parsed only on macOS 26 and later, where CryptoKit can use it.
    let mldsa: Data?

    static let mldsaKeyLength = 1952

    init(ecdsa: P256.Signing.PublicKey?, mldsa: Data?) {
        self.ecdsa = ecdsa
        self.mldsa = mldsa
    }

    init(ecdsaBase64: String, mldsaBase64: String) {
        let ecdsaBytes = Data(base64Encoded: ecdsaBase64)
        ecdsa = ecdsaBytes.flatMap { (try? P256.Signing.PublicKey(derRepresentation: $0)) ?? (try? P256.Signing.PublicKey(x963Representation: $0)) }
        mldsa = Data(base64Encoded: mldsaBase64).flatMap { $0.count == Self.mldsaKeyLength ? $0 : nil }
    }

    static var pinned: CommunityKeys {
        CommunityKeys(ecdsaBase64: CommunityPinnedKeys.ecdsaP256, mldsaBase64: CommunityPinnedKeys.mldsa65)
    }

    var arePinned: Bool { ecdsa != nil && mldsa != nil }
}

// MARK: - The catalog

/// `community.json`, as published. Read only after its signatures check out.
nonisolated struct CommunityCatalogFile: Decodable, Equatable, Sendable {
    let format: Int
    let catalogVersion: Int
    let publishedAt: String
    var members: [CommunityMember]
    /// When the signed manifest says it was published. The backend signs again daily with the same
    /// version, so this, not the catalog's own `publishedAt`, says whether it is fresh.
    var signedAt: Date?

    private enum CodingKeys: String, CodingKey { case format, catalogVersion, publishedAt, members }
}

/// One agent in the library, as the catalog describes it.
nonisolated struct CommunityMember: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let agentVersion: Int
    let name: String
    let title: String
    let townJob: String
    let pronoun: String
    let quote: String
    let does: String
    let works: String
    let touches: String
    let firstJob: String
    var tools: [String]
    let instructions: String
    let face: String
    let faceSha256: String
    let credit: String?
    let updatedAt: String

    /// "by Ada L.", or "by a LobsterOne user" for those who stayed anonymous.
    var byline: String {
        let credit = credit.map(CrewRole.oneLine) ?? ""
        return credit.isEmpty ? "by a LobsterOne user" : "by \(credit)"
    }

    /// The face's file name on the server and on disk: content-addressed, so a new face is a new file.
    var faceFileName: String { "\(id)-\(faceSha256.prefix(12)).jpg" }
}

/// The verified catalog with its signatures file: `community.sig.json`.
nonisolated struct CommunitySignatures: Decodable, Sendable {
    let format: Int
    let manifest: String?
    let mldsa65: String?
    let ecdsaP256: String?
}

/// What the keys sign: the catalog's version and the SHA-512 of its exact bytes.
nonisolated struct CommunityManifest: Decodable, Equatable, Sendable {
    let format: Int
    let catalogVersion: Int
    let catalogSha512: String
    let publishedAt: String
}

// MARK: - Verification

/// Checks a catalog exactly as the spec's "Client verification" says. Pure: no files, no network.
nonisolated enum CommunityVerifier {
    static let maxSignatureFile = 64 * 1024
    static let maxManifest = 4 * 1024
    static let maxCatalog = 4 * 1024 * 1024
    static let maxFace = 300 * 1024

    enum Failure: Error, Equatable, CustomStringConvertible {
        case keysNotPinned
        case tooLarge(String)
        case malformed(String)
        case missingSignature(String)
        case badSignature(String)
        case hashMismatch
        case versionMismatch
        case rollback(seen: Int, got: Int)
        case badFace(String)
        case stale(String)

        var description: String {
            switch self {
            case .keysNotPinned: "the catalog keys are not pinned in this build"
            case .tooLarge(let what): "\(what) is larger than expected"
            case .malformed(let what): "\(what) could not be read"
            case .missingSignature(let which): "the \(which) signature is missing"
            case .badSignature(let which): "the \(which) signature does not verify"
            case .hashMismatch: "the catalog does not match its signed SHA-512"
            case .versionMismatch: "the catalog's version is not the signed version"
            case .rollback(let seen, let got): "catalog version \(got) is older than version \(seen), seen before"
            case .badFace(let id): "the face for \(id) does not match its hash"
            case .stale(let date): "the catalog was signed at \(date), outside the 7 days it is good for"
            }
        }
    }

    /// A signed catalog is good for 7 days, and may be up to an hour ahead of this Mac's clock.
    static let maxAge: TimeInterval = 7 * 24 * 3600
    static let maxAhead: TimeInterval = 3600

    static func isFresh(_ signedAt: Date, now: Date) -> Bool {
        signedAt >= now.addingTimeInterval(-maxAge) && signedAt <= now.addingTimeInterval(maxAhead)
    }

    static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// True where ML-DSA-65 is checked as well as ECDSA.
    static var checksMLDSA: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// The catalog, once both signatures (ECDSA everywhere, ML-DSA-65 on macOS 26 and later), the
    /// hash, the version and, when `now` is given, the freshness all check out. Members are then
    /// tidied by `admitted`. Without `now` a stale catalog still verifies, with `signedAt` set, so
    /// the caller can tell stale from forged.
    static func verify(signatures signatureBytes: Data, catalog catalogBytes: Data, keys: CommunityKeys,
                       highestSeen: Int?, now: Date? = Date()) throws -> CommunityCatalogFile {
        guard let ecdsaKey = keys.ecdsa, let mldsaKey = keys.mldsa else { throw Failure.keysNotPinned }
        guard signatureBytes.count <= maxSignatureFile else { throw Failure.tooLarge("the signatures file") }
        guard catalogBytes.count <= maxCatalog else { throw Failure.tooLarge("the catalog") }
        guard let file = try? JSONDecoder().decode(CommunitySignatures.self, from: signatureBytes), file.format == 1 else {
            throw Failure.malformed("the signatures file")
        }
        guard let manifestText = file.manifest, let manifest = Data(base64Encoded: manifestText) else {
            throw Failure.malformed("the manifest")
        }
        guard manifest.count <= maxManifest else { throw Failure.tooLarge("the manifest") }
        // Both halves must be there on every Mac, whichever this one can check.
        guard let ecdsaText = file.ecdsaP256, !ecdsaText.isEmpty else { throw Failure.missingSignature("ECDSA") }
        guard let mldsaText = file.mldsa65, !mldsaText.isEmpty else { throw Failure.missingSignature("ML-DSA") }
        guard let ecdsaBytes = Data(base64Encoded: ecdsaText),
              let ecdsaSignature = try? P256.Signing.ECDSASignature(derRepresentation: ecdsaBytes),
              ecdsaKey.isValidSignature(ecdsaSignature, for: manifest) else { throw Failure.badSignature("ECDSA") }
        guard let mldsaSignature = Data(base64Encoded: mldsaText) else { throw Failure.badSignature("ML-DSA") }
        if #available(macOS 26, *) {
            guard let key = try? MLDSA65.PublicKey(rawRepresentation: mldsaKey),
                  key.isValidSignature(mldsaSignature, for: manifest) else { throw Failure.badSignature("ML-DSA") }
        }

        guard let signed = try? JSONDecoder().decode(CommunityManifest.self, from: manifest), signed.format == 1 else {
            throw Failure.malformed("the manifest")
        }
        guard hex(SHA512.hash(data: catalogBytes)) == signed.catalogSha512.lowercased() else { throw Failure.hashMismatch }
        guard let signedAt = date(signed.publishedAt) else { throw Failure.malformed("the manifest's date") }
        if let highestSeen, signed.catalogVersion < highestSeen {
            throw Failure.rollback(seen: highestSeen, got: signed.catalogVersion)
        }
        guard let catalog = try? JSONDecoder().decode(CommunityCatalogFile.self, from: catalogBytes), catalog.format == 1 else {
            throw Failure.malformed("the catalog")
        }
        guard catalog.catalogVersion == signed.catalogVersion else { throw Failure.versionMismatch }
        // An equal version signed again later is fine: only a lower version is a rollback.
        if let now, !isFresh(signedAt, now: now) { throw Failure.stale(signed.publishedAt) }
        var out = admitted(catalog)
        out.signedAt = signedAt
        return out
    }

    /// Throws unless the face is the one the catalog names.
    static func checkFace(_ data: Data, for member: CommunityMember) throws {
        guard data.count <= maxFace, hex(SHA256.hash(data: data)) == member.faceSha256.lowercased() else {
            throw Failure.badFace(member.id)
        }
    }

    /// Members the app will show: a plain id that is no one else's, a face path it expects, and
    /// only the tools the crew may have. Others are left out, and logged.
    static func admitted(_ catalog: CommunityCatalogFile) -> CommunityCatalogFile {
        var seen = Set<String>()
        var out = catalog
        out.members = catalog.members.compactMap { member in
            var member = member
            member.tools = CommunityRules.allowedTools.filter(member.tools.contains)
            let texts = [member.name, member.title, member.townJob, member.pronoun, member.quote, member.does, member.works,
                         member.touches, member.firstJob, member.instructions, member.credit ?? ""]
            let ok = CommunityRules.isPlainID(member.id)
                && CommunityRules.isLatinName(member.name)
                && !texts.contains(where: CommunityRules.hasInvisibles)
                && !CommunityRules.reservedSlugs.contains(member.id)
                && !CommunityRules.reservedSlugs.contains(CrewRole.slug(member.name))
                && !CrewRole.oneLine(member.name).isEmpty
                && member.agentVersion >= 1
                && member.faceSha256.count == 64 && member.faceSha256.allSatisfy(\.isHexDigit)
                && member.face == "faces/\(member.faceFileName)"
                && !member.tools.isEmpty
                && seen.insert(member.id).inserted
            if !ok { NSLog("LobsterOne community: left out a member the app can't use: %@", String(member.id.prefix(60))) }
            return ok ? member : nil
        }
        return out
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - On disk

/// The last verified catalog, its signatures and its faces, under Application Support. What is
/// read back is checked again before it is used, so a file changed on disk shows nobody.
nonisolated struct CommunityStore: Sendable {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LobsterOne/Community")
    }

    var catalogURL: URL { directory.appendingPathComponent("community.json") }
    var signaturesURL: URL { directory.appendingPathComponent("community.sig.json") }
    var stateURL: URL { directory.appendingPathComponent("state.json") }
    var facesDirectory: URL { directory.appendingPathComponent("Faces") }

    func faceURL(for member: CommunityMember) -> URL { facesDirectory.appendingPathComponent(member.faceFileName) }

    private struct State: Codable { var highestVersion: Int }

    /// The highest catalog version this Mac has verified.
    func highestVersion() -> Int? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return (try? JSONDecoder().decode(State.self, from: data))?.highestVersion
    }

    /// The stored catalog, verified again with today's keys. Freshness is the caller's to judge,
    /// from `signedAt`: a stale catalog is still the last one verified.
    func loadVerified(keys: CommunityKeys) -> CommunityCatalogFile? {
        guard let signatures = try? Data(contentsOf: signaturesURL), let catalog = try? Data(contentsOf: catalogURL) else { return nil }
        do {
            return try CommunityVerifier.verify(signatures: signatures, catalog: catalog, keys: keys, highestSeen: highestVersion(), now: nil)
        } catch {
            NSLog("LobsterOne community: the stored catalog was not used: %@", String(describing: error))
            return nil
        }
    }

    /// A stored face, only when it still matches its hash.
    func verifiedFace(for member: CommunityMember) -> URL? {
        let url = faceURL(for: member)
        guard let data = try? Data(contentsOf: url), (try? CommunityVerifier.checkFace(data, for: member)) != nil else { return nil }
        return url
    }

    /// Faces first, then the catalog and its signatures, then the version; faces no member uses go.
    func save(signatures: Data, catalog: Data, verified: CommunityCatalogFile, faces: [String: Data]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: facesDirectory, withIntermediateDirectories: true)
        for member in verified.members {
            guard let data = faces[member.id] else { continue }
            try data.write(to: faceURL(for: member), options: .atomic)
        }
        try catalog.write(to: catalogURL, options: .atomic)
        try signatures.write(to: signaturesURL, options: .atomic)
        let highest = max(highestVersion() ?? 0, verified.catalogVersion)
        try JSONEncoder().encode(State(highestVersion: highest)).write(to: stateURL, options: .atomic)
        let kept = Set(verified.members.map(\.faceFileName))
        for file in (try? fm.contentsOfDirectory(atPath: facesDirectory.path)) ?? [] where !kept.contains(file) {
            try? fm.removeItem(at: facesDirectory.appendingPathComponent(file))
        }
    }
}

// MARK: - Fetching

nonisolated enum CommunityFetch {
    /// Reads one URL, refusing anything over `limit` bytes.
    typealias Get = @Sendable (URL, Int) async throws -> Data

    struct HTTPFailure: Error, CustomStringConvertible {
        let status: Int
        let url: URL
        var description: String { "HTTP \(status) for \(url.lastPathComponent)" }
    }

    /// Streams the body, so an oversized one is refused by its declared length or stopped as soon
    /// as it passes the limit, never held whole.
    static let live: Get = { url, limit in
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            bytes.task.cancel()
            throw HTTPFailure(status: status, url: url)
        }
        do {
            return try await read(bytes, expectedLength: response.expectedContentLength, limit: limit, name: url.lastPathComponent)
        } catch {
            bytes.task.cancel()
            throw error
        }
    }

    /// Collects a byte stream up to `limit`. A declared length over the limit is refused before
    /// anything is read; otherwise reading stops at the first byte past it.
    static func read<Bytes: AsyncSequence>(_ bytes: Bytes, expectedLength: Int64, limit: Int, name: String) async throws -> Data
    where Bytes.Element == UInt8 {
        if expectedLength > Int64(limit) { throw CommunityVerifier.Failure.tooLarge(name) }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(expectedLength))))
        for try await byte in bytes {
            guard data.count < limit else { throw CommunityVerifier.Failure.tooLarge(name) }
            data.append(byte)
        }
        return data
    }

    /// Fetches, verifies and stores a new catalog, faces included. Any failure throws and leaves
    /// what was stored before exactly as it was.
    static func update(store: CommunityStore, keys: CommunityKeys, base: URL = Constants.communityCatalogBase,
                       now: Date = Date(), get: Get = live) async throws -> CommunityCatalogFile {
        // Without real keys nothing could verify, so nothing is fetched.
        guard keys.arePinned else { throw CommunityVerifier.Failure.keysNotPinned }
        let signatures = try await get(base.appendingPathComponent("community.sig.json"), CommunityVerifier.maxSignatureFile)
        let catalog = try await get(base.appendingPathComponent("community.json"), CommunityVerifier.maxCatalog)
        let verified = try CommunityVerifier.verify(signatures: signatures, catalog: catalog, keys: keys,
                                                    highestSeen: store.highestVersion(), now: now)
        var faces: [String: Data] = [:]
        for member in verified.members {
            if store.verifiedFace(for: member) != nil { continue }
            let data = try await get(base.appendingPathComponent(member.face), CommunityVerifier.maxFace)
            try CommunityVerifier.checkFace(data, for: member)
            faces[member.id] = data
        }
        try store.save(signatures: signatures, catalog: catalog, verified: verified, faces: faces)
        return verified
    }
}

/// Where each verified member's face is on disk, for `CrewPortrait`. Only verified faces go in.
nonisolated final class CommunityFaces: @unchecked Sendable {
    static let shared = CommunityFaces()
    private let lock = NSLock()
    private var urls: [String: URL] = [:]

    func url(for id: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return urls[id]
    }

    func set(_ next: [String: URL]) {
        lock.lock(); defer { lock.unlock() }
        urls = next
    }
}

/// The community library as this Mac knows it: only ever a verified catalog, or nothing.
@MainActor
final class CommunityCatalog: ObservableObject {
    static let shared = CommunityCatalog()

    /// The last verified catalog, fresh or not. Shown only through `catalog`.
    @Published private var held: CommunityCatalogFile?
    /// Set when the newest catalog the CDN serves verified but is stale.
    @Published private var servedStale = false
    private let store: CommunityStore
    private let keys: CommunityKeys
    private let get: CommunityFetch.Get
    private var lastAttempt: Date?
    private var fetching = false

    init(store: CommunityStore = CommunityStore(), keys: CommunityKeys = .pinned, get: @escaping CommunityFetch.Get = CommunityFetch.live) {
        self.store = store
        self.keys = keys
        self.get = get
        if keys.arePinned { show(store.loadVerified(keys: keys)) }
    }

    /// The verified catalog while it is fresh; nil before one verifies and while it is stale.
    var catalog: CommunityCatalogFile? { isStale ? nil : held }

    /// True when the library can't be vouched for right now: the catalog is past its 7 days or
    /// ahead of the clock. Hire then shows no one, and hired members are left as they are.
    var isStale: Bool {
        if servedStale { return true }
        guard let held else { return false }
        return held.signedAt.map { !CommunityVerifier.isFresh($0, now: Date()) } ?? true
    }

    var members: [CommunityMember] { catalog?.members ?? [] }

    func member(_ id: String) -> CommunityMember? { catalog?.members.first { $0.id == id } }

    /// Looks for a newer catalog at most once in `interval`. A failure keeps what was verified.
    func refresh(ifOlderThan interval: TimeInterval = 3600) async {
        guard keys.arePinned, !fetching, lastAttempt.map({ Date().timeIntervalSince($0) >= interval }) ?? true else { return }
        fetching = true
        lastAttempt = Date()
        defer { fetching = false }
        let store = store, keys = keys, get = get
        do {
            let verified = try await Task.detached { try await CommunityFetch.update(store: store, keys: keys, get: get) }.value
            servedStale = false
            show(verified)
        } catch {
            if case CommunityVerifier.Failure.stale = error { servedStale = true }
            NSLog("LobsterOne community: kept the last verified catalog: %@", String(describing: error))
        }
    }

    private func show(_ verified: CommunityCatalogFile?) {
        held = verified
        var faces: [String: URL] = [:]
        for member in verified?.members ?? [] {
            if let url = store.verifiedFace(for: member) { faces[member.id] = url }
        }
        CommunityFaces.shared.set(faces)
    }
}
