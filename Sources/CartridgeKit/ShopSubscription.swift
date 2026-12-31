import Foundation

/// Transport evidence supplied by the reviewer, never by shop XML. The
/// transport must check ancestry and the exact staged tree before refreshing.
public struct ShopRevision: Sendable, Codable, Equatable {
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

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            ownerID: fields.decode(Int64.self, forKey: .ownerID),
            repositoryID: fields.decode(Int64.self, forKey: .repositoryID),
            revision: fields.decode(GitRevision.self, forKey: .revision),
            tag: fields.decodeIfPresent(PublishedTag.self, forKey: .tag))
    }

    public var sourceKey: String {
        let parts = [revision.source.url.lowercased(), String(ownerID), String(repositoryID), revision.branch]
        return ReleaseInfo.hash(Data(parts.joined(separator: "\n").utf8))
    }

    public func accepts(_ next: Self) -> Bool {
        ownerID == next.ownerID && repositoryID == next.repositoryID
            && revision.source.matches(next.revision.source) && revision.branch == next.revision.branch
    }
}

/// Pure snapshot state, separate from installed software, unread dots and
/// receipts. The caller decides when to visit, persist or discard a subscription.
public struct ShopSubscription: Sendable {
    public internal(set) var catalog: ShopCatalog
    public private(set) var reviewed: ShopRevision?
    private var visited: Set<String>

    /// Persist only the player's choice, visit history and identity bindings.
    /// Artwork, package manifests and the GitHub login never go in this record.
    public struct Record: Codable, Sendable, Identifiable, Equatable {
        public let reviewed: ShopRevision?
        public let local: URL?
        public let shopID: String
        public let name: String
        public let version: String
        public let policy: UpdatePolicy
        let digest: String
        fileprivate let visited: Set<String>
        let history: [String: ShopCatalog.SourceRecord]
        let sourceHistory: ShopSourceHistory?
        public var hasSourceHistory: Bool { sourceHistory != nil }
        public var id: String {
            reviewed?.sourceKey ?? ReleaseInfo.hash(Data(("local/" + (local?.path ?? "")).utf8))
        }

        /// Check the record independently of the catalog. The cache may be
        /// empty and a local authoring folder may be temporarily unavailable.
        func validate() throws {
            let invalid = CartridgeError("Check the saved shop subscription and its source history.")
            guard (reviewed == nil) != (local == nil), shopID.contains("."), Cartridge.validIdentifier(shopID),
                name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                (policy == .release) == (reviewed?.tag != nil),
                reviewed?.tag?.matches(version: version) != false,
                Self.validDigest(digest), visited.count <= 128, history.count <= 4096
            else { throw invalid }
            _ = try ShopXML.display(name, field: "name", limit: 80)
            _ = try PackageVersion(version)
            if let local {
                guard local.isFileURL, local.path.hasPrefix("/"), !local.path.utf8.contains(0),
                    local == URL(fileURLWithPath: local.path, isDirectory: true)
                else { throw invalid }
            }
            var ids = Set<String>()
            for (key, source) in history {
                try Self.validate(source, key: key)
                if let id = source.id, !ids.insert(id).inserted { throw invalid }
            }
            if let sourceHistory {
                guard reviewed != nil else { throw ShopSourceError.history }
                for (key, source) in sourceHistory.retired { try Self.validate(source, key: key) }
                for (key, source) in sourceHistory.skipped { try Self.validate(source, key: key) }
                for (key, prior) in sourceHistory.observed ?? [:] {
                    for row in prior { try Self.validate(row, key: key) }
                }
                _ = try sourceHistory.validate(shop: shopID, records: history)
            }
            for entry in visited {
                let parts = entry.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, history[String(parts[1])]?.kind.rawValue == String(parts[0]) else {
                    throw invalid
                }
            }
        }

        private static func validDigest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
        }

