import Foundation

/// A frozen, non-persistable request. Merely browsing a verified destination
/// never grants either kind of consent.
public struct ShopSourceOffer: Equatable, Sendable {
    public let shop: ShopRevision
    public let name: String
    public let version: String
    public let catalog: String
    public let declarations: String
    public let change: ShopSourceChange
    public let preview: GitHubRelease
    public let access: ShopAccess?
    public let trusted: Bool
    public let installed: InstalledPackage?
    let localManifest: URL?
    let anchors: [Int64: [ShopCatalog.SourceRecord]]
    public let replacing: Bool
    public let pin: ShopPin
    public let host: String
    public var allowsController: Bool { trusted && change.sameOwner && access == nil }

    public init(
        subscription: ShopSubscription, listing: String, trusted: Bool,
        installed: InstalledPackage?, replacing: Bool, runningVersion: String, localManifest: URL? = nil
    ) throws {
        let catalog = subscription.catalog
        try subscription.record.validate()
        guard let shop = subscription.reviewed,
            let digest = catalog.sourceMovesDigest,
            let entry = catalog.entries.first(where: { $0.id == listing }),
            let preview = entry.release, let id = entry.packageID, let commit = entry.commit,
            entry.package?.info == preview.info, entry.kind == .game, preview.info.kind == .game,
            preview.info.id == id, preview.revision.commit == commit,
            entry.identity?.matches(preview) == true,
            installed == nil || installed?.itemID == id && installed?.kind == .game
        else { throw ShopSourceError.stale }
        try preview.info.checkCompatibility(with: runningVersion)
        let pin = try ShopPin(shopKey: shop.sourceKey, commit: commit, subdirectory: entry.subdirectory)
        try pin.verify(preview)
        let change: ShopSourceChange
        if replacing {
            guard let installed, let move = catalog.installationChange(for: installed, entry: entry, shop: shop),
                let version = installed.version, let destination = preview.info.version,
                try PackageVersion(version) < PackageVersion(destination)
            else { throw ShopSourceError.ineligible }
            change = move
        } else {
            guard let move = catalog.pendingSource(for: entry) else { throw ShopSourceError.stale }
            change = move
        }
        guard change.to.source.matches(preview.revision.source), change.to.identity.matches(preview),
            change.to.subdirectory == pin.subdirectory, change.destinationPin == commit
        else { throw ShopSourceError.stale }
        self.shop = shop
        self.catalog = catalog.manifestDigest
        self.name = catalog.name
        version = catalog.version
        declarations = digest
        self.change = change
        self.preview = preview
        self.trusted = trusted
        access = entry.access
        self.installed = installed
        self.localManifest = localManifest
        var anchors: [Int64: [ShopCatalog.SourceRecord]] = [:]
        if let state = catalog.sourceHistory, let path = catalog.moves?.paths[id] {
            let endpoints = path.map(\.from) + path.suffix(1).map(\.to)
            for source in endpoints {
                let repository = source.identity.repository
                anchors[repository, default: []].append(contentsOf: state.observed?[source.key] ?? [])
                if let prior = state.retired[source.key] ?? state.skipped[source.key] {
                    anchors[repository, default: []].append(prior)
                }
            }
        }
        self.anchors = anchors
        self.replacing = replacing
        self.pin = pin
        self.host = runningVersion
    }

    /// Compare adjacent pins, including a skipped repository whose pin
    /// changed while the player postponed the move. An unrelated repository
    /// must never inherit another repository’s ancestry requirement.
    private func verifyHistory(on tip: GitRevision, repository: Int64, using client: GitHubClient) async throws {
        var newer = tip
        for earlier in anchors[repository, default: []].reversed() {
            guard let commit = earlier.pin,
                earlier.review == nil || earlier.review?.revision.branch == newer.branch,
                try await client.contains(commit: commit, on: newer)
            else { throw ShopSourceError.history }
            if let tag = earlier.review?.tag {
                try await client.verifyTag(tag, source: newer.source)
            }
            newer = try GitRevision(source: newer.source, branch: newer.branch, commit: commit)
        }
    }

