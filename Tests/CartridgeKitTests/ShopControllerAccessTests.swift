import Foundation
import Testing

@testable import CartridgeKit

struct ShopControllerAccessTests {
    private typealias Review = ShopControllerAccess.Review
    private let second = String(repeating: "2", count: 40)
    private let pad = Listing(kind: .controller, repository: "Pad", id: "studio.pad")

    /// In-memory catalog and manifest bytes model the results of an offline
    /// snapshot review. Never fetch a URL, install a package or save preferences.
    private struct Listing {
        var kind: PackageKind = .game
        var repository = "Flight"
        var id = "studio.flight"
        var ownerID: Int64 = 41
        var repositoryID: Int64 = 53
        var branch = "main"
        var pin: String? = String(repeating: "1", count: 40)
        var version = "1.0"
        var network = "offline"
        var tag: String?
        var details = ""
        var suffix = ""
        var declareID = true

        var address: String { "https://github.com/studio/" + repository }
        var xml: String {
            let element = kind == .game ? "cartridge" : "controller"
            let commit = pin.map { "<commit>\($0)</commit>" } ?? ""
            let identifier = declareID ? " id='\(id)'" : ""
            return "<\(element)\(identifier)><repository>\(address)</repository>\(commit)\(details)</\(element)>"
        }

        func package() throws -> (ShopPackage, GitHubRelease) {
            let policy = tag == nil ? "" : "<updatePolicy>release</updatePolicy>"
            let minimum = "<minimumTeleOSVersion>2.0</minimumTeleOSVersion>"
            let game = """
                <cartridge schema="1" id="\(id)"><title>Flight</title><version>\(version)</version>
                <runtime type="web" network="\(network)"/>\(minimum)\(policy)</cartridge>
                """
            let pad = """
                <controller schema="1" id="\(id)" name="Flight Pad" version="\(version)"
                  driver="gamecontroller" layout="standard"><match vendor="Flight"/>\(minimum)\(policy)</controller>
                """
            let bytes = Data(((kind == .game ? game : pad) + suffix).utf8)
            let preview = ShopResources.Preview(blobs: [kind.manifest: bytes], html: ["index.html"])
            let package = try ShopPackage(kind: kind, in: ShopResources(preview: preview))
            let revision = try GitRevision(
                source: GitHubSource(address), branch: branch, commit: pin ?? String(repeating: "1", count: 40))
            let release = try GitHubRelease(
                repositoryID: repositoryID, ownerID: ownerID, revision: revision, info: package.info,
                tag: tag.map { try PublishedTag(name: $0, commit: revision.commit) })
            return (package, release)
        }
    }

    private func source(
        name: String = "Arcade", owner: Int64 = 5, repository: Int64 = 7, branch: String = "main",
        commit: String = String(repeating: "a", count: 40)
    ) throws -> ShopRevision {
        let address = try GitHubSource("https://github.com/studio/" + name)
        return try ShopRevision(
            ownerID: owner, repositoryID: repository,
            revision: GitRevision(source: address, branch: branch, commit: commit))
    }

    private func shop(
        _ listings: [Listing] = [Listing()], at revision: ShopRevision? = nil, version: String = "1",
        attach: Bool = true
    ) throws -> ShopSubscription {
        let xml = """
            <shop format="1"><id>studio.arcade</id><name>Arcade</name><publisher>Studio</publisher>
            <description>Flight games</description><version>\(version)</version><updatePolicy>version</updatePolicy>
            <collection name="Picks">\(listings.map(\.xml).joined())</collection></shop>
            """
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let catalog = try ShopCatalog(at: folder, savedManifest: Data(xml.utf8))
        var shop = try ShopSubscription(catalog, reviewed: revision ?? source())
        if attach {
            for (item, entry) in zip(listings, catalog.entries) {
                let (package, release) = try item.package()
                try shop.attach(package, release: release, to: entry.id)
            }
        }
        return shop
    }

