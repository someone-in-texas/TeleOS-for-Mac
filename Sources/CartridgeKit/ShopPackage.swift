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
    /// Package screenshots in author order, or the entry's pinned previews.
    public let screenshots: [Data]
    private(set) var cost: ShopResources.Budget
    private var coverCost: ShopResources.Budget

    /// Both images were decoded and charged when building their previews.
    /// Merge the measured costs without decoding them on the UI thread.
    func replacingBranchCover(from newer: Self) throws -> Self {
        var result = self
        result.cost.media += newer.coverCost.media - coverCost.media
        result.cost.pixels += newer.coverCost.pixels - coverCost.pixels
        result.coverCost = newer.coverCost
        var remaining = ShopResources.Budget()
        try remaining.charge(result.cost)
        return result
    }

    init(
        kind: PackageKind, in files: ShopResources, loadScreenshots: Bool = true,
        repositoryFrames: [PackageListing.Screenshot]? = nil
    ) throws {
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
                game.minimumTeleOSVersion == info.minimumTeleOSVersion, game.shopListing == listing
            else { throw CartridgeError("Check for conflicting cartridge metadata.") }
            developer = try game.developer.map { try ShopXML.display($0, field: "developer", limit: 100) }
            summary = try game.summary.map { try ShopXML.display($0, field: "description", limit: 480) }
            genre = try game.genre.map { try ShopXML.display($0, field: "genre", limit: 40) }
            controls = try game.controls.map { try ShopXML.display($0, field: "controls", limit: 360) }
            // Play defaults to one local seat. An unspecified count isn't a
            // claim by the author about how many people the game supports.
            let root = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever]).rootElement()
            players = (try root?.single("players")) == nil ? nil : game.players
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
        coverCost = try files.accountForBranchCover(beside: icon)
        if !loadScreenshots {
            screenshots = []
        } else if let repositoryFrames {
            screenshots =
                try files.isPreview
                ? files.extraScreenshots() : repositoryFrames.map { try files.image($0.src) }
        } else if listing?.screenshots.isEmpty != false {
            screenshots = try files.extraScreenshots()
        } else {
            screenshots = try (listing?.screenshots ?? []).map { try files.image($0.src) }
        }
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
    public let subdirectory: String?
    public internal(set) var presentation: ShopPresentation
    public internal(set) var previews: [PackageListing.Screenshot]
    public internal(set) var label: String?
    public internal(set) var note: String?
    public internal(set) var access: ShopAccess?
    public internal(set) var identity: ShopIdentity?
    public internal(set) var expectedID: String?
    public internal(set) var package: ShopPackage?
    public internal(set) var release: GitHubRelease?

    /// Stable within this catalog. Pins and presentation changes don't add items.
    var sourceKey: String { source.key + (subdirectory.map { "/" + $0 } ?? "") }
    public var id: String { kind.rawValue + "/" + sourceKey }
    public var packageID: String? { package?.info.id ?? expectedID }
    public var summary: String? { presentation.summary ?? package?.summary ?? note }
    public var genre: String? { presentation.genre ?? package?.genre }
    public var pictures: [Data] {
        presentation.screenshots?.source == .shop ? presentation.images : package?.screenshots ?? []
    }
    public var captions: [String] {
        if let frames = presentation.screenshots?.frames { return frames.map(\.caption) }
        let frames = package?.info.shopListing?.screenshots ?? []
        return (frames.isEmpty ? previews : frames).map(\.caption)
    }
    var repositoryFrames: [PackageListing.Screenshot]? {
        presentation.screenshots?.source == .repository ? presentation.screenshots?.frames : nil
    }

    /// Only the remote requests affect the preview cache. Copy and local
    /// artwork are checked separately as part of the accepted catalog.
    var previewFields: [String] {
        var fields = [String]()
        if presentation.cover?.mode == .override { fields.append("override") }
        if let set = presentation.screenshots { fields.append("screenshots:" + set.source.rawValue) }
        for image in repositoryFrames ?? previews { fields += [image.src, image.caption] }
        return fields
    }

    public var previewKey: String {
        let fields = [id, expectedID ?? "", commit ?? "", identity?.key ?? ""] + previewFields
        return ReleaseInfo.hash(Data(fields.joined(separator: "\n").utf8))
    }

    /// A matching package ID never authorizes replacement. A local copy
    /// without a known origin, or one tracking a fork, needs a separate review.
    public func conflicts(with installedID: String, from origin: GitHubSource?) -> Bool {
        guard let packageID, packageID == installedID else { return false }
        guard case .repository(let repo) = source, let origin else { return true }
        return !repo.matches(origin)
    }

    init(_ node: XMLElement) throws {
        try node.check(
            ["id"],
            children: [
                "folder", "repository", "commit", "subdirectory", "label", "note", "preview", "access", "identity",
                "description", "genre", "cover", "screenshots",
            ])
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
        subdirectory = try node.shopText("subdirectory", limit: 1024, trim: false)
        label = try node.shopText("label", limit: 80)
        note = try node.shopText("note", limit: 240)
        presentation = try ShopPresentation(node)
        previews = try ShopPresentation.frames(node, tag: "preview")
        if let subdirectory { try ShopResources.validate(subdirectory) }
        if subdirectory != nil || !previews.isEmpty || repositoryFrames != nil {
            guard commit != nil, expectedID != nil else {
                throw CartridgeError("Use a pinned package ID for repository previews or a subdirectory.")
            }
        }
        try checkScreenshots()
        access = try node.single("access").map(ShopAccess.init)
        identity = try node.single("identity").map(ShopIdentity.init)
        guard remote != nil || (access == nil && identity == nil) else {
            throw CartridgeError("Use an independent GitHub package for identity and access options.")
        }
    }

    private func checkScreenshots() throws {
        guard previews.isEmpty || presentation.screenshots == nil else {
            throw CartridgeError("Choose either curated screenshots or fallback previews for this entry.")
        }
    }

    mutating func merge(_ other: ShopEntry) throws {
        guard kind == other.kind, commit == other.commit,
            expectedID == nil || other.expectedID == nil || expectedID == other.expectedID
        else { throw CartridgeError("Conflicting kinds, IDs or pins for the same package source.") }
        expectedID = expectedID ?? other.expectedID
        if previews.isEmpty { previews = other.previews }
        try presentation.merge(other.presentation)
        try checkScreenshots()
        label = label ?? other.label
        note = note ?? other.note
        access = access ?? other.access
        identity = identity ?? other.identity
        guard other.previews.isEmpty || other.previews == previews, other.label == nil || label == other.label,
            other.note == nil || note == other.note, other.access == nil || access == other.access,
            other.identity == nil || identity == other.identity
        else { throw CartridgeError("Conflicting details for repeated entries.") }
    }

    mutating func load(_ files: ShopResources, reviewed: GitHubRelease? = nil) throws {
        let item = try ShopPackage(kind: kind, in: files, repositoryFrames: repositoryFrames)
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