        /// History includes removed listings. Validate their origin as well
        /// so a later reappearance cannot claim another package's review.
        private static func validate(_ source: ShopCatalog.SourceRecord, key: String) throws {
            let invalid = CartridgeError("Check the saved shop’s package identities.")
            guard source.kind != .system else { throw invalid }
            if let id = source.id {
                guard source.kind == .game ? Cartridge.validIdentifier(id) : ControllerProfile.validIdentifier(id)
                else { throw invalid }
            }
            let folder = "folder/"
            if key.utf8.starts(with: folder.utf8) {
                guard source.id != nil, source.pin == nil, source.review == nil, source.identity == nil else {
                    throw invalid
                }
                try ShopResources.validate(String(key.unicodeScalars.dropFirst(folder.count)))
                return
            }
            // Split after https://github.com/owner/repo, preserving any
            // case-sensitive package subdirectory exactly as authored.
            let parts = key.unicodeScalars.split(separator: "/", maxSplits: 5, omittingEmptySubsequences: false)
            let address = parts.prefix(5).map(String.init).joined(separator: "/")
            let repo = try GitHubSource(address)
            guard repo.url.lowercased() == address else { throw invalid }
            if parts.count == 6 {
                guard source.id != nil, source.pin != nil else { throw invalid }
                try ShopResources.validate(String(parts[5]))
            }
            if let pin = source.pin {
                guard GitRevision.validCommit(pin), pin.contains(where: { $0 != "0" }) else { throw invalid }
            }
            if let identity = source.identity {
                guard identity.owner > 0, identity.repository > 0 else { throw invalid }
                if let review = source.review {
                    guard identity.owner == review.ownerID, identity.repository == review.repositoryID else {
                        throw invalid
                    }
                }
            }
            if let review = source.review {
                guard source.id != nil, review.ownerID > 0, review.repositoryID > 0,
                    repo.matches(review.revision.source), review.revision.commit.contains(where: { $0 != "0" }),
                    source.pin == nil || source.pin == review.revision.commit,
                    review.tag == nil || review.tag?.commit == review.revision.commit,
                    validDigest(review.digest), !review.xmlOnly, review.pin == nil
                else { throw invalid }
            }
        }

        public func restoring(_ catalog: ShopCatalog) throws -> ShopSubscription {
            try restoring(catalog, verified: nil)
        }

        /// Only a verified Git snapshot or the exact, checked bundle can
        /// supply a companion that a pre-move reader never recorded. The
        /// player must already have every listed source at the same pin.
        func restoring(_ catalog: ShopCatalog, verified revision: ShopRevision?) throws -> ShopSubscription {
            try validate()
            let legacy =
                revision != nil && revision == reviewed && sourceHistory == nil
                && catalog.moves != nil && history.values.allSatisfy { $0.identity == nil }
            guard catalog.id == shopID, catalog.name == name, catalog.manifestDigest == digest,
                catalog.updatePolicy == policy, catalog.version == version,
                legacy || catalog.moves?.bytes == sourceHistory?.document,
                reviewed != nil || local == catalog.root,
                catalog.entries.allSatisfy({ entry in
                    guard let saved = history[entry.sourceKey] else { return false }
                    return saved.kind == entry.kind && saved.pin == entry.commit
                        && (entry.packageID == nil || entry.packageID == saved.id)
                })
            else { throw CartridgeError("The saved catalog changed. Refresh or review this shop again.") }
            var subscription = try ShopSubscription(catalog, reviewed: reviewed)
            var records = history
            if legacy {
                for entry in catalog.entries {
                    guard let index = history.index(forKey: entry.sourceKey),
                        history[index].key.utf8.elementsEqual(entry.sourceKey.utf8)
                    else { throw ShopSourceError.evidence }
                    let (key, saved) = history[index]
                    records[key] = ShopCatalog.SourceRecord(
                        kind: saved.kind, id: saved.id, pin: saved.pin, review: saved.review,
                        identity: entry.identity)
                }
            }
            try subscription.catalog.restore(records, prior: sourceHistory)
            subscription.visited = visited
            if legacy {
                guard subscription.catalog.pendingSources.isEmpty else { throw ShopSourceError.history }
                try subscription.record.validate()
            }
            return subscription
        }