    private func review(_ shop: ShopSubscription, _ index: Int = 0, running: String = "2.0") throws -> Review {
        let item = shop.catalog.entries[index]
        let release = try #require(item.release)
        return try Review(subscription: shop, entry: item, release: release, runningVersion: running)
    }

    @Test func trustTracksTheSubscribedSourceAcrossVersions() throws {
        let initial = try shop()
        let revision = try source(commit: String(repeating: "b", count: 40))
        let newer = try shop(at: revision, version: "2")
        #expect(!initial.record.trustedByDefault)
        #expect(newer.record.trustKey == initial.record.trustKey)
        for other in try [source(name: "Fork"), source(owner: 6), source(repository: 8), source(branch: "other")] {
            let copy = try shop(at: other)
            #expect(copy.record.trustKey != initial.record.trustKey)
            #expect(!copy.record.trustedByDefault)
        }
        let local = try ShopSubscription(initial.catalog)
        #expect(!local.record.trustedByDefault && local.record.trustKey != initial.record.trustKey)
    }

    @Test func shopTrustOnlyOffersCompatibleGamesWithoutDeveloperGates() throws {
        func offer(_ shop: ShopSubscription, running: String = "2.1") -> ShopGameOffer? {
            ShopGameOffer(
                subscription: shop, listing: shop.catalog.entries[0].id, updating: nil, runningVersion: running)
        }
        let offline = try shop()
        let accepted = try #require(offer(offline))
        #expect(accepted.pin?.shopKey == offline.record.id && accepted.previous == nil)
        #expect(accepted.release == offline.catalog.entries[0].release)
        #expect(offer(offline, running: "1.9") == nil)
        #expect(try offer(shop(attach: false)) == nil)
        #expect(try offer(shop([pad])) == nil)
        let access = "<access type='purchase' url='https://example.com/game'/>"
        #expect(try offer(shop([Listing(details: access)])) == nil)
        let direct = try #require(offer(shop([Listing(pin: nil, network: "https")])))
        #expect(direct.info.allowsHTTPS && direct.pin == nil && direct.release != nil)
        let fresh = try #require(direct.release)
        #expect(throws: (any Error).self) { try accepted.verify(fresh, pin: accepted.pin) }
        #expect(throws: (any Error).self) { try direct.verify(fresh, pin: accepted.pin) }
    }

    @Test func optInAndPackageReviewAreSeparateAndRevocable() throws {
        let subscription = try shop([Listing(network: "https"), pad])
        let game = try review(subscription)
        let mapping = try review(subscription, 1)
        #expect(game.kind == .game && game.network && !game.receipt.xmlOnly)
        #expect(mapping.kind == .controller && !mapping.network && mapping.receipt.xmlOnly)
        #expect(game.receipt.pin?.shopKey == subscription.record.id)
        #expect(game.receipt.pin?.commit == game.receipt.revision.commit)
        var access = ShopControllerAccess()
        #expect(!access.enabled(for: GameGallery.seed))
        #expect(!access.enabled(for: game.shop) && !access.allows(game))
        #expect(throws: CartridgeError.self) { try access.approve(game) }
        access.enable(game.shop)
        #expect(access.enabled(for: game.shop) && !access.allows(game))
        try access.approve(game)
        #expect(access.allows(game) && !access.allows(mapping))
        try access.approve(mapping)
        access.revoke(game)
        #expect(!access.allows(game) && access.allows(mapping))
        access.revoke(game.shop)
        #expect(!access.allows(mapping) && !access.enabled(for: game.shop))
        #expect(throws: CartridgeError.self) { try access.approve(mapping) }
        access.forgetReviews(for: game.shop)
        #expect(!access.enabled(for: game.shop))
        access.enable(game.shop)
        #expect(!access.allows(mapping))
        try access.approve(mapping)
        access.enable(game.shop)
        #expect(!access.allows(mapping))
    }

