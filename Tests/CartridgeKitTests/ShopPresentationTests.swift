import Foundation
import Testing

@testable import CartridgeKit

private final class PresentationFixture: Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    var shop: URL { root.appendingPathComponent("Store", isDirectory: true) }
    var player: URL { root.appendingPathComponent("Player", isDirectory: true) }
    var games: URL { player.appendingPathComponent("MyCartridges", isDirectory: true) }
    var controllers: ControllerCatalog {
        ControllerCatalog(
            bundled: root.appendingPathComponent("Bundled"),
            personal: player.appendingPathComponent("MyControllers"))
    }

    // Equal-length red and blue PNGs let a replacement change only the bytes.
    let red: Data
    let blue: Data
    let manifest = """
        <cartridge schema="1" id="test.lake">
          <title>Lake</title><version>1</version><runtime type="web" network="offline"/>
          <description>Author text</description><genre>Puzzle</genre>
          <shopListing><icon src="author.png"/><screenshot src="author.png" caption="Original"/></shopListing>
        </cartridge>
        """
    init() throws {
        red = try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AP8AAAMBAQCNHeWCAAAAAElFTkSuQmCC"
            ))
        blue = try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAAA/wEDAQB8wnTbAAAAAElFTkSuQmCC"
            ))
        for path in ["Store/Game", "Store/Pad", "Store/Art", "Player/MyCartridges", "Bundled"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let pad = """
            <controller schema="1" id="test.pad" name="Test Pad" version="1" driver="gamecontroller" layout="standard">
              <match vendor="Test device"/>
            </controller>
            """
        try Data(pad.utf8).write(to: shop.appendingPathComponent("Pad/Controller.xml"))
        try Data(manifest.utf8).write(to: shop.appendingPathComponent("Game/cartridge.xml"))
        try Data("<body>Lake</body>".utf8).write(to: shop.appendingPathComponent("Game/index.html"))
        try red.write(to: shop.appendingPathComponent("Game/author.png"))
        try red.write(to: shop.appendingPathComponent("Art/Sunset.png"))
        try blue.write(to: shop.appendingPathComponent("Art/Sky.png"))
        try blue.write(to: shop.appendingPathComponent("Art/Cover.png"))
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func catalog(_ listings: String...) throws -> ShopCatalog {
        let groups = listings.enumerated().map {
            "<collection name='Shelf \($0.offset)'>\($0.element)</collection>"
        }.joined()
        let xml = """
            <shop format="1"><id>test.arcade</id><name>Arcade</name><publisher>Test</publisher>
              <version>1</version><description>Example</description>\(groups)
            </shop>
            """
        try Data(xml.utf8).write(to: shop.appendingPathComponent(ShopCatalog.manifest))
        return try ShopCatalog(at: shop)
    }
}

struct ShopPresentationTests {
    private let copy = "<description>  Curated &amp; concise  </description><genre> Exploration </genre>"
    private let fallback = "<cover src='Art/Cover.png'/>"
    private let overrideCover = "<cover src='Art/Cover.png' mode='override'/>"
    private let sky = "<screenshot src='Art/Sky.png' caption='Sky'/>"
    private let sunset = "<screenshot src='Art/Sunset.png' caption='Sunset'/>"
    private var gallery: String { "<screenshots>\(sky)\(sunset)</screenshots>" }

    private func game(_ details: String) -> String {
        "<cartridge><folder>Game</folder>\(details)</cartridge>"
    }

    private func remote(_ details: String, pinned: Bool = true, identified: Bool = true) -> String {
        let id = identified ? " id='test.lake'" : ""
        let pin = pinned ? "<commit>\(String(repeating: "a", count: 40))</commit>" : ""
        return """
            <cartridge\(id)><repository>https://github.com/example/lake</repository>\(pin)\(details)</cartridge>
            """
    }

