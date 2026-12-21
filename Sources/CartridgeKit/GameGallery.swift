import Foundation

/// Identity belongs to TeleOS. A display name, XML ID, local clone, logo or
/// redirect can never confer the badge or any permission to install software.
public enum GameGallery {
    public static let address = "https://github.com/someone-in-texas/TeleOS-Game-Gallery"
    public static let folder = "Game Gallery"
    public static let seed: ShopRevision = {
        let source = try! GitHubSource(address)
        let commit = "8fc13f4f562d5efe2e1ae9e27205c29733e0fff3"
        let revision = try! GitRevision(source: source, branch: "main", commit: commit)
        return try! ShopRevision(ownerID: 225_304_264, repositoryID: 1_504_715_970, revision: revision)
    }()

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
        guard recognizes(revision), catalog.id == "org.teleos.game-gallery",
            catalog.updatePolicy == .version, catalog.publisher == "TeleOS",
            catalog.entries.allSatisfy({ item in
                guard case .repository = item.source else { return false }
                return item.commit != nil && item.identity != nil && item.expectedID != nil
                    && item.access == nil && item.kind != .system
            })
        else { throw CartridgeError("Check the Game Gallery source and its free, pinned listings.") }
    }

    /// Only the reviewed subset of the public commit ships in the app. Check
    /// the actual bytes before associating this directory with a Git revision.
    public static func bundled(in shops: URL) throws -> ShopSubscription {
        let catalog = try ShopCatalog(at: shops.appendingPathComponent(folder))
        guard catalog.manifestDigest == "d2bf3b8644411cae91eb0fe1abe5a0ab747e095c093adb5e01844bfbe0d026f8",
            let theme = catalog.theme, let logo = theme.logo, let backdrop = theme.background,
            let music = theme.music,
            ReleaseInfo.hash(logo) == "d2c0677fd6867a87bf7128c8b41b92875c9a6c649b0b4f62bf869419729fa6c5",
            ReleaseInfo.hash(backdrop) == "dcd789203d2241444bcd5ae2147f428bb020155f98367332ba2b5b781fcfc6cf",
            ReleaseInfo.hash(music) == "097aa735069be2329ee4b08e084085adedfea3e035ece4bac2f063d3d7af3c76"
        else { throw CartridgeError("Check the included Game Gallery catalog and theme.") }
        return try ShopSubscription(catalog, reviewed: seed)
    }
}
