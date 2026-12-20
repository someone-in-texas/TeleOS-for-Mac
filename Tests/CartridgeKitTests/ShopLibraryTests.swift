import Foundation
import Testing

@testable import CartridgeKit

private let firstCommit = String(repeating: "a", count: 40)
private let secondCommit = String(repeating: "b", count: 40)
private let pad = "<controller><repository>https://github.com/example/second</repository></controller>"

extension UpdateFixture {
    fileprivate var library: ShopLibrary {
        ShopLibrary(personal: personal, cache: root.appendingPathComponent("Cache"))
    }
    fileprivate var registry: URL { personal.appendingPathComponent("MyShops/Subscriptions/Catalogs.json") }

    fileprivate func listing(_ pin: String? = nil, extra: String = "", id: String = "example.demo") -> String {
        let commit = pin.map { "<commit>\($0)</commit>" } ?? ""
        return """
            <cartridge id="\(id)"><repository>\(source.url)</repository>\(commit)\(extra)</cartridge>
            """
    }

    fileprivate func shop(
        _ items: String, version: String = "1.0", name: String = "Arcade", id: String = "demo.arcade",
        policy: String = "version", at folder: URL? = nil
    ) throws -> ShopCatalog {
        let xml = """
            <shop format="1"><id>\(id)</id><name>\(name)</name><publisher>Studio</publisher>
            <version>\(version)</version><description>Games</description><updatePolicy>\(policy)</updatePolicy>
            <collection name="Featured">\(items)</collection></shop>
            """
        try write(xml, ShopCatalog.manifest, under: folder)
        return try ShopCatalog(at: folder ?? checkout)
    }

    fileprivate func revision(
        _ commit: String = firstCommit, owner: Int64 = 52, repo: Int64 = 209,
        slug: String = "example/first", branch: String = "main"
    ) throws -> ShopRevision {
        try ShopRevision(
            ownerID: owner, repositoryID: repo,
            revision: GitRevision(
                source: GitHubSource("https://github.com/" + slug), branch: branch, commit: commit))
    }

    fileprivate func package(_ commit: String, owner: Int64 = 52) throws -> GitHubRelease {
        try write(game(), "cartridge.xml", under: gameFolder)
        try write("Hello", "site/index.html", under: gameFolder)
        return try GitHubRelease(
            repositoryID: 209, ownerID: owner,
            revision: GitRevision(source: source, branch: "main", commit: commit),
            info: ReleaseInfo(kind: .game, data: Data(game().utf8)))
    }
}

