import Foundation
import Testing

@testable import CartridgeKit

private let one = String(repeating: "1", count: 40)
private let two = String(repeating: "2", count: 40)
private let upstream = "https://github.com/example/first"
private let identity = "<identity owner='52' repository='209'/>"
private let localGame = "<cartridge><folder>Play</folder></cartridge>"
private let gameXML = """
    <cartridge schema="1" id="example.demo"><title>Play</title><version>1</version><runtime type="web"/></cartridge>
    """

private final class WishlistFolder {
    let root: URL

    init() throws {
        let temp = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        root = URL(fileURLWithPath: temp, isDirectory: true).appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func shop(_ name: String, _ items: String, remote: Bool = true) throws -> ShopSubscription {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        let package = folder.appendingPathComponent("Play", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(gameXML.utf8).write(to: package.appendingPathComponent("cartridge.xml"))
        try Data("Play".utf8).write(to: package.appendingPathComponent("index.html"))
        let shelf = items.isEmpty ? "" : "<collection name='Picks'>\(items)</collection>"
        let xml = """
            <shop format="1"><id>demo.arcade</id><name>Arcade</name><publisher>Studio</publisher>
            <description>Play</description><version>1</version>\(shelf)</shop>
            """
        try Data(xml.utf8).write(to: folder.appendingPathComponent(ShopCatalog.manifest))
        let catalog = try ShopCatalog(at: folder)
        guard remote else { return try ShopSubscription(catalog) }
        let source = try GitHubSource("https://github.com/example/" + name)
        let revision = try GitRevision(source: source, branch: "main", commit: one)
        return try ShopSubscription(
            catalog, reviewed: ShopRevision(ownerID: 52, repositoryID: 311, revision: revision))
    }
}

struct ShopWishlistTests {
    private func game(
        _ extra: String = "", url: String = upstream, id: String? = "example.demo",
        pin: String = one, binding: String = identity
    ) -> String {
        let attribute = id.map { " id='\($0)'" } ?? ""
        return """
            <cartridge\(attribute)><repository>\(url)</repository><commit>\(pin)</commit>\(binding)\(extra)</cartridge>
            """
    }

    @Test func equivalentListingsUseOneBookmarkAcrossPinsShopsAndOfflineRestarts() throws {
        let f = try WishlistFolder()
        let first = try f.shop("store", game("<label>Play</label>"))
        let other = try f.shop(
            "another", game("<label>New name</label>", url: "https://GitHub.com/EXAMPLE/First.git/", pin: two))
        let original = first.catalog.entries[0]
        let changed = other.catalog.entries[0]
        var list = ShopWishlist()
        try list.toggle(original, in: first, title: "Play")
        let item = try #require(list.items.first)
        #expect(item.title == "Play" && item.kind == .game && item.shopKey == first.record.id)
        #expect(list.contains(changed, in: other))
        #expect(list.match(item, in: other)?.commit == two)
        #expect(list.matches(in: first)[item.id]?.commit == one)
        let restored = try JSONDecoder().decode(ShopWishlist.self, from: JSONEncoder().encode(list))
        #expect(restored == list && restored.contains(changed, in: other))
        #expect(throws: CartridgeError.self) { try list.toggle(original, in: other, title: "Stale") }
        #expect(list == restored)
        try list.toggle(changed, in: other, title: "New name")
        #expect(list.items.isEmpty)
        try list.toggle(changed, in: other, title: "New name")
        #expect(list.items.first?.id == item.id && list.items.first?.shopKey == other.record.id)
    }

    @Test func rejectedIdentityChangesCannotRemoveTheOriginalOrCreateDuplicates() throws {
        let f = try WishlistFolder()
        let first = try f.shop("store", game())
        var list = ShopWishlist()
        try list.toggle(first.catalog.entries[0], in: first, title: "Play")
        let saved = list
        let item = try #require(list.items.first)
        for xml in [
            game(id: "example.other"), game(id: nil), game(binding: ""),
            game(binding: "<identity owner='9' repository='209'/>"),
            game(binding: "<identity owner='52' repository='88'/>"),
        ] {
            let other = try f.shop("other", xml)
            let entry = other.catalog.entries[0]
            #expect(!list.contains(entry, in: other))
            #expect(list.match(item, in: other) == nil && list.matches(in: other).isEmpty)
            #expect(throws: CartridgeError.self) { try list.toggle(entry, in: other, title: "Other") }
            #expect(list == saved)
        }
        let removed = try f.shop("store", "")
        #expect(list.match(item, in: removed) == nil)
        #expect(list.items.first?.title == "Play")
        list.remove(item.id)
        list.remove(item.id)
        #expect(list.items.isEmpty)
    }

    @Test func aDifferentShopCannotClaimAnUnresolvedBookmarkWithNewIdentityDetails() throws {
        let f = try WishlistFolder()
        let bare = game(id: nil, binding: "")
        let original = try f.shop("store", bare)
        let duplicate = try f.shop("other", bare)
        var list = ShopWishlist()
        try list.toggle(original.catalog.entries[0], in: original, title: "Play")
        #expect(list.contains(duplicate.catalog.entries[0], in: duplicate))
        let resolved = try f.shop("store", game())
        #expect(list.contains(resolved.catalog.entries[0], in: resolved))
        let different = try f.shop("other", game())
        #expect(!list.contains(different.catalog.entries[0], in: different))
        #expect(throws: CartridgeError.self) {
            try list.toggle(different.catalog.entries[0], in: different, title: "Demo")
        }
        #expect(list.items.count == 1)
    }

    @Test func packageKindsForksAndSubdirectoriesAreSeparateAndStayInOrder() throws {
        let f = try WishlistFolder()
        let pad = """
            <controller id="example.pad"><repository>\(upstream)</repository>\(identity)<commit>\(one)</commit></controller>
            """
        let rows = [
            game(), game(url: "https://github.com/example/fork"), game("<subdirectory>Games/Play</subdirectory>"),
            game("<subdirectory>Games/play</subdirectory>"), pad,
        ]
        var list = ShopWishlist()
        for (index, row) in rows.enumerated() {
            let shop = try f.shop("catalog\(index)", row)
            let entry = shop.catalog.entries[0]
            #expect(!list.contains(entry, in: shop))
            try list.toggle(entry, in: shop, title: "Choice \(index)")
        }
        #expect(Set(list.items.map(\.id)).count == 5)
        list.remove(list.items[2].id)
        #expect(list.items.map(\.title) == ["Choice 0", "Choice 1", "Choice 3", "Choice 4"])
        #expect(list.items.last?.kind == .controller)
    }

    @Test func folderBookmarksRemainScopedToTheOriginalShopAndRevealNoPaths() throws {
        let f = try WishlistFolder()
        let local = try f.shop("Private", localGame, remote: false)
        let duplicate = try f.shop("Another", localGame, remote: false)
        let remoteCopy = try f.shop("catalog-copy", localGame)
        var list = ShopWishlist()
        try list.toggle(local.catalog.entries[0], in: local, title: "Puzzle")
        let saved = try #require(list.items.first)
        #expect(list.match(saved, in: local)?.packageID == "example.demo")
        for other in [duplicate, remoteCopy] {
            #expect(list.match(saved, in: other) == nil)
            try list.toggle(other.catalog.entries[0], in: other, title: "Puzzle")
        }
        let data = try JSONEncoder().encode(list)
        let text = String(decoding: data, as: UTF8.self)
        for value in ["Private", "Another", "Play", "example.demo", f.root.lastPathComponent] {
            #expect(!text.contains(value))
        }
        #expect(try JSONDecoder().decode(ShopWishlist.self, from: data).items.count == 3)
    }

    @Test func previouslyResolvedOwnerStillMattersAfterPreviewEviction() throws {
        let f = try WishlistFolder()
        let bare = game(id: nil, binding: "")
        var live = try f.shop("store", bare)
        let catalog = live.catalog
        let preview = ShopResources.Preview(blobs: ["cartridge.xml": Data(gameXML.utf8)], html: ["index.html"])
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: preview))
        let release = try GitHubRelease(
            repositoryID: 209, ownerID: 52,
            revision: GitRevision(source: GitHubSource(upstream), branch: "main", commit: one),
            info: package.info)
        try live.attach(package, release: release, to: catalog.entries[0].id)
        var list = ShopWishlist()
        try list.toggle(live.catalog.entries[0], in: live, title: "Play")
        let restored = try live.record.restoring(catalog)
        #expect(restored.catalog.entries[0].release == nil)
        #expect(list.contains(restored.catalog.entries[0], in: restored))
        let valid = try f.shop("other", game())
        let replaced = try f.shop("other", game(binding: "<identity owner='1' repository='209'/>"))
        #expect(list.contains(valid.catalog.entries[0], in: valid))
        #expect(!list.contains(replaced.catalog.entries[0], in: replaced))
    }

    @Test func savingAPrivateListingKeepsOnlyItsCaptionKindAndOpaqueKeys() throws {
        let f = try WishlistFolder()
        let extra = """
            <subdirectory>Games/Secret</subdirectory><note>Private note</note>
            <access type="account" url="https://store.example/private"/>
            <preview src="images/banner.png" caption="Screenshot"/>
            """
        let source = try f.shop("secret-store", game(extra))
        let entry = source.catalog.entries[0]
        var list = ShopWishlist()
        try list.toggle(entry, in: source, title: "Puzzle")
        let bytes = try JSONEncoder().encode(list)
        let text = String(decoding: bytes, as: UTF8.self)
        for value in ["github", "example", "https:", "Secret", "banner", "Private note", "secret-store", one] {
            #expect(!text.contains(value))
        }
        for name in [
            "first", "example", upstream, "ghp_sample", "@example", "Bearer sample", "/private/temp", "bad\ntext",
            "bad\u{202e}name",
        ] {
            var fallback = ShopWishlist()
            try fallback.toggle(entry, in: source, title: name)
            #expect(fallback.items.first?.title == PackageKind.game.label)
        }
    }

    @Test func invalidLocalDataAndDuplicateBookmarksAreRejected() throws {
        let f = try WishlistFolder()
        let shop = try f.shop("store", game())
        var list = ShopWishlist()
        try list.toggle(shop.catalog.entries[0], in: shop, title: "Play")
        let bytes = try JSONEncoder().encode(list)
        let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: [[String: Any]]])
        let row = try #require(json["items"]?.first)
        func reject(_ items: [[String: Any]]) throws {
            let data = try JSONSerialization.data(withJSONObject: ["items": items])
            #expect(throws: (any Error).self) { try JSONDecoder().decode(ShopWishlist.self, from: data) }
        }
        try reject([row, row])
        let oversized = (0...ShopWishlist.limit).map { index in
            var item = row
            item["id"] = String(format: "%064x", index)
            return item
        }
        try reject(oversized)
        for (key, value) in [
            ("id", "x"), ("kind", "system"), ("shopKey", "secret"), ("origin", "0"),
            ("package", String(repeating: "A", count: 64)), ("title", "bad\ntext"), ("title", "/private/path"),
        ] {
            var invalid = row
            invalid[key] = value
            try reject([invalid])
        }
    }
}
