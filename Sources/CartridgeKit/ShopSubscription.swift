import Foundation

/// Transport evidence supplied by the reviewer, never by shop XML. The
/// transport must check ancestry and the exact staged tree before refreshing.
public struct ShopRevision: Sendable {
    public let ownerID: Int64
    public let repositoryID: Int64
    public let revision: GitRevision
    public let tag: PublishedTag?

    public init(ownerID: Int64, repositoryID: Int64, revision: GitRevision, tag: PublishedTag? = nil) throws {
        guard ownerID > 0, repositoryID > 0, !revision.commit.allSatisfy({ $0 == "0" }),
            tag == nil || tag?.commit == revision.commit
        else { throw CartridgeError("Verify the shop owner, repository and exact revision again.") }
        self.ownerID = ownerID
        self.repositoryID = repositoryID
        self.revision = revision
        self.tag = tag
    }

    func accepts(_ next: Self) -> Bool {
        ownerID == next.ownerID && repositoryID == next.repositoryID
            && revision.source.matches(next.revision.source) && revision.branch == next.revision.branch
    }
}

/// Pure snapshot state, separate from installed software, unread dots and
/// receipts. The caller decides when to visit, persist or discard a subscription.
public struct ShopSubscription: Sendable {
    public private(set) var catalog: ShopCatalog
    public private(set) var reviewed: ShopRevision?
    private var visited: Set<String>

    public init(_ catalog: ShopCatalog, reviewed: ShopRevision? = nil) throws {
        if catalog.updatePolicy == .release {
            guard reviewed?.tag?.matches(version: catalog.version) == true else {
                throw CartridgeError("Verify a published tag matching the shop version.")
            }
        } else if reviewed?.tag != nil {
            throw CartridgeError("Review the shop branch for this update policy.")
        }
        self.catalog = catalog
        self.reviewed = reviewed
        visited = Set(catalog.entries.map(\.id))
    }

    public var arrivals: [ShopEntry] { catalog.entries.filter { !visited.contains($0.id) } }

    public mutating func markVisited() { visited = Set(catalog.entries.map(\.id)) }

    public mutating func resolve(_ release: GitHubRelease, at folder: URL) throws {
        catalog = try catalog.resolving(release, at: folder)
    }

    /// A thrown validation error or an ineligible version leaves every byte
    /// of the previous snapshot and the visit history intact.
    @discardableResult
    public mutating func refresh(
        at folder: URL, reviewed next: ShopRevision? = nil, recheckedTag: PublishedTag? = nil
    ) throws -> Bool {
        try refresh(ShopCatalog(at: folder), reviewed: next, recheckedTag: recheckedTag)
    }

    /// Call this overload when staging also resolved newly pinned packages.
    @discardableResult
    public mutating func refresh(
        _ candidate: ShopCatalog, reviewed next: ShopRevision? = nil, recheckedTag: PublishedTag? = nil
    ) throws -> Bool {
        let sameSource: Bool
        switch (reviewed, next) {
        case (nil, nil): sameSource = candidate.root == catalog.root
        case (.some(let prior), .some(let next)): sameSource = prior.accepts(next)
        default: sameSource = false
        }
        guard sameSource, candidate.id == catalog.id, candidate.updatePolicy == catalog.updatePolicy else {
            throw CartridgeError("Review the changed shop source, ID or update policy before switching.")
        }
        guard reviewed?.tag == recheckedTag else {
            throw CartridgeError("The previous shop release tag moved or could not be verified.")
        }
        let resolver = PackageUpdateResolver(
            policy: catalog.updatePolicy, version: catalog.version,
            commit: reviewed?.revision.commit, digest: catalog.manifestDigest)
        guard
            try resolver.offers(
                version: candidate.version, commit: next?.revision.commit,
                digest: candidate.manifestDigest, tag: next?.tag)
        else { return false }
        catalog = try candidate.continuing(catalog)
        reviewed = next
        return true
    }
}