struct ShopLibraryTests {
    @Test func savedOrderMetadataAndLocalRemovalAreIndependentOfTheCache() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        #expect(try f.library.registrations().isEmpty)
        #expect(!f.fm.fileExists(atPath: f.registry.path))
        let local = try ShopRegistration(ShopSubscription(f.shop(f.listing())))
        let remote = try ShopRegistration(ShopSubscription(f.shop(pad, at: f.root), reviewed: f.revision()))
        try f.library.save([remote, local])
        let saved = try f.library.registrations()
        #expect(saved.map(\.id) == [remote.id, local.id])
        let last = try #require(saved.last)
        #expect(last.record.local == local.record.local)
        #expect(last.record.reviewed == nil && last.checked == nil && last.etag == nil)
        #expect(last.record.name == "Arcade" && last.record.shopID == "demo.arcade")
        #expect(last.record.version == "1.0" && last.record.policy == .version)
        #expect(try last.reopen(in: f.library.cache).catalog.manifestDigest == local.record.digest)
        #expect(!f.fm.fileExists(atPath: f.library.cache.path))
        let folder = f.registry.deletingLastPathComponent()
        for (url, mode) in [(folder, 0o700), (f.registry, 0o600)] {
            let values = try f.fm.attributesOfItem(atPath: url.path)
            #expect(values[.posixPermissions] as? Int == mode)
        }
        try f.write("Progress", "Saves/game", under: f.personal)
        try f.write("Game", "index.html", under: f.gameFolder)
        try f.write("Pad", "MyControllers/Pad/Controller.xml", under: f.personal)
        try f.library.save([remote])
        #expect(try f.library.registrations().map(\.id) == [remote.id])
        #expect(try ShopCatalog(at: f.checkout).manifestDigest == local.record.digest)
        for (path, text) in [
            ("Saves/game", "Progress"), ("MyCartridges/Test Game/index.html", "Game"),
            ("MyControllers/Pad/Controller.xml", "Pad"),
        ] {
            #expect(try String(contentsOf: f.personal.appendingPathComponent(path), encoding: .utf8) == text)
        }
    }

    @Test func reopeningOfflinePreservesTheAcceptedValidatorAndPrunesOnlyItsSnapshot() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let objects = try ShopObjects(f)
        let fetched = try await objects.transport().fetch(source: f.source)
        let shop = try ShopSubscription(fetched.catalog, reviewed: fetched.revision)
        let checked = Date(timeIntervalSinceReferenceDate: 1_000.125)
        let validator = try #require(fetched.etag)
        try f.library.save([ShopRegistration(shop, checked: checked, etag: validator)])
        let saved = try #require(f.library.registrations().first)
        let json = try String(contentsOf: f.registry, encoding: .utf8)
        #expect(!json.contains("localManifest") && !json.contains("fixture"))
        #expect(saved.checked == checked && saved.etag == validator)
        #expect(saved.record.local == nil && saved.record.reviewed == fetched.revision)
        #expect(saved.id == fetched.revision.sourceKey)
        let offline = try saved.reopen(in: objects.cache)
        #expect(offline.catalog.entries.first?.packageID == "example.demo")
        #expect(offline.arrivals.isEmpty)
        let other = try await objects.transport(owner: 75).fetch(source: f.source)
        #expect(other.revision.validator(saved.etag) == nil)
        #expect(fetched.revision.validator(validator + "x") == nil)
        #expect(fetched.revision.validator(saved.etag) == "\"test-branch\"")
        let kept = try ShopRegistration(ShopSubscription(other.catalog, reviewed: other.revision))
        try f.library.save([kept])
        try ShopTransfer.prune(fetched.revision, in: objects.cache)
        #expect(throws: CartridgeError.self) { try saved.reopen(in: objects.cache) }
        let remaining = try #require(f.library.registrations().first)
        #expect(try remaining.reopen(in: objects.cache).reviewed == other.revision)
    }

    @Test func visitsSurviveARenameAndRecoveryRejectsAReplacedLocalSource() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var shop = try ShopSubscription(f.shop(f.listing()))
        let next = try f.shop(pad + f.listing(), version: "1.1", name: "New Arcade")
        #expect(try shop.refresh(next))
        try f.library.save([ShopRegistration(shop)])
        let saved = try #require(f.library.registrations().first)
        var reopened = try saved.reopen(in: f.library.cache)
        #expect(reopened.catalog.name == "New Arcade")
        #expect(reopened.arrivals.map(\.kind) == [.controller])
        reopened.markVisited()
        try f.library.save([ShopRegistration(reopened)])
        let seen = try #require(f.library.registrations().first)
        #expect(try seen.reopen(in: f.library.cache).arrivals.isEmpty)
        let newer = try f.shop(f.listing() + pad, version: "1.2")
        #expect(throws: CartridgeError.self) { try saved.record.restoring(newer) }
        #expect(try saved.reopen(in: f.library.cache).catalog.manifestDigest == next.manifestDigest)
        let recovered = try saved.record.recovering(newer, reviewed: nil)
        #expect(recovered.arrivals.map(\.kind) == [.controller])
        #expect(try seen.record.recovering(newer, reviewed: nil).arrivals.isEmpty)
        for changed in try [
            f.shop(pad, version: "1.0"), f.shop(pad, version: "1.1"),
            f.shop(pad, version: "1.2", id: "demo.other"), f.shop(pad, version: "1.2", policy: "commit"),
            f.shop(pad, version: "1.2", at: f.root),
        ] {
            #expect(throws: CartridgeError.self) { try seen.record.recovering(changed, reviewed: nil) }
        }
    }

    @Test func aSavedLocalManifestSurvivesEditsButCannotReplaceMissingPackageFiles() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        try f.write(f.game(), "Game/cartridge.xml")
        try f.write("Hello", "Game/site/index.html")
        let listing = "<cartridge id='example.demo'><folder>Game</folder></cartridge>"
        let shop = try ShopSubscription(f.shop(listing))
        try f.library.save([ShopRegistration(shop)])
        let saved = try #require(f.library.registrations().first)
        try f.write("<shop", ShopCatalog.manifest)
        let offline = try saved.reopen(in: f.library.cache)
        #expect(offline.catalog.manifestDigest == shop.catalog.manifestDigest)
        let item = try #require(offline.catalog.entries.first)
        #expect(item.package?.info.id == "example.demo")
        #expect(throws: CartridgeError.self) { try LocalShopInstall(catalog: offline.catalog, entry: item) }
        try f.fm.removeItem(at: f.checkout.appendingPathComponent("Game/cartridge.xml"))
        #expect(throws: (any Error).self) { try saved.reopen(in: f.library.cache) }

        let bytes = try Data(contentsOf: f.registry)
        var rows = try #require(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
        rows[0]["localManifest"] = Data("<shop/>".utf8).base64EncodedString()
        try JSONSerialization.data(withJSONObject: rows).write(to: f.registry)
        #expect(throws: CartridgeError.self) { try f.library.registrations() }
    }

    @Test func removingAListingDoesNotEraseItsReviewedIdentityOrPin() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var shop = try ShopSubscription(f.shop(f.listing(firstCommit)))
        try shop.resolve(f.package(firstCommit), at: f.gameFolder)
        #expect(try shop.refresh(f.shop(pad, version: "2")))
        shop.markVisited()
        try f.library.save([ShopRegistration(shop)])
        let record = try #require(f.library.registrations().first).record
        let returned = try f.shop(f.listing(secondCommit) + pad, version: "3")
        #expect(record.changedPins(in: returned).map(\.commit) == [secondCommit])
        #expect(throws: CartridgeError.self) { try record.recovering(returned, reviewed: nil) }
        let transfer = try returned.resolving(f.package(secondCommit, owner: 99), at: f.gameFolder)
        #expect(throws: CartridgeError.self) { try record.recovering(transfer, reviewed: nil) }
        let reviewed = try returned.resolving(f.package(secondCommit), at: f.gameFolder)
        let restored = try record.recovering(reviewed, reviewed: nil)
        #expect(restored.arrivals.map(\.packageID) == ["example.demo"])
        #expect(restored.record.changedPins(in: returned).isEmpty)
        let differentID = f.listing(firstCommit, id: "example.other")
        let differentSource = f.listing().replacingOccurrences(
            of: f.source.url, with: "https://github.com/example/fork")
        for item in [differentID, differentSource] {
            let invalid = try f.shop(item, version: "3")
            #expect(throws: CartridgeError.self) { try record.recovering(invalid, reviewed: nil) }
        }
    }

    @Test func pinRecommendationsRespectTheOriginalShopPackagePathAndAccessReview() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let path = "<subdirectory>Games/Test Game</subdirectory>"
        let original = try ShopSubscription(f.shop(f.listing(firstCommit, extra: path) + pad))
        let entry = try #require(original.catalog.entries.first)
        let pin = try #require(try original.pin(for: entry))
        #expect(pin.shopKey == original.record.id && pin.subdirectory == "Games/Test Game")
        #expect(try original.pin(for: original.catalog.entries[1]) == nil)
        let receipt = try InstallReceipt(f.package(firstCommit), pin: pin)
        let installed = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: receipt)
        #expect(try original.updatedPin(for: installed) == nil)

        let identity = "<identity owner='52' repository='209'/>"
        let item = f.listing(secondCommit, extra: path + identity)
        let next = try ShopSubscription(f.shop(item, version: "2"))
        try f.library.save([ShopRegistration(next)])
        let saved = try #require(f.library.registrations().first)
        let reopened = try saved.reopen(in: f.library.cache)
        #expect(throws: CartridgeError.self) { try reopened.pin(for: entry) }
        let update = try #require(try reopened.updatedPin(for: installed))
        #expect(update.commit == secondCommit && update.shopKey == pin.shopKey)
        #expect(update.subdirectory == pin.subdirectory)
        let gate = "<access type='account' url='https://store.example/account'/>"
        let gated = try ShopSubscription(f.shop(f.listing(secondCommit, extra: path + identity + gate)))
        #expect(try gated.updatedPin(for: installed) == nil)
        #expect(try gated.updatedPin(for: installed, afterAccessReview: true) == update)

        for catalog in try [
            f.shop(item, at: f.root), f.shop(f.listing(secondCommit)),
            f.shop(f.listing(secondCommit, extra: path, id: "example.other")),
            f.shop(item.replacingOccurrences(of: "'209'", with: "'210'")),
            f.shop(item.replacingOccurrences(of: f.source.url, with: "https://github.com/example/fork")),
        ] {
            let other = try ShopSubscription(catalog)
            #expect(try other.updatedPin(for: installed, afterAccessReview: true) == nil)
        }
    }

    @Test func subscriptionKeysFollowTheRepositoryAndBranchAcrossCommits() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let catalog = try f.shop(f.listing())
        let original = try ShopRegistration(ShopSubscription(catalog, reviewed: f.revision()))
        let later = try f.revision(secondCommit, slug: "Example/FIRST.git")
        let duplicate = try ShopRegistration(ShopSubscription(catalog, reviewed: later))
        #expect(duplicate.id == original.id)
        let newer = try f.shop(f.listing(), version: "2", name: "Renamed")
        let recovered = try original.record.recovering(newer, reviewed: later)
        #expect(recovered.record.id == original.id && recovered.record.name == "Renamed")
        for changed in try [
            f.revision(secondCommit, owner: 1), f.revision(secondCommit, repo: 2),
            f.revision(secondCommit, slug: "example/renamed"), f.revision(secondCommit, branch: "next"),
        ] {
            #expect(changed.sourceKey != original.id)
            #expect(throws: CartridgeError.self) { try original.record.recovering(newer, reviewed: changed) }
        }

        let entries = try (0...ShopLibrary.limit).map {
            try ShopRegistration(ShopSubscription(catalog, reviewed: f.revision(branch: "release/\($0)")))
        }
        let full = Array(entries.dropLast())
        try f.library.save(full)
        let bytes = try Data(contentsOf: f.registry)
        #expect(throws: CartridgeError.self) { try f.library.save(entries) }
        #expect(throws: CartridgeError.self) { try f.library.save([original, duplicate]) }
        let huge = ShopRegistration(recovered, etag: String(repeating: "a", count: 4097))
        #expect(throws: CartridgeError.self) { try f.library.save([huge]) }
        #expect(try Data(contentsOf: f.registry) == bytes)
        #expect(try f.library.registrations().map(\.id) == full.map(\.id))
    }

    @Test func malformedRegistrationsCannotBeRecoveredAsNewerRevisions() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let shop = try ShopSubscription(f.shop(f.listing()), reviewed: f.revision())
        let record = try JSONEncoder().encode(shop.record)
        let fields = try #require(JSONSerialization.jsonObject(with: record) as? [String: Any])
        let newer = try f.shop(f.listing(), version: "2")
        let next = try f.revision(secondCommit)
        try f.library.save([ShopRegistration(shop)])
        let sources = (0...128).map { "https://github.com/example/game\($0)" }
        let invalid: [String: Any] = [
            "local": "https://github.com/example/first", "digest": "x", "shopID": "example",
            "visited": sources.map { "game/" + $0 },
            "version": "next", "name": " ", "reviewed": NSNull(),
        ]
        for (field, value) in invalid {
            var changed = fields
            changed[field] = value
            if field == "visited" {
                changed["history"] = Dictionary(uniqueKeysWithValues: sources.map { ($0, ["kind": "game"]) })
            }
            let bytes = try JSONSerialization.data(withJSONObject: [["record": changed]])
            try bytes.write(to: f.registry)
            #expect(throws: (any Error).self, "Loaded bad \(field)") { try f.library.registrations() }
            #expect(try Data(contentsOf: f.registry) == bytes)
            #expect(throws: (any Error).self, "Recovered bad \(field)") {
                let stored = try JSONDecoder().decode([ShopRegistration].self, from: bytes)
                return try stored[0].record.recovering(newer, reviewed: next)
            }
        }
        try Data("[".utf8).write(to: f.registry)
        #expect(throws: (any Error).self) { try f.library.registrations() }
        let file = try FileHandle(forWritingTo: f.registry)
        try file.truncate(atOffset: 16 * 1_048_576 + 1)
        try file.close()
        #expect(throws: CartridgeError.self) { try f.library.registrations() }
    }

    @Test func exactRestorationRequiresTheOriginalNameHistoryAndPackageIdentity() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let listing = try f.shop(f.listing(firstCommit))
        var shop = try ShopSubscription(listing)
        try shop.resolve(f.package(firstCommit), at: f.gameFolder)
        let bytes = try JSONEncoder().encode(shop.record)
        let fields = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let key = try #require(listing.entries.first?.sourceKey)
        let history = try #require(fields["history"] as? [String: [String: Any]])
        let source = try #require(history[key])
        var receipt = try #require(source["review"] as? [String: Any])
        var revision = try #require(receipt["revision"] as? [String: Any])
        revision["source"] = "https://github.com/example/fork"
        receipt["revision"] = revision

        func reject(_ field: String, _ value: Any, sourceField: String = "") throws {
            var changed = fields
            changed[field] = value
            let data = try JSONSerialization.data(withJSONObject: changed)
            #expect(throws: (any Error).self, "Restored inconsistent \(field) \(sourceField)") {
                try JSONDecoder().decode(ShopSubscription.Record.self, from: data).restoring(listing)
            }
        }
        #expect(try shop.record.restoring(listing).catalog.entries.first?.release == nil)
        try reject("name", "Other Arcade")
        try reject("history", [String: Any]())
        let changes: [String: Any] = ["pin": secondCommit, "id": NSNull(), "review": receipt]
        for (field, value) in changes {
            var modified = source
            modified[field] = value
            try reject("history", [key: modified], sourceField: field)
        }
    }

    @Test func cacheNamespacesAndRegistryFilesRefuseRedirection() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let previews = try f.library.previews(for: "../Catalogs")
        let catalogs = try f.library.catalogs()
        #expect(previews.deletingLastPathComponent().lastPathComponent == "Previews")
        #expect(previews.lastPathComponent.count == 64 && previews != catalogs)
        #expect(try f.library.previews(for: "../Catalogs") == previews)
        #expect(try f.library.previews(for: "Catalogs") != previews)
        try f.fm.removeItem(at: previews)
        try f.fm.createSymbolicLink(at: previews, withDestinationURL: catalogs)
        #expect(throws: CartridgeError.self) { try f.library.previews(for: "../Catalogs") }
        try f.fm.removeItem(at: catalogs)
        try f.fm.createSymbolicLink(at: catalogs, withDestinationURL: f.gameFolder)
        #expect(throws: CartridgeError.self) { try f.library.catalogs() }

        try f.library.save([])
        let original = try Data(contentsOf: f.registry)
        let moved = f.root.appendingPathComponent("Other.json")
        try f.fm.moveItem(at: f.registry, to: moved)
        try f.fm.createSymbolicLink(at: f.registry, withDestinationURL: moved)
        #expect(throws: CartridgeError.self) { try f.library.registrations() }
        #expect(throws: CartridgeError.self) { try f.library.save([]) }
        #expect(try Data(contentsOf: moved) == original)
        try f.fm.removeItem(at: f.registry)
        let parent = f.registry.deletingLastPathComponent()
        try f.fm.removeItem(at: parent)
        try f.fm.createSymbolicLink(at: parent, withDestinationURL: f.gameFolder)
        #expect(throws: CartridgeError.self) { try f.library.save([]) }
        #expect(!f.fm.fileExists(atPath: f.gameFolder.appendingPathComponent("Catalogs.json").path))
    }

}
