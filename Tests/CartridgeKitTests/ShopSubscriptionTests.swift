import Foundation
import Testing

@testable import CartridgeKit

struct ShopSubscriptionTests {
    private let one = String(repeating: "1", count: 40)
    private let two = String(repeating: "2", count: 40)

    private final class Folder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)

        init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false) }
        deinit { try? FileManager.default.removeItem(at: root) }

        func catalog(_ version: String, pin: String? = nil, id: String = "example.shop", policy: String = "version")
            throws -> ShopCatalog
        {
            let xml = """
                <shop format="1"><id>\(id)</id><name>Arcade</name><publisher>Example</publisher>
                <description>Test</description><version>\(version)</version><updatePolicy>\(policy)</updatePolicy>
                <collection name="Games"><cartridge><repository>https://github.com/example/game</repository>
                \(pin.map { "<commit>\($0)</commit>" } ?? "")</cartridge></collection></shop>
                """
            try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
            return try ShopCatalog(at: root)
        }
    }

    @Test func aVerifiedPinSurvivesRestartWithoutItsPreview() throws {
        let folder = try Folder()
        let library = ShopLibrary(personal: folder.root, cache: folder.root.appendingPathComponent("Cache"))
        var original = try ShopSubscription(folder.catalog("1"))
        let xml = """
            <cartridge schema="1" id="example.game"><title>Example</title><runtime type="web"/></cartridge>
            """
        let input = ShopResources.Preview(blobs: ["cartridge.xml": Data(xml.utf8)], html: ["index.html"])
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: input))
        let source = try GitHubSource("https://github.com/example/game")
        let release = try GitHubRelease(
            repositoryID: 4, ownerID: 8, revision: GitRevision(source: source, branch: "main", commit: one),
            info: package.info)
        try original.attach(package, release: release, to: original.catalog.entries[0].id)
        try library.save([ShopRegistration(original)])
        let saved = try #require(try library.registrations().first)
        var restored = try saved.reopen(in: library.cache)
        #expect(restored.catalog.entries[0].release == nil)
        #expect(restored.catalog.entries[0].expectedID == package.info.id)

        let samePin = try folder.catalog("2", pin: one)
        #expect(saved.record.changedPins(in: samePin).isEmpty)
        #expect(try restored.refresh(samePin))
        #expect(restored.catalog.entries[0].commit == one && restored.arrivals.isEmpty)
        let recovered = try saved.record.recovering(samePin, reviewed: nil)
        #expect(recovered.catalog.entries[0].commit == one)
        let id = restored.catalog.entries[0].id
        let transferred = GitHubRelease(
            repositoryID: 4, ownerID: 9, revision: release.revision, info: package.info)
        #expect(throws: CartridgeError.self) { try restored.attach(package, release: transferred, to: id) }
        #expect(restored.catalog.entries[0].package == nil)
        try restored.attach(package, release: release, to: id)
        #expect(restored.catalog.entries[0].release == release)

        let different = try folder.catalog("3", pin: two)
        #expect(restored.record.changedPins(in: different).count == 1)
        #expect(throws: CartridgeError.self) { try restored.refresh(different) }
        #expect(throws: CartridgeError.self) { try recovered.record.recovering(different, reviewed: nil) }
        #expect(restored.catalog.version == "2")
    }

    @Test func checkTheCatalogBeforeRequestingChangedPackages() throws {
        let folder = try Folder()
        let source = try GitHubSource("https://github.com/example/catalog")
        func revision(_ commit: String, owner: Int64 = 3, branch: String = "main") throws -> ShopRevision {
            try ShopRevision(
                ownerID: owner, repositoryID: 7,
                revision: GitRevision(source: source, branch: branch, commit: commit))
        }
        let old = try revision(one)
        let next = try revision(two)
        let initial = try folder.catalog("1.9", pin: one)
        var shop = try ShopSubscription(initial, reviewed: old)
        let record = shop.record
        #expect(try !record.offers(initial, reviewed: old))
        #expect(try record.recovering(initial, reviewed: old).reviewed == old)
        for version in ["1.8", "1.9.0", "1.9+build"] {
            let ignored = try folder.catalog(version, pin: two)
            #expect(record.changedPins(in: ignored).count == 1)
            #expect(try !record.offers(ignored, reviewed: next))
            #expect(try !shop.refresh(ignored, reviewed: next))
            #expect(throws: CartridgeError.self) { try record.recovering(ignored, reviewed: next) }
        }
        let newer = try folder.catalog("1.10", pin: two)
        #expect(try record.offers(newer, reviewed: next))
        #expect(throws: CartridgeError.self) { try shop.refresh(newer, reviewed: next) }
        for change in [nil, try revision(two, owner: 9), try revision(two, branch: "other")] {
            #expect(throws: CartridgeError.self) { try record.offers(newer, reviewed: change) }
        }
        let switched = try folder.catalog("2", pin: two, policy: "commit")
        let replaced = try folder.catalog("2", pin: two, id: "example.other")
        #expect(throws: CartridgeError.self) { try record.offers(switched, reviewed: next) }
        #expect(throws: CartridgeError.self) { try record.offers(replaced, reviewed: next) }
        #expect(shop.reviewed == old)
    }
}
