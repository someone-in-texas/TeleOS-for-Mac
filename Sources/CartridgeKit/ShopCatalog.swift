import Foundation

private func checking<T>(_ context: String, _ work: () throws -> T) throws -> T {
    do { return try work() } catch { throw CartridgeError("\(context) — \(error.localizedDescription)") }
}

/// A read-only snapshot. Parsing neither contacts repositories nor consults
/// the player's library. GitHub items remain unresolved until separately read.
public struct ShopCatalog: Identifiable, Sendable {
    public static let manifest = "TeleOS-Shop.xml"
    public static let format = "1"

    public struct Theme: Sendable {
        public let background: Data?
        public let logo: Data?
        public let music: Data?
        public let accentColor: String?
        public let textColor: String?

        fileprivate init(_ node: XMLElement, files: ShopResources) throws {
            try node.check([], children: ["background", "logo", "music", "accentColor", "textColor"])
            func color(_ name: String) throws -> String? {
                guard let raw = try node.shopText(name, limit: 7) else { return nil }
                guard raw.utf8.count == 7, raw.first == "#",
                    raw.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit })
                else { throw CartridgeError("Use #RRGGBB for <\(name)>.") }
                return raw
            }
            background = try checking("Background") {
                try node.shopText("background", limit: 1024, trim: false).map(files.image)
            }
            logo = try checking("Logo") { try node.shopText("logo", limit: 1024, trim: false).map(files.image) }
            music = try checking("Music") { try node.shopText("music", limit: 1024, trim: false).map(files.music) }
            accentColor = try color("accentColor")
            textColor = try color("textColor")
        }
    }

    public struct Collection: Sendable {
        public let name: String
        /// Keys into this snapshot's entries in the author's display order.
        public let members: [String]
    }

    public let root: URL
    public let id: String
    public let name: String
    public let publisher: String
    public let summary: String
    public let version: String
    public let updatePolicy: UpdatePolicy
    public let theme: Theme?
    public let collections: [Collection]
    public private(set) var entries: [ShopEntry]
    let manifestBytes: Data
    public let manifestDigest: String
    /// Shop-wide membership ignores sorting, repeat placements and changing pins.
    public let collectionRevision: String
    private var budget: ShopResources.Budget
    /// Keep identity evidence across removal and reappearance. Retaining an
    /// old package here would also retain all its images outside the budget.
    struct SourceRecord: Codable, Sendable, Equatable {
        let kind: PackageKind
        let id: String?
        let pin: String?
        let review: InstallReceipt?
        let identity: ShopIdentity?

        /// A reviewed commit stays verified when the preview is evicted.
        func requiresReview(of next: String?) -> Bool {
            guard let next else { return false }
            return next != pin && next != review?.revision.commit
        }
    }
    var history: [String: SourceRecord] = [:]
    let moves: ShopSourceMoves?
    var sourceHistory: ShopSourceHistory?

    public init(at selection: URL) throws {
        try self.init(at: selection, savedManifest: nil)
    }

    init(at selection: URL, savedManifest: Data?, savedMoves: Data? = nil, omitTheme: Bool = false) throws {
        let folder =
            selection.lastPathComponent == Self.manifest ? selection.deletingLastPathComponent() : selection
        let files = try ShopResources(root: folder)
        root = files.root
        let bytes = try savedManifest ?? files.read(Self.manifest, limit: 262_144)
        guard (1...262_144).contains(bytes.count) else {
            throw CartridgeError("Use a nonempty shop manifest up to 256 KiB.")
        }
        manifestBytes = bytes
        try ShopXML.check(bytes)
        let document = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
        guard let shop = document.rootElement(), shop.name == "shop",
            shop.attribute(forName: "format")?.stringValue == Self.format
        else { throw CartridgeError("Unsupported shop format. Use <shop format=\"1\">.") }
        try shop.check(
            ["format"],
            children: [
                "id", "name", "publisher", "description", "version", "updatePolicy", "theme", "collection",
            ])
        id = try shop.requiredShopText("id", limit: 120)
        guard id.contains("."), Cartridge.validIdentifier(id) else {
            throw CartridgeError("Use a stable lowercase shop ID such as studio.arcade.")
        }
        name = try shop.requiredShopText("name", limit: 80)
        publisher = try shop.requiredShopText("publisher", limit: 100)
        summary = try shop.requiredShopText("description", limit: 480)
        version = try shop.requiredShopText("version", limit: 32)
        _ = try PackageVersion(version)
        updatePolicy = try shop.shopText("updatePolicy", limit: 16).map(UpdatePolicy.init(declaration:)) ?? .version
        theme = try omitTheme ? nil : shop.single("theme").map { try Theme($0, files: files) }
        manifestDigest = ReleaseInfo.hash(bytes)

        let groups = shop.elements(forName: "collection")
        guard groups.count <= 32 else { throw CartridgeError("Use up to 32 collections.") }
        var names = Set<String>()
        var items: [ShopEntry] = []
        var indices: [String: Int] = [:]
        var shelves: [Collection] = []
        var count = 0
        for group in groups {
            try group.check(["name"], children: ["cartridge", "controller"])
            let label = try ShopXML.display(group.field("name", limit: 80), field: "collection name", limit: 80)
            guard names.insert(label.lowercased()).inserted else {
                throw CartridgeError("Give collections distinct names.")
            }
            var members: [String] = []
            for node in (group.children ?? []).compactMap({ $0 as? XMLElement }) {
                count += 1
                guard count <= 512 else { throw CartridgeError("Use at most 512 listing references.") }
                let item = try checking(label) { try ShopEntry(node) }
                let key = item.sourceKey
                if let index = indices[key] {
                    try checking(label) { try items[index].merge(item) }
                } else {
                    guard items.count < 128 else { throw CartridgeError("Use at most 128 package sources.") }
                    indices[key] = items.count
                    items.append(item)
                }
                if !members.contains(item.id) { members.append(item.id) }
            }
            guard !members.isEmpty else { throw CartridgeError("Add a cartridge or controller to \(label).") }
            shelves.append(Collection(name: label, members: members))
        }
        for index in items.indices {
            let key = items[index].label ?? items[index].id
            try checking(key) { try items[index].presentation.read(in: files) }
            guard case .folder(let path) = items[index].source else { continue }
            try checking(path) {
                let location = try files.file(path, directory: true)
                let local = try ShopResources(root: location, budget: files.budget)
                try items[index].load(local)
                files.budget = local.budget
            }
        }
        entries = items
        if savedManifest == nil {
            moves = try ShopSourceMoves.read(files, shop: id, entries: items)
        } else if let savedMoves {
            // Restore only the declarations accompanying this exact archived catalog.
            moves = try ShopSourceMoves(savedMoves, shop: id, entries: items)
        } else {
            moves = nil
        }
        collections = shelves
        budget = files.budget
        collectionRevision = ReleaseInfo.hash(Data(items.map(\.id).sorted().joined(separator: "\n").utf8))
        try reconcileSources([:], prior: nil)
        try rememberIdentities()
    }

    private mutating func rememberIdentities() throws {
        var sources: [String: String] = [:]
        for (source, record) in history {
            if let id = record.id { sources[id] = source }
        }
        for item in entries {
            let key = item.sourceKey
            let old = history[key]
            if let expected = item.expectedID, let loaded = item.package?.info.id, expected != loaded {
                throw CartridgeError("The expected package ID differs from \(item.kind.manifest).")
            }
            if let old {
                guard old.kind == item.kind, item.packageID == nil || old.id == nil || item.packageID == old.id
                else { throw CartridgeError("A package kind or ID changed. Review this shop again.") }
            }
            if let id = item.packageID {
                if let target = moves?.paths[id]?.last?.to {
                    guard item.kind == .game, item.expectedID == id, item.commit != nil,
                        item.identity == target.identity, key.utf8.elementsEqual(target.key.utf8)
                    else { throw ShopSourceError.history }
                }
                if let prior = sources[id], prior != key {
                    throw CartridgeError("Conflicting package ID \(id) across different sources.")
                }
                sources[id] = key
            }
            var review = old?.review
            if let prior = old?.identity, let current = item.identity, prior != current {
                throw CartridgeError("The catalog now specifies a different GitHub owner or repository.")
            }
            let binding = item.identity ?? old?.identity
            if let identity = binding, let review,
                identity.owner != review.ownerID || identity.repository != review.repositoryID
            {
                throw CartridgeError("The catalog now specifies a different GitHub owner or repository.")
            }
            if let next = item.release {
                guard binding?.matches(next) != false else {
                    throw CartridgeError("The package’s GitHub identity differs from the curator’s record.")
                }
                if let previous = review {
                    guard previous.accepts(next),
                        previous.tag == nil || previous.tag?.name != next.tag?.name || previous.tag == next.tag,
                        previous.revision.commit != next.revision.commit
                            || (previous.digest == next.info.digest && previous.tag == next.tag)
                    else { throw CartridgeError("The package source or tag changed. Review this shop again.") }
                }
                review = InstallReceipt(next)
            }
            history[key] = SourceRecord(
                kind: item.kind, id: item.packageID ?? old?.id, pin: item.commit, review: review, identity: binding)
        }
        guard history.count <= 4096 else {
            throw CartridgeError("This shop has exceeded 4,096 historical sources. Review the catalog again.")
        }
    }

    /// Merge into a temporary snapshot. Keep verified packages when a catalog
    /// changes its layout, without silently accepting a new kind, ID or owner.
    func continuing(_ prior: ShopCatalog) throws -> ShopCatalog {
        let old = Dictionary(uniqueKeysWithValues: prior.entries.map { ($0.sourceKey, $0) })
        var result = self
        try result.reconcileSources(prior.history, prior: prior.sourceHistory)
        for (index, item) in entries.enumerated() {
            let key = item.sourceKey
            guard let known = prior.history[key] else { continue }
            if item.expectedID == nil { result.entries[index].expectedID = known.id }
            guard item.release == nil else { continue }
            if result.pendingSource(for: item) != nil, known.pin != item.commit { continue }
            if known.requiresReview(of: item.commit) {
                throw CartridgeError("Validate the newly pinned package before refreshing this shop.")
            }
            guard let previous = old[key], previous.previewFields == item.previewFields,
                let approved = previous.release, let package = previous.package
            else { continue }
            // Updated shop artwork takes priority over optional previews.
            // Keep identity history even when the old images no longer fit.
            var remaining = result.budget
            do { try remaining.charge(package.cost) } catch { continue }
            result.budget = remaining
            result.entries[index].package = package
            result.entries[index].release = approved
        }
        try result.rememberIdentities()
        return result
    }

    /// Keep identity history separately from evictable media. A cached
    /// catalog must agree with the records accepted before the last quit.
    mutating func restore(_ records: [String: SourceRecord], prior: ShopSourceHistory? = nil) throws {
        try reconcileSources(records, prior: prior)
        for index in entries.indices where entries[index].expectedID == nil {
            entries[index].expectedID = records[entries[index].sourceKey]?.id
        }
        try rememberIdentities()
    }

    /// Browsing resolves just the visible entries. Reconcile under the same
    /// identity, pin and media budget checks used by full-tree validation.
    public mutating func attach(_ package: ShopPackage, release: GitHubRelease, to id: String) throws {
        guard let i = entries.firstIndex(where: { $0.id == id }),
            case .repository(let repo) = entries[i].source,
            repo.matches(release.revision.source), release.repositoryID > 0, release.ownerID > 0,
            release.revision.commit.contains(where: { $0 != "0" }),
            release.info == package.info, release.info.kind == entries[i].kind,
            entries[i].identity?.matches(release) != false,
            entries[i].packageID == nil || entries[i].packageID == release.info.id,
            entries[i].commit == nil || entries[i].commit == release.revision.commit,
            (release.info.updatePolicy == .release) == (release.tag != nil),
            release.tag == nil
                || (release.tag?.commit == release.revision.commit
                    && release.tag?.matches(version: release.info.version) == true)
        else { throw CartridgeError("This package does not match the listing.") }
        var next = self
        if let before = entries[i].package?.cost {
            next.budget.media += before.media
            next.budget.manifests += before.manifests
            next.budget.pixels += before.pixels
        }
        try next.budget.charge(package.cost)
        next.entries[i].package = package
        next.entries[i].release = release
        try next.rememberIdentities()
        self = next
    }

    /// Supply a staged tree and the exact revision already verified by the
    /// GitHub reviewer. The package's optional upstream cannot change this source.
    public func resolving(_ release: GitHubRelease, at folder: URL) throws -> ShopCatalog {
        guard release.ownerID > 0, release.repositoryID > 0, !release.revision.commit.allSatisfy({ $0 == "0" }),
            (release.info.updatePolicy == .release) == (release.tag != nil),
            release.tag == nil
                || (release.tag?.commit == release.revision.commit
                    && release.tag?.matches(version: release.info.version) == true),
            let index = entries.firstIndex(where: {
                guard case .repository(let repo) = $0.source else { return false }
                return $0.subdirectory == nil && repo.matches(release.revision.source)
            }),
            entries[index].kind == release.info.kind,
            entries[index].commit == nil || entries[index].commit == release.revision.commit
        else { throw CartridgeError("The reviewed repository, kind or commit differs from the shop listing.") }
        if let prior = entries[index].release {
            try release.verify(prior)
            return self
        }
        var result = self
        let files = try ShopResources(root: folder, budget: budget)
        try result.entries[index].load(files, reviewed: release)
        try result.rememberIdentities()
        result.budget = files.budget
        return result
    }
}
