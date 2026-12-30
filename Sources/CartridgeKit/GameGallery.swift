import Foundation

/// Identity belongs to TeleOS. A display name, XML ID, local clone, logo or
/// redirect can never confer the badge or any permission to install software.
public enum GameGallery {
    public static let address = "https://github.com/someone-in-texas/TeleOS-Game-Gallery"
    public static let folder = "Game Gallery"
    public static let seed: ShopRevision = {
        let source = try! GitHubSource(address)
        let commit = "d4f60d1031bfd92b2383f74b055f55595f4de880"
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

    /// Bundled registrations can lack an on-disk snapshot. Migrate only
    /// exact previous seeds. A newer subscription keeps its own source.
    public static func restore(_ record: ShopSubscription.Record, in shops: URL) throws -> ShopSubscription? {
        if record.reviewed == seed {
            return try record.restoring(bundled(in: shops).catalog)
        }
        guard let previous = record.reviewed, recognizes(previous) else { return nil }
        switch (record.version, previous.revision.commit, record.digest) {
        case ("1.0.0", "8fc13f4f562d5efe2e1ae9e27205c29733e0fff3",
            "d2bf3b8644411cae91eb0fe1abe5a0ab747e095c093adb5e01844bfbe0d026f8"),
            ("1.1.0", "68b0440d763733f66d3e31f004d6ea4168243fb9",
            "85b35475c021d7ad96bdcddb387c5af02f51aa1ac8dff93d5c31a6c077f58ef1"),
            ("1.2.0", "b787ae33de420c4ab0c47ee071278cb2bbbc7076",
            "b318853b366a370960ce736dd330f2c5038328df0bacd34b69f634efacecc857"),
            ("1.2.1", "4be6c5bd381f4e9cb8ebd6fca56d5306b7027330",
            "4d267e6694464052a7719f3bf71b7255686cd6e75290cc682ef496fb2d197608"),
            ("1.2.2", "1a9021fcd656c63bcdce39b9383766e200dcd0e9",
            "332a852eb11746e38283e3b41b862992fca617e25747386c969a12cda69862f6"):
            break
        default: return nil
        }
        return try record.recovering(bundled(in: shops).catalog, reviewed: seed)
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
        guard catalog.manifestDigest == "5bd557d70aa7d1b3fd20d6fa81d7f3e4b35ec460704f4835ad76161120dc08af",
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