        /// Check the catalog before spending any network requests on changed
        /// listings. The transport still verifies ancestry and published tags.
        public func offers(_ candidate: ShopCatalog, reviewed next: ShopRevision?) throws -> Bool {
            try validate()
            try GameGallery.check(candidate, at: next)
            if next == nil, candidate.moves != nil { throw ShopSourceError.history }
            if next != nil, next == reviewed,
                candidate.manifestDigest != digest || candidate.moves?.bytes != sourceHistory?.document
            {
                throw ShopSourceError.history
            }
            if let state = sourceHistory {
                let old = try state.validate(shop: shopID, records: history)
                guard candidate.moves?.preserves(old) == true else { throw ShopSourceError.history }
            }
            let same: Bool
            switch (reviewed, next) {
            case (nil, nil): same = local == candidate.root
            case (let old?, let new?): same = local == nil && old.accepts(new)
            default: same = false
            }
            guard same, candidate.id == shopID, candidate.updatePolicy == policy else {
                throw CartridgeError("Review the changed shop source, ID or update policy before switching.")
            }
            let resolver = PackageUpdateResolver(
                policy: policy, version: version, commit: reviewed?.revision.commit, digest: digest)
            return try resolver.offers(
                version: candidate.version, commit: next?.revision.commit,
                digest: candidate.manifestDigest, tag: next?.tag)
        }

        /// Old readers did not persist unpreviewed numeric identities. Only
        /// reopen a missing original snapshot if a declared path needs it.
        public func needsEarlierSnapshot(for candidate: ShopCatalog) -> Bool {
            guard let moves = candidate.moves else { return false }
            return history.values.contains { row in
                row.identity == nil && row.review == nil && row.id.map { moves.paths[$0] != nil } == true
            }
        }

        public func checkChangedPin(_ entry: ShopEntry, release: GitHubRelease, using client: GitHubClient)
            async throws
        {
            guard let prior = history[entry.sourceKey], let previous = prior.pin ?? prior.review?.revision.commit
            else { return }
            guard prior.identity?.matches(release) != false,
                prior.review?.accepts(release) != false, release.revision.commit == entry.commit,
                try await client.contains(commit: previous, on: release.revision)
            else {
                throw ShopSourceError.history
            }
            if let tag = prior.review?.tag {
                try await client.verifyTag(tag, source: release.revision.source)
            }
        }

        public func changedPins(in candidate: ShopCatalog) -> [ShopEntry] {
            candidate.entries.filter { entry in
                if let game = entry.packageID, let accepted = sourceHistory?.accepted[game],
                    accepted != entry.sourceKey, candidate.moves?.paths[game]?.last?.to.key == entry.sourceKey
                {
                    return false
                }
                return history[entry.sourceKey]?.requiresReview(of: entry.commit) == true
            }
        }

        /// A missing cache may be recovered without discarding source history
        /// or accepting a policy change, a different owner or a rollback.
        public func recovering(_ catalog: ShopCatalog, reviewed next: ShopRevision?) throws -> ShopSubscription {
            if next == reviewed && catalog.manifestDigest == digest {
                return try restoring(catalog, verified: next)
            }
            try validate()
            guard try offers(catalog, reviewed: next),
                changedPins(in: catalog).allSatisfy({ $0.release?.revision.commit == $0.commit })
            else { throw CartridgeError("Recheck the original shop, its version and its pinned packages.") }
            var result = try ShopSubscription(catalog, reviewed: next)
            try result.catalog.restore(history, prior: sourceHistory)
            result.visited = Set(visited.map(result.catalog.currentEntryID))
            return result
        }
    }

    public var record: Record {
        Record(
            reviewed: reviewed, local: reviewed == nil ? catalog.root : nil, shopID: catalog.id,
            name: catalog.name, version: catalog.version, policy: catalog.updatePolicy,
            digest: catalog.manifestDigest, visited: visited, history: catalog.history,
            sourceHistory: catalog.sourceHistory)
    }

    public init(_ catalog: ShopCatalog, reviewed: ShopRevision? = nil) throws {
        try GameGallery.check(catalog, at: reviewed)
        if reviewed == nil, catalog.moves != nil {
            throw CartridgeError("Review source moves through the original GitHub shop.")
        }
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

    public var hasArrivals: Bool { catalog.entries.contains { !visited.contains($0.id) } }
    public var arrivals: [ShopEntry] { catalog.entries.filter { !visited.contains($0.id) } }

    public mutating func markVisited() { visited = Set(catalog.entries.map(\.id)) }

    public mutating func attach(_ package: ShopPackage, release: GitHubRelease, to id: String) throws {
        try catalog.attach(package, release: release, to: id)
    }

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
        guard reviewed?.tag == recheckedTag else {
            throw CartridgeError("The previous shop release tag moved or could not be verified.")
        }
        guard try record.offers(candidate, reviewed: next) else { return false }
        catalog = try candidate.continuing(catalog)
        visited = Set(visited.map(catalog.currentEntryID))
        reviewed = next
        return true
    }
}
