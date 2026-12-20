import Foundation

/// An item always comes from its own root manifest. The catalog can constrain
/// the identity or revision, never supply a different title, cover or access.
public struct ShopPackage: Sendable {
    public let info: ReleaseInfo
    public let developer: String?
    public let summary: String?
    public let genre: String?
    public let controls: String?
    public let players: ClosedRange<Int>?
    public let hasDeveloperLog: Bool
    public let icon: Data?
    /// In the same order as the captioned screenshots in info.shopListing.
    public let screenshots: [Data]
    let cost: ShopResources.Budget

    init(kind: PackageKind, in files: ShopResources) throws {
        let initial = files.budget
        let limit = kind == .controller ? 65_536 : 8 * 1_048_576
        let bytes = try files.read(kind.manifest, limit: min(limit, files.budget.manifests))
        files.budget.manifests -= bytes.count
        try ShopXML.check(bytes)
        info = try ReleaseInfo(kind: kind, data: bytes)
        let listing = info.shopListing
        var cover: Data?
        switch kind {
        case .game:
            let game = try Cartridge(snapshot: bytes, in: files)
            guard game.id == info.id, game.title == info.title, game.version == info.version,
                game.allowHTTPS == info.allowsHTTPS, game.updatePolicy == info.updatePolicy,
                game.shopListing == listing
            else { throw CartridgeError("Check for conflicting cartridge metadata.") }
            developer = try game.developer.map { try ShopXML.display($0, field: "developer", limit: 100) }
            summary = try game.summary.map { try ShopXML.display($0, field: "description", limit: 480) }
            genre = try game.genre.map { try ShopXML.display($0, field: "genre", limit: 40) }
            controls = try game.controls.map { try ShopXML.display($0, field: "controls", limit: 360) }
            players = game.players
            hasDeveloperLog = game.developerLog != nil
            cover = game.icon
        case .controller:
            // ReleaseInfo reads ControllerProfile with the personal-driver rules.
            developer = listing?.developer
            summary = listing?.summary
            genre = nil
            controls = nil
            players = nil
            hasDeveloperLog = false
        case .system:
            throw CartridgeError("A shop can list only cartridges and controllers.")
        }
        icon = try listing?.icon.map(files.image) ?? cover
        screenshots = try (listing?.screenshots ?? []).map { try files.image($0.src) }
        cost = files.budget.usage(since: initial)
    }
}

public struct ShopEntry: Sendable, Identifiable {
    public enum Source: Sendable {
        case repository(GitHubSource)
        case folder(String)

        var key: String {
            switch self {
            case .repository(let repo): return repo.url.lowercased()
            case .folder(let path): return "folder/" + path
            }
        }
    }

    public let kind: PackageKind
    public let source: Source
    public let commit: String?
    public internal(set) var expectedID: String?
    public internal(set) var package: ShopPackage?
    public internal(set) var release: GitHubRelease?

    /// Stable within this catalog. Pins and presentation changes don't add items.
    public var id: String { kind.rawValue + "/" + source.key }
    public var packageID: String? { package?.info.id ?? expectedID }

    /// A matching package ID never authorizes replacement. A local copy
    /// without a known origin, or one tracking a fork, needs a separate review.
    public func conflicts(with installedID: String, from origin: GitHubSource?) -> Bool {
        guard let packageID, packageID == installedID else { return false }
        guard case .repository(let repo) = source, let origin else { return true }
        return !repo.matches(origin)
    }

    init(_ node: XMLElement) throws {
        try node.check(["id"], children: ["folder", "repository", "commit"])
        kind = node.name == "cartridge" ? .game : .controller
        if node.attribute(forName: "id") != nil {
            let value = try node.field("id", limit: 120)
            guard kind == .game ? Cartridge.validIdentifier(value) : ControllerProfile.validIdentifier(value)
            else { throw CartridgeError("Check the expected \(kind.label.lowercased()) ID.") }
            expectedID = value
        }
        let local = try node.shopText("folder", limit: 1024, trim: false)
        let remote = try node.shopText("repository", limit: 240)
        switch (local, remote) {
        case (.some(let folder), nil):
            try ShopResources.validate(folder)
            source = .folder(folder)
        case (nil, .some(let url)):
            source = .repository(try GitHubSource(url))
        default:
            throw CartridgeError("Choose one <repository> or <folder> per listing.")
        }
        commit = try node.shopText("commit", limit: 40)
        if let commit {
            guard remote != nil, GitRevision.validCommit(commit), commit.contains(where: { $0 != "0" }) else {
                throw CartridgeError("Pin a GitHub repository with a full 40-character lowercase commit ID.")
            }
        }
    }

    mutating func merge(_ other: ShopEntry) throws {
        guard kind == other.kind, commit == other.commit,
            expectedID == nil || other.expectedID == nil || expectedID == other.expectedID
        else { throw CartridgeError("Conflicting kinds, IDs or pins for the same package source.") }
        expectedID = expectedID ?? other.expectedID
    }

    mutating func load(_ files: ShopResources, reviewed: GitHubRelease? = nil) throws {
        let item = try ShopPackage(kind: kind, in: files)
        guard expectedID == nil || expectedID == item.info.id else {
            throw CartridgeError("The expected package ID differs from \(kind.manifest).")
        }
        if let reviewed, reviewed.info != item.info {
            throw CartridgeError("The package differs from the reviewed manifest.")
        }
        package = item
        release = reviewed
    }
}
