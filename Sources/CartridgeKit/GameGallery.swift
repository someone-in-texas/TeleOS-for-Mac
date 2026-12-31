import Foundation

/// Identity belongs to TeleOS. A display name, XML ID, local clone, logo or
/// redirect can never confer the badge or any permission to install software.
public enum GameGallery {
    public static let address = "https://github.com/someone-in-texas/TeleOS-Game-Gallery"
    public static let folder = "Game Gallery"
    public static let seed: ShopRevision = {
        let source = try! GitHubSource(address)
        let commit = "2407e531487d76bbfc8cee7fada546aef78aec62"
        let revision = try! GitRevision(source: source, branch: "main", commit: commit)
        return try! ShopRevision(ownerID: 225_304_264, repositoryID: 1_504_715_970, revision: revision)
    }()

    static let manifest = "9bf8d6e204a53cc65a162a78a1e76261a4ce8c80bde2e4aa84e3e0df67dd3677"
    static let declarations = "0878a11037a2d3399693a127687902bf0db49a28842c8de54316bba232d83bca"

    public static func recognizes(_ source: GitHubSource) -> Bool {
        seed.revision.source.matches(source)
    }

    public static func recognizes(_ revision: ShopRevision?) -> Bool {
        guard let revision, revision.tag == nil else { return false }
        return seed.accepts(revision)
    }

    /// Enforce the free catalog contract on every path including reopening
    /// a cached snapshot. Independent shops may have their own access flows.
    static func check(_ catalog: ShopCatalog, at revision: ShopRevision?) throws {
        guard let revision, recognizes(revision.revision.source) else { return }
        if revision == seed, catalog.manifestDigest != manifest || catalog.sourceMovesDigest != declarations {
            throw ShopSourceError.history
        }
        guard recognizes(revision), catalog.id == "org.teleos.game-gallery",
            catalog.updatePolicy == .version, catalog.publisher == "TeleOS",
            catalog.entries.allSatisfy({ item in
                guard case .repository = item.source else { return false }
                return item.commit != nil && item.identity != nil && item.expectedID != nil
                    && item.access == nil && item.kind != .system
            })
        else { throw CartridgeError("Check the Game Gallery source and its free, pinned listings.") }
    }

    /// Prior seed manifests are immutable public bytes. Use only the exact
    /// commit + digest + version the player already had. Restore the earlier
    /// listings before checking changed pins online. Never join an old record
    /// to the current catalog simply because its version number looks older.
    struct Archive: Decodable {
        struct Snapshot: Decodable {
            let version: String
            let commit: String
            let digest: String
            let xml: String
        }
        let format: Int
        let catalogs: [Snapshot]
    }

    static func archive(in shops: URL) throws -> [Archive.Snapshot] {
        let bytes = try ShopResources(root: shops).read("GalleryHistory.json", limit: 262_144)
        guard ReleaseInfo.hash(bytes) == "d923d9c3316486c58bf93dea604dda7204f109d72fddff19ec946124b64f80fa" else {
            throw ShopSourceError.evidence
        }
        let archive = try JSONDecoder().decode(Archive.self, from: bytes)
        guard archive.format == 1, archive.catalogs.allSatisfy({ ReleaseInfo.hash(Data($0.xml.utf8)) == $0.digest })
        else { throw ShopSourceError.evidence }
        return archive.catalogs
    }

    static func previous(_ item: Archive.Snapshot, in shops: URL) throws -> ShopCatalog {
        let root = try bundled(in: shops).catalog.root
        // Version 1.0 used a retired theme. Show its original listings without
        // music or a backdrop. All later snapshots use the same checked assets.
        return try ShopCatalog(at: root, savedManifest: Data(item.xml.utf8), omitTheme: item.version == "1.0.0")
    }

    public static func restore(_ record: ShopSubscription.Record, in shops: URL) throws -> ShopSubscription? {
        if record.reviewed == seed {
            return try record.restoring(bundled(in: shops).catalog, verified: seed)
        }
        guard let old = record.reviewed, recognizes(old),
            let item = try archive(in: shops).first(where: {
                $0.version == record.version && $0.commit == old.revision.commit && $0.digest == record.digest
            })
        else { return nil }
        return try record.restoring(previous(item, in: shops))
    }

    /// Only the reviewed subset of the public commit ships in the app. Check
    /// the actual bytes before associating this directory with a Git revision.
    public static func bundled(in shops: URL) throws -> ShopSubscription {
        let catalog = try ShopCatalog(at: shops.appendingPathComponent(folder))
        // Bind all local listing images, in manifest order, to the seed.
        let artwork = catalog.entries.flatMap { entry in
            [entry.presentation.artwork].compactMap { $0 } + entry.presentation.images
        }
        let media = ReleaseInfo.hash(Data(artwork.map(ReleaseInfo.hash).joined().utf8))
        let notice = try ShopResources(root: catalog.root).read("NOTICE", limit: 65_536)
        guard catalog.manifestDigest == manifest, catalog.sourceMovesDigest == declarations,
            ReleaseInfo.hash(notice) == "b2384bdae9e3b44d53575d725b5eb6e15cd55ed127a6da0900b211d1c85f91a4",
            media == "97ffd491434736637d8252b3c843313fa12e13a7212365b6b76edd459ccec800",
            let theme = catalog.theme, let logo = theme.logo, let backdrop = theme.background,
            let music = theme.music,
            ReleaseInfo.hash(logo) == "d2c0677fd6867a87bf7128c8b41b92875c9a6c649b0b4f62bf869419729fa6c5",
            ReleaseInfo.hash(backdrop) == "e30872f9070e03ce8d026ecdc11527fb50e6e41143ea67d19c3451432498433c",
            ReleaseInfo.hash(music) == "cc1c4df18745b9854dedf000b1c0d5fa68e4f4ad36813eba0bd1deb1941ea94d"
        else { throw CartridgeError("Check the included Game Gallery catalog and theme.") }
        return try ShopSubscription(catalog, reviewed: seed)
    }
}