    @Test func resolvedPackageIDPreservesApprovalAfterRestart() throws {
        let listing = Listing(declareID: false)
        let accepted = try shop([listing])
        let first = try review(accepted)
        var access = ShopControllerAccess()
        access.enable(first.shop)
        try access.approve(first)
        let raw = try shop([listing], attach: false)
        var reopened = try accepted.record.restoring(raw.catalog)
        let (package, release) = try listing.package()
        try reopened.attach(package, release: release, to: reopened.catalog.entries[0].id)
        #expect(accepted.catalog.entries[0].expectedID == nil)
        #expect(reopened.catalog.entries[0].expectedID == listing.id)
        #expect(try access.allows(review(reopened)))
    }

    @Test func shopIdentityIncludesOwnerRepositoryURLAndBranch() throws {
        let original = try review(shop())
        var access = ShopControllerAccess()
        access.enable(original.shop)
        try access.approve(original)
        for other in try [source(owner: 6), source(repository: 8), source(name: "Copy"), source(branch: "beta")] {
            let lookalike = try review(shop(at: other))
            #expect(original.item == lookalike.item && original.catalog == lookalike.catalog)
            #expect(!access.enabled(for: other) && !access.allows(lookalike))
            #expect(throws: CartridgeError.self) { try access.approve(lookalike) }
            access.enable(other)
            #expect(!access.allows(lookalike))
            try access.approve(lookalike)
            access.revoke(other)
            #expect(access.allows(original))
        }
    }

    @Test func refreshKeepsThePreferenceButNeedsFreshReview() throws {
        var current = try shop()
        let first = try review(current)
        var access = ShopControllerAccess()
        access.enable(first.shop)
        try access.approve(first)
        let next = try source(commit: second)
        #expect(!access.allows(try review(shop(at: next))))
        #expect(!access.allows(try review(shop(version: "2"))))
        let replacement = try shop(at: next, version: "2")
        #expect(try current.refresh(replacement.catalog, reviewed: next))
        let changed = try review(current)
        #expect(access.enabled(for: next) && !access.allows(changed))
        try access.approve(changed)
        #expect(access.allows(changed) && !access.allows(first))
        access.forgetReviews(for: next)
        #expect(access.enabled(for: next) && !access.allows(changed) && !access.allows(first))
    }

    @Test func changesToPackageIdentityPermissionsOrExactBytesInvalidateApproval() throws {
        let first = try review(shop())
        var access = ShopControllerAccess()
        access.enable(first.shop)
        try access.approve(first)
        for item in [
            Listing(repository: "Fork"), Listing(id: "studio.other"), Listing(ownerID: 42),
            Listing(repositoryID: 54), Listing(branch: "beta"), Listing(pin: second),
            Listing(version: "1.1"), Listing(network: "https"), Listing(suffix: "\n"),
            Listing(details: "<subdirectory>Games/Flight</subdirectory>"),
        ] {
            let altered = try review(shop([item]))
            #expect(!access.allows(altered))
        }
        #expect(access.allows(first))
        let stable = try review(shop([Listing(tag: "v1.0")]))
        let alternate = try review(shop([Listing(tag: "1.0")]))
        #expect(stable.receipt.revision == alternate.receipt.revision)
        #expect(stable.receipt.digest == alternate.receipt.digest)
        try access.approve(stable)
        #expect(access.allows(stable) && !access.allows(alternate) && !access.allows(first))
    }