    /// Check the retained pin independently. The previous repository may have
    /// a completely unrelated commit graph. Only compare within a repository.
    public func verify(using base: GitHubClient) async throws -> ShopSourceReview {
        let client = base.requiringPublicSources()
        let old = change.from
        let next = change.to
        let previous = try await client.pinnedPackage(
            source: old.source, commit: change.previousPin, kind: .game, subdirectory: old.subdirectory,
            requiringRelease: change.previousReview?.tag != nil)
        guard old.identity.matches(previous), previous.info.id == change.id,
            change.previousReview == nil || change.previousReview == InstallReceipt(previous)
        else { throw ShopSourceError.evidence }

        var route = [GitRevision]()
        var checked = Set([next.identity.repository])
        for step in change.steps.dropLast() {
            let intermediate = try await client.checkedBranch(step.to.source, branch: nil)
            guard intermediate.ownerID == step.to.identity.owner,
                intermediate.repositoryID == step.to.identity.repository
            else { throw ShopSourceError.history }
            if checked.insert(intermediate.repositoryID).inserted {
                try await verifyHistory(
                    on: intermediate.tip, repository: intermediate.repositoryID, using: client)
            }
            route.append(intermediate.tip)
        }

        let needsRelease = replacing && installed?.updatePolicy == .release
        let fresh = try await client.pinnedPackage(
            source: next.source, commit: pin.commit, kind: .game, subdirectory: next.subdirectory,
            requiringRelease: needsRelease)
        guard fresh.info == preview.info, fresh.revision == preview.revision,
            next.identity.matches(fresh), fresh.info.id == change.id,
            fresh.tag == preview.tag || (needsRelease && preview.tag == nil && fresh.tag != nil)
        else { throw ShopSourceError.stale }
        try fresh.info.checkCompatibility(with: host)
        if old.identity == next.identity, previous.revision.branch != fresh.revision.branch {
            throw ShopSourceError.history
        }
        try await verifyHistory(on: fresh.revision, repository: next.identity.repository, using: client)
        var files: ShopGameFiles?
        if replacing {
            guard let installed, let receipt = installed.receipt, let accepted = receipt.pin else {
                throw ShopSourceError.ineligible
            }
            let release: GitHubRelease
            if accepted.commit == change.previousPin {
                release = previous
            } else {
                release = try await client.pinnedPackage(
                    source: old.source, commit: accepted.commit, kind: .game, subdirectory: accepted.subdirectory,
                    requiringRelease: receipt.tag != nil)
                guard try await client.contains(commit: accepted.commit, on: previous.revision) else {
                    throw ShopSourceError.history
                }
            }
            guard release.info.id == change.id, release.revision.branch == previous.revision.branch,
                InstallReceipt(release, pin: accepted) == receipt
            else { throw ShopSourceError.evidence }
            files = try ShopGameFiles.match(
                installed, tree: await client.shopTree(release.revision))
        }
        // A listing decision must also expire if the installed package changes.
        // Keep local paths and fingerprints inside this one in-memory review.
        let manifest = localManifest ?? installed?.folder.appendingPathComponent(PackageKind.game.manifest)
        let local = try manifest.map { url in
            guard url.lastPathComponent == PackageKind.game.manifest,
                url.standardizedFileURL == url.resolvingSymlinksInPath()
            else { throw ShopSourceError.stale }
            return try ReleaseInfo.hash(
                ShopResources(root: url.deletingLastPathComponent())
                    .read(PackageKind.game.manifest, limit: 8 * 1_048_576))
        }
        if let installed, local != installed.digest { throw ShopSourceError.stale }
        if !replacing, let manifest {
            if let installed, installed.pin?.shopKey == shop.sourceKey {
                files = try ShopGameFiles.scan(installed.folder, checkout: installed.checkout != nil)
            } else {
                // Bind a separate copy to this review without assuming that
                // its checkout or enclosing project belongs to the shop.
                let game = try Cartridge(at: manifest)
                guard game.id == change.id else { throw ShopSourceError.stale }
                files = try ShopGameFiles.scan(game.site, checkout: true)
            }
        }
        try Task.checkCancellation()
        return ShopSourceReview(
            offer: self, previous: previous, intermediate: route, destination: fresh, local: local, files: files)
    }
}

