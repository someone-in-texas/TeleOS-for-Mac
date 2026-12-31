import Foundation

/// User choices are separate from any writable shop or evictable cache.
/// The reference is sufficient to recover a missing snapshot while retaining
/// pins and the identities that have already been verified.
public struct ShopRegistration: Identifiable, Codable, Sendable {
    public let record: ShopSubscription.Record
    public let checked: Date?
    public let etag: String?
    // A local author may be editing the XML on the next launch. Retain the
    // accepted text only. Artwork and packages must still pass the normal
    // checks at their original paths and installation rechecks the live XML.
    fileprivate let localManifest: Data?
    public var id: String { record.id }

    public init(_ shop: ShopSubscription, checked: Date? = nil, etag: String? = nil) {
        record = shop.record
        localManifest = shop.reviewed == nil ? shop.catalog.manifestBytes : nil
        self.checked = checked
        self.etag = etag
    }

    public func reopen(in cache: URL) throws -> ShopSubscription {
        if let revision = record.reviewed {
            return try record.restoring(ShopTransfer.cached(revision, in: cache), verified: revision)
        }
        guard let local = record.local else { throw CartridgeError("Select this shop again.") }
        do { return try record.restoring(ShopCatalog(at: local)) } catch {
            guard let localManifest, ReleaseInfo.hash(localManifest) == record.digest else { throw error }
            return try record.restoring(ShopCatalog(at: local, savedManifest: localManifest))
        }
    }
}

public struct ShopLibrary: Sendable {
    public let personal: URL
    public let cache: URL
    public static let limit = 24

    public init(personal: URL, cache: URL) {
        self.personal = personal.standardizedFileURL
        self.cache = cache.standardizedFileURL
    }

    private func directory(_ url: URL, create: Bool = true) throws -> URL {
        let fm = FileManager.default
        if create, !fm.fileExists(atPath: url.path) {
            // Create each directory only after checking its parent.
            if !fm.fileExists(atPath: url.deletingLastPathComponent().path) {
                _ = try directory(url.deletingLastPathComponent())
            }
            _ = try ShopResources(root: url.deletingLastPathComponent())
            do {
                try fm.createDirectory(
                    at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            } catch CocoaError.fileWriteFileExists {}
        }
        return try ShopResources(root: url).root
    }

    private var subscriptions: URL {
        personal.appendingPathComponent("MyShops/Subscriptions", isDirectory: true)
    }

    public func previews(for source: String) throws -> URL {
        let name = ReleaseInfo.hash(Data(source.utf8))
        return try directory(cache.appendingPathComponent("Previews/" + name, isDirectory: true))
    }

    public func catalogs() throws -> URL {
        try directory(cache.appendingPathComponent("Catalogs", isDirectory: true))
    }

    private static let filename = "Catalogs.json"
    private static let capacity = 16 * 1_048_576

    // An older decoder would ignore the player's accepted source and read
    // the active catalog as consent. Its array reader must fail closed.
    private struct Registry: Codable {
        let format: Int
        let shops: [ShopRegistration]
    }

    public func registrations() throws -> [ShopRegistration] {
        let file = subscriptions.appendingPathComponent(Self.filename)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let reader = try ShopResources(root: directory(subscriptions, create: false))
        let data = try reader.read(Self.filename, limit: Self.capacity)
        let decoder = JSONDecoder()
        let records: [ShopRegistration]
        if data.first(where: { ![9, 10, 13, 32].contains($0) }) == 0x5b {
            records = try decoder.decode([ShopRegistration].self, from: data)
            guard records.allSatisfy({ $0.record.sourceHistory == nil }) else { throw ShopSourceError.history }
        } else {
            let registry = try decoder.decode(Registry.self, from: data)
            guard registry.format == 2 else { throw ShopSourceError.history }
            records = registry.shops
        }
        try Self.validate(records)
        return records
    }

    private static func validate(_ records: [ShopRegistration]) throws {
        guard records.count <= limit, Set(records.map(\.id)).count == records.count
        else { throw CartridgeError("Check your shop subscriptions. Use up to \(limit) unique sources.") }
        for registration in records {
            try registration.record.validate()
            guard (registration.etag?.utf8.count ?? 0) <= 4096,
                registration.localManifest.map({
                    registration.record.local != nil && $0.count <= 262_144
                        && ReleaseInfo.hash($0) == registration.record.digest
                }) != false
            else { throw CartridgeError("Review the original shop source again.") }
        }
    }

    public func save(_ subscriptions: [ShopRegistration]) throws {
        try Self.validate(subscriptions)
        let root = try directory(self.subscriptions)
        let file = root.appendingPathComponent(Self.filename)
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try ShopResources(root: root).file(Self.filename)
        }
        let data: Data
        if subscriptions.contains(where: { $0.record.sourceHistory != nil }) {
            data = try JSONEncoder().encode(Registry(format: 2, shops: subscriptions))
        } else {
            data = try JSONEncoder().encode(subscriptions)
        }
        guard data.count <= Self.capacity else {
            throw CartridgeError("Your shop subscriptions are too large to save.")
        }
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// A recommendation for the exact package channel, never installation consent.
extension ShopSubscription {
    public func pin(for entry: ShopEntry) throws -> ShopPin? {
        guard catalog.pendingSource(for: entry) == nil else { throw ShopSourceError.pending }
        guard let commit = entry.commit else { return nil }
        guard catalog.entries.contains(where: { $0.previewKey == entry.previewKey }) else {
            throw CartridgeError("Review the listing in this shop again.")
        }
        return try ShopPin(shopKey: record.id, commit: commit, subdirectory: entry.subdirectory)
    }

    public func updatedPin(for installed: InstalledPackage, afterAccessReview: Bool = false) throws -> ShopPin? {
        guard let prior = installed.pin, prior.shopKey == record.id else { return nil }
        guard
            let entry = catalog.entries.first(where: { item in
                guard case .repository(let repo) = item.source else { return false }
                return repo.matches(installed.source) && item.kind == installed.kind
                    && item.packageID == installed.itemID && item.subdirectory == prior.subdirectory
            }), entry.access == nil || afterAccessReview, let next = try pin(for: entry), next != prior
        else { return nil }
        if let constraint = entry.identity {
            guard let receipt = installed.receipt, receipt.ownerID == constraint.owner,
                receipt.repositoryID == constraint.repository
            else { return nil }
        }
        return next
    }
}