    @Test func matchingPreviewKeysCannotHideStaleOrConflictingListings() throws {
        let current = try shop()
        let item = current.catalog.entries[0]
        let release = try #require(item.release)
        for other in [
            Listing(details: "<access type='account' url='https://studio.example/access'/>"),
            Listing(details: "<note>Changed terms</note>"), Listing(details: "<label>Different</label>"),
            Listing(ownerID: 42), Listing(repositoryID: 54), Listing(network: "https"),
        ] {
            let stale = try shop([other]).catalog.entries[0]
            #expect(stale.previewKey == item.previewKey)
            #expect(throws: CartridgeError.self) {
                try Review(subscription: current, entry: stale, release: release, runningVersion: "2")
            }
        }
        var conflicting = item
        conflicting.package = try Listing(network: "https").package().0
        #expect(throws: CartridgeError.self) {
            try Review(subscription: current, entry: conflicting, release: release, runningVersion: "2")
        }
        let unresolved = try shop(attach: false)
        #expect(throws: CartridgeError.self) {
            try Review(subscription: unresolved, entry: item, release: release, runningVersion: "2")
        }
        for other in [Listing(ownerID: 42), Listing(repository: "Fork"), Listing(pin: second), pad] {
            let conflicting = try other.package().1
            #expect(throws: CartridgeError.self) {
                try Review(subscription: current, entry: item, release: conflicting, runningVersion: "2")
            }
        }
    }

    @Test func approvalsRequireAReviewedShopAndAFreePinnedPackage() throws {
        let local = try ShopSubscription(shop().catalog)
        #expect(throws: CartridgeError.self) { try review(local) }
        let unpinned = try shop([Listing(pin: nil)])
        #expect(throws: CartridgeError.self) { try review(unpinned) }
        let legacy = try shop([Listing(version: "Summer")])
        #expect(throws: CartridgeError.self) { try review(legacy) }
        for type in ["purchase", "account", "age-check"] {
            let access = "<access type='\(type)' url='https://studio.example/access'/>"
            let restricted = try shop([Listing(details: access)])
            #expect(throws: CartridgeError.self) { try review(restricted) }
        }
        let identity = "<identity owner='41' repository='53'/>"
        let verified = try shop([Listing(details: identity)])
        _ = try review(verified)
        #expect(throws: CartridgeError.self) { try shop([Listing(ownerID: 42, details: identity)]) }
        #expect(throws: CartridgeError.self) { try shop([Listing(repositoryID: 54, details: identity)]) }
    }

    @Test func gamesAndMappingsRecheckCompatibilityEvenWithAnExistingGrant() throws {
        let current = try shop([Listing(), pad])
        var access = ShopControllerAccess()
        access.enable(try #require(current.reviewed))
        for i in current.catalog.entries.indices {
            let initial = try review(current, i, running: "2.1")
            try access.approve(initial)
            #expect(access.allows(try review(current, i, running: "2")))
            for version in ["1.99", "2.0.0-rc.1", "", "unknown"] {
                #expect(throws: CartridgeError.self) { try review(current, i, running: version) }
            }
        }
    }

    @Test func persistedPermissionsStoreOnlyFingerprintsAndRejectTransplantedApprovals() throws {
        let current = try shop([Listing(), pad])
        let game = try review(current)
        let mapping = try review(current, 1)
        var access = ShopControllerAccess()
        access.enable(game.shop)
        try access.approve(game)
        let data = try JSONEncoder().encode(access)
        let restored = try JSONDecoder().decode(ShopControllerAccess.self, from: data)
        let reopened = try shop([Listing(), pad])
        #expect(restored.allows(try review(reopened)))
        #expect(!restored.allows(try review(reopened, 1)))

        let saved = try JSONDecoder().decode([String: [String: [String: String]]].self, from: data)
        let key = game.shop.sourceKey
        let fingerprint = try #require(saved["permissions"]?[key]?[game.item])
        #expect(saved == ["permissions": [key: [game.item: fingerprint]]])
        for field in [key, game.item, fingerprint] {
            #expect(field.count == 64 && field.allSatisfy(\.isHexDigit))
        }
        let transplanted = ["permissions": [key: [mapping.item: fingerprint]]]
        let edited = try JSONDecoder().decode(ShopControllerAccess.self, from: JSONEncoder().encode(transplanted))
        #expect(!edited.allows(mapping) && !edited.allows(game))
        access.revoke(game.shop)
        let revoked = try JSONDecoder().decode(ShopControllerAccess.self, from: JSONEncoder().encode(access))
        #expect(!revoked.enabled(for: game.shop) && !revoked.allows(game))
    }
}