extension ShopCatalog {
    public func installationChange(for installed: InstalledPackage, entry: ShopEntry, shop: ShopRevision)
        -> ShopSourceChange?
    {
        guard let receipt = installed.receipt, let original = receipt.pin,
            installed.kind == .game, entry.kind == .game, installed.itemID == entry.packageID,
            original.shopKey == shop.sourceKey, installed.revision == receipt.revision, !receipt.xmlOnly,
            receipt.digest == installed.digest, original.commit == receipt.revision.commit,
            sourceHistory?.accepted[installed.itemID] == entry.sourceKey
        else { return nil }
        let key = installed.source.url.lowercased() + (original.subdirectory.map { "/" + $0 } ?? "")
        guard let move = change(entry, from: key), move.from.identity.owner == receipt.ownerID,
            move.from.identity.repository == receipt.repositoryID,
            move.previousReview?.revision.branch == nil
                || move.previousReview?.revision.branch == receipt.revision.branch
        else { return nil }
        return move
    }
}

/// One review covers one purpose and one identical live recheck. Neither a
/// per-version controller grant nor a cached preview can produce a review.
public struct ShopSourceReview: Sendable, Equatable {
    public let offer: ShopSourceOffer
    public let previous: GitHubRelease
    public let intermediate: [GitRevision]
    public let destination: GitHubRelease
    let local: String?
    let files: ShopGameFiles?

    public var oldURL: URL { URL(string: offer.change.from.source.url)! }
    public var newURL: URL { URL(string: offer.change.to.source.url)! }
    public var commitURL: URL { newURL.appendingPathComponent("commit").appendingPathComponent(offer.pin.commit) }

    public func confirmed(
        against fresh: Self, controller: Bool, acknowledged: Bool
    ) throws -> ShopSourceApproval {
        guard self == fresh, controller ? offer.allowsController : acknowledged else {
            throw ShopSourceError.stale
        }
        return ShopSourceApproval(review: self, controller: controller)
    }
}

public struct ShopSourceApproval: Sendable {
    public let review: ShopSourceReview
    public let controller: Bool

    fileprivate init(review: ShopSourceReview, controller: Bool) {
        self.review = review
        self.controller = controller
    }

    func verifyInstallation(_ release: GitHubRelease, previous: InstalledPackage?, pin: ShopPin?) throws {
        let offer = review.offer
        guard offer.replacing, offer.installed == previous, let previous, let files = review.files,
            offer.pin == pin, review.destination == release, !controller || offer.allowsController,
            let version = previous.version, let next = release.info.version,
            try PackageVersion(version) < PackageVersion(next),
            try ShopGameFiles.read(previous) == files
        else { throw ShopSourceError.ineligible }
    }
}

extension ShopSubscription {
    /// Only change the player's listing decision. This never changes an
    /// installed package, receipt, access setting, update channel or save.
    public mutating func acceptSource(
        _ approval: ShopSourceApproval, trusted: Bool, installed: InstalledPackage?,
        runningVersion: String
    ) throws {
        let decision = approval.review.offer
        guard !decision.replacing, !approval.controller || decision.allowsController,
            try ShopSourceOffer(
                subscription: self, listing: decision.change.newEntryID, trusted: trusted,
                installed: installed, replacing: false, runningVersion: runningVersion,
                localManifest: decision.localManifest) == decision
        else { throw ShopSourceError.stale }
        var next = self
        next.catalog.sourceHistory?.accepted[decision.change.id] = decision.change.to.key
        for step in decision.change.steps {
            next.catalog.sourceHistory?.observed?.removeValue(forKey: step.to.key)
        }
        try next.record.validate()
        self = next
    }
}