    @Test func shopOverridesLeaveTheAuthorPackageAndInstalledFilesIntact() async throws {
        let f = try PresentationFixture()
        let original = try #require(try f.catalog(game(fallback)).entries.first)
        #expect(original.summary == "Author text" && original.genre == "Puzzle")
        #expect(original.pictures == [f.red] && original.captions == ["Original"])
        #expect(original.presentation.cover?.mode == .fallback)
        #expect(original.presentation.resolvedCover(original.package?.icon) == f.red)

        let catalog = try f.catalog(game(copy + overrideCover + gallery))
        let entry = try #require(catalog.entries.first)
        #expect(entry.id == original.id && entry.package?.info == original.package?.info)
        #expect(entry.summary == "Curated & concise" && entry.genre == "Exploration")
        #expect(entry.presentation.resolvedCover(entry.package?.icon) == f.blue)
        #expect(entry.presentation.screenshots?.source == .shop)
        #expect(entry.pictures == [f.blue, f.red] && entry.captions == ["Sky", "Sunset"])
        #expect(entry.package?.icon == f.red && entry.package?.screenshots == [f.red])
        #expect(entry.package?.summary == "Author text" && entry.package?.genre == "Puzzle")
        let review = try LocalShopInstall(catalog: catalog, entry: entry)
        let target = try await review.install(personal: f.player, games: [], controllers: f.controllers)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: target.path).sorted() == [
                "author.png", "cartridge.xml", "index.html",
            ])
        #expect(try Data(contentsOf: target.appendingPathComponent("cartridge.xml")) == Data(f.manifest.utf8))
        #expect(try Data(contentsOf: target.appendingPathComponent("author.png")) == f.red)
    }

    @Test func aControllerWithoutArtworkUsesTheShopFallback() throws {
        let f = try PresentationFixture()
        let pad = "<controller><folder>Pad</folder><note>Try this pad</note>\(fallback)\(gallery)</controller>"
        let entry = try #require(try f.catalog(pad).entries.first)
        #expect(entry.kind == .controller && entry.summary == "Try this pad")
        #expect(entry.package?.icon == nil && entry.presentation.resolvedCover(entry.package?.icon) == f.blue)
        #expect(entry.pictures == [f.blue, f.red] && entry.package?.screenshots.isEmpty == true)
    }

    @Test func repeatedPlacementsMergeInEitherOrderAndRejectConflicts() throws {
        let f = try PresentationFixture()
        let text = game(copy + fallback)
        let art = game("<cover src='Art/Cover.png' mode='fallback'/>" + gallery)
        for catalog in [try f.catalog(text, art), try f.catalog(art, text)] {
            let entry = try #require(catalog.entries.first)
            #expect(catalog.entries.count == 1 && catalog.collections.map(\.members) == [[entry.id], [entry.id]])
            #expect(entry.summary == "Curated & concise" && entry.genre == "Exploration")
            #expect(entry.presentation.artwork == f.blue && entry.pictures == [f.blue, f.red])
        }
        let complete = game(copy + fallback + gallery)
        for difference in [
            "<description>Other</description>", "<genre>Other</genre>", overrideCover,
            "<cover src='Art/Sky.png'/>", "<screenshots>\(sunset)\(sky)</screenshots>",
            gallery.replacingOccurrences(of: "caption='Sky'", with: "caption='Clouds'"),
        ] {
            #expect(throws: CartridgeError.self, "\(difference)") { try f.catalog(complete, game(difference)) }
            #expect(throws: CartridgeError.self, "\(difference)") { try f.catalog(game(difference), complete) }
        }
    }

    @Test func onlyRepositoryScreenshotsRequireAPinnedIdentity() throws {
        let f = try PresentationFixture()
        let local = try #require(try f.catalog(remote(gallery, pinned: false, identified: false)).entries.first)
        #expect(local.package == nil && local.pictures == [f.blue, f.red])
        let frames = (1...8).map { "<screenshot src='remote/\($0).jpg' caption='Scene \($0)'/>" }.joined()
        let repository = "<screenshots source='repository'>\(frames)</screenshots>"
        let item = try #require(try f.catalog(remote(repository)).entries.first)
        #expect(item.pictures.isEmpty && item.captions == (1...8).map { "Scene \($0)" })
        for bad in [
            game(repository), remote(repository, pinned: false), remote(repository, identified: false),
            remote("<screenshots source='repository'>\(frames)\(sky)</screenshots>"),
        ] {
            #expect(throws: CartridgeError.self) { try f.catalog(bad) }
        }
        let fallbackPreview = "<preview src='remote/old.jpg' caption='Original'/>"
        for set in [gallery, repository] {
            #expect(throws: CartridgeError.self) { try f.catalog(remote(fallbackPreview + set)) }
            #expect(throws: CartridgeError.self) { try f.catalog(remote(fallbackPreview), remote(set)) }
            #expect(throws: CartridgeError.self) { try f.catalog(remote(set), remote(fallbackPreview)) }
        }
        #expect(throws: CartridgeError.self) { try f.catalog(remote(repository), remote(gallery)) }
    }

    @Test func invalidFieldsAndUnsafePathsAreRejectedBeforeReadingFiles() throws {
        func reject(_ details: String) throws {
            let node = try XMLElement(xmlString: remote(details))
            #expect(throws: CartridgeError.self, "\(details)") { try ShopEntry(node) }
        }
        for path in [
            "../a.png", "/a.png", "a//b.png", "a%2Fb.png", ".git/a.png", " a.png", "https://example.org/a.png",
            "a.svg",
        ] {
            try reject("<cover src='\(path)'/>")
            try reject("<screenshots><screenshot src='\(path)' caption='Sky'/></screenshots>")
        }
        for bad in [
            "<description> </description>", "<description><b>Bold</b></description>",
            "<description>\(String(repeating: "x", count: 481))</description>",
            "<genre>\(String(repeating: "x", count: 41))</genre>", "<genre>A&#x202e;B</genre>",
            copy + copy, fallback + fallback, gallery + gallery, "<cover/>", "<cover src='a.png' mode='auto'/>",
            "<cover src='a.png' source='repository'/>", "<screenshots/>",
            "<screenshots source='mixed'>\(sky)</screenshots>", "<screenshots>\(sky)\(sky)</screenshots>",
            "<screenshots>\(sky)\(sky.lowercased())</screenshots>",
            "<screenshots><screenshot src='a.png'/></screenshots>",
            "<screenshots><screenshot src='a.png' caption='A&#x202e;B'/></screenshots>",
            "<screenshots><screenshot src='a.png' caption='A' source='repository'/></screenshots>",
        ] {
            try reject(bad)
        }
    }

    @Test func shopMediaMustExistMatchCaseAndDecodeAsDeclared() throws {
        let f = try PresentationFixture()
        try f.blue.write(to: f.shop.appendingPathComponent("Art/Wrong.jpg"))
        try Data(f.blue.dropLast()).write(to: f.shop.appendingPathComponent("Art/Short.png"))
        for path in ["Art/Missing.png", "Art/sky.png", "art/Sky.png", "Art/Wrong.jpg", "Art/Short.png"] {
            let cover = "<cover src='\(path)'/>"
            let shots = "<screenshots>\(sunset)<screenshot src='\(path)' caption='Next'/></screenshots>"
            #expect(throws: CartridgeError.self, "\(path)") { try f.catalog(game(cover)) }
            #expect(throws: CartridgeError.self, "\(path)") { try f.catalog(remote(shots)) }
        }
    }

    @Test func samePathMediaChangesAfterStagingBlockActivation() async throws {
        for path in ["Art/Cover.png", "Art/Sky.png"] {
            let f = try PresentationFixture()
            let catalog = try f.catalog(game(overrideCover + gallery))
            let entry = try #require(catalog.entries.first)
            let review = try LocalShopInstall(catalog: catalog, entry: entry)
            let file = f.shop.appendingPathComponent(path)
            await #expect(throws: CartridgeError.self, "\(path)") {
                try await review.install(personal: f.player, games: [], controllers: f.controllers) {
                    if try !FileManager.default.contentsOfDirectory(atPath: f.games.path).isEmpty {
                        try f.red.write(to: file)
                    }
                }
            }
            #expect(try Data(contentsOf: file) == f.red)
            #expect(try FileManager.default.contentsOfDirectory(atPath: f.games.path).isEmpty)
            #expect(throws: CartridgeError.self) { try LocalShopInstall(catalog: catalog, entry: entry) }
            let fresh = try ShopCatalog(at: f.shop)
            #expect(throws: CartridgeError.self) { try LocalShopInstall(catalog: fresh, entry: entry) }
            let next = try LocalShopInstall(catalog: fresh, entry: #require(fresh.entries.first))
            #expect(next.digest == review.digest && fresh.manifestDigest == catalog.manifestDigest)
        }
    }
}
