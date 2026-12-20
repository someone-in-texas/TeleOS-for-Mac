import Foundation
import Testing

@testable import CartridgeKit

struct ShopAccessTests {
    private let repository = "https://github.com/example/arcade"
    private let alias = "https://GitHub.com/Example/Arcade.git/"
    private let pin = String(repeating: "a", count: 40)
    private let identity = "<identity owner='31' repository='72'/>"
    private let gate = "<access type='purchase' url='https://store.example/buy'/>"
    private let preview = "<preview src='docs/Lake.png' caption='At the lake'/>"
    private let folder = "<subdirectory>Games/Blue Lake</subdirectory>"

    private func game(
        _ details: String = "", source: String? = nil, id: String? = "example.lake", pinned: Bool = true
    ) -> String {
        let attribute = id.map { " id='\($0)'" } ?? ""
        let commit = pinned ? "<commit>\(pin)</commit>" : ""
        return """
            <cartridge\(attribute)><repository>\(source ?? repository)</repository>\(commit)\(details)</cartridge>
            """
    }

    /// Only the catalog is on disk. Every repository and review below is synthetic.
    private func catalog(_ shelves: String...) throws -> ShopCatalog {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let groups = shelves.enumerated().map {
            "<collection name='Shelf \($0.offset)'>\($0.element)</collection>"
        }.joined()
        let xml = """
            <shop format="1">
              <id>example.shop</id><name>Arcade</name><publisher>Example</publisher>
              <description>A collection</description><version>1</version>\(groups)
            </shop>
            """
        try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
        return try ShopCatalog(at: root)
    }

    private func package(
        listing: String = "", images: [(String, Data)] = [], files: [String: Data] = [:],
        details: Bool = true
    ) throws -> ShopPackage {
        let xml = """
            <cartridge schema="1" id="example.lake">
              <title>Lake</title><version>1</version><runtime type="web"/>\(listing)
            </cartridge>
            """
        var input = ShopResources.Preview(blobs: files, html: ["index.html"], extraScreenshots: images)
        input.blobs["cartridge.xml"] = Data(xml.utf8)
        return try ShopPackage(kind: .game, in: ShopResources(preview: input), loadScreenshots: details)
    }

    @Test func developerDestinationsAreOptionalAndDoNotResolveThePackage() throws {
        let purposes: [ShopAccess.Purpose] = [.purchase, .ageCheck, .account]
        let plain = try #require(try catalog(game()).entries.first)
        #expect(plain.access == nil && plain.identity == nil)
        for purpose in purposes {
            let url = "https://store-2.example/Visit/\(purpose.rawValue)"
            let access = "<access type='\(purpose.rawValue)' url='\(url)'/>"
            let item = try #require(try catalog(game(access)).entries.first)
            #expect(item.access?.purpose == purpose)
            #expect(item.access?.destination.absoluteString == url)
            #expect(item.package == nil && item.release == nil)
            #expect(item.id == plain.id && item.previewKey == plain.previewKey)
        }
    }

    @Test func onlyPlainPublicHTTPSDestinationsAreAllowed() throws {
        var credentials = try #require(URLComponents(string: "https://store.example"))
        credentials.user = "test"
        credentials.password = UUID().uuidString
        let credentialURL = try #require(credentials.string)
        for url in [
            "", "http://store.example", "file:///store", "javascript:void(0)", "//store.example",
            "https://localhost", "https://store.localhost/buy", "https://shop.STORE.LOCALHOST/buy",
            "https://store.LOCAL", "https://127.0.0.1",
            "https://[::1]", "https://store.example:443/buy", "https://store.example:/buy",
            credentialURL, "https://store.example/purchase?player=1",
            "https://store.example/#return", "https://store.example/a%20b", "https://store.example/a b",
            "https://store.example/a\\b", "https://store.example/&#x202e;buy", "https://é.example",
            "https://-store.example", "https://store-.example", "https://store..example",
            "https://\(String(repeating: "x", count: 64)).example",
            "https://store.example/\(String(repeating: "x", count: 512))",
        ] {
            let item = game("<access type='account' url='\(url)'/>")
            #expect(throws: CartridgeError.self, "\(url)") { try catalog(item) }
        }
    }

    @Test func invalidOrAmbiguousDeclarationsFailClosed() throws {
        for details in [
            "<access type='license' url='https://store.example'/>", "<access type='age-check'/>",
            "<access url='https://store.example'/>", gate + gate, identity + identity,
            gate.replacingOccurrences(of: "/>", with: " token='secret'/>"),
            gate.replacingOccurrences(of: "/>", with: "><callback/></access>"),
            "<identity owner='31'/>", "<identity repository='72'/>",
            "<identity owner='31' repository='72' trusted='true'/>",
        ] {
            #expect(throws: CartridgeError.self, "\(details)") { try catalog(game(details)) }
        }
        for details in [gate, identity] {
            let entry = try XMLElement(xmlString: "<cartridge><folder>Game</folder>\(details)</cartridge>")
            #expect(throws: CartridgeError.self) { try ShopEntry(entry) }
        }
        for number in ["0", "01", "+4", "-2", "1.5", "1e2", "9223372036854775808"] {
            for field in ["31", "72"] {
                let bad = identity.replacingOccurrences(of: field, with: number)
                #expect(throws: CartridgeError.self, "\(bad)") { try catalog(game(bad)) }
            }
        }
    }

    @Test func equivalentReferencesShareConstraintsInEitherOrder() throws {
        let base = game(source: alias, id: nil)
        let extra = game(gate + identity + preview + "<label>  Blue Lake </label><note> Water &amp; sky </note>")
        let pad =
            "<controller id='example.pad'><repository>https://github.com/example/pad</repository></controller>"
        for result in [try catalog(base + pad, extra), try catalog(extra + pad, base)] {
            let item = try #require(result.entries.first)
            try #require(result.entries.map(\.kind) == [.game, .controller])
            #expect(result.collections.map(\.members) == [[item.id, result.entries[1].id], [item.id]])
            #expect(item.packageID == "example.lake" && item.access?.purpose == .purchase)
            #expect(item.identity?.owner == 31 && item.identity?.repository == 72)
            #expect(item.label == "Blue Lake" && item.note == "Water & sky")
            #expect(item.previews.map(\.caption) == ["At the lake"])
            #expect(result.entries[1].access == nil)
        }
    }

    @Test func conflictingShelvesCannotChangeAccessOrEvidence() throws {
        let details = gate + identity + preview + "<label>Lake</label><note>One</note>"
        let first = game(details)
        for (before, after) in [
            ("purchase", "account"), ("store.example", "other.example"), ("31", "32"), ("72", "73"),
            ("Lake.png", "Bay.png"), ("At the lake", "Other"), (">Lake<", ">Bay<"), (">One<", ">Two<"),
        ] {
            let other = game(details.replacingOccurrences(of: before, with: after), source: alias)
            #expect(throws: CartridgeError.self, "\(before)") { try catalog(first, other) }
            #expect(throws: CartridgeError.self, "\(before)") { try catalog(other, first) }
        }
        for other in [
            game(source: alias, id: "example.bay"), game(source: alias, pinned: false),
            game().replacingOccurrences(of: pin, with: String(repeating: "b", count: 40)),
            game().replacingOccurrences(of: "cartridge", with: "controller"),
        ] {
            #expect(throws: CartridgeError.self) { try catalog(first, other) }
        }
    }

    @Test func systemUpdatesCannotBecomeShopListings() throws {
        let unsupported = game().replacingOccurrences(of: "cartridge", with: "system")
        #expect(throws: CartridgeError.self) { try catalog(unsupported) }
        let info = Data(
            """
            <plist version="1.0"><dict>
              <key>CFBundleIdentifier</key><string>\(PackageKind.systemID)</string>
              <key>CFBundleExecutable</key><string>TeleOS</string>
              <key>CFBundleShortVersionString</key><string>1.0</string>
              <key>CFBundleVersion</key><string>1</string>
            </dict></plist>
            """.utf8)
        _ = try ReleaseInfo(kind: .system, data: info)
        let files = ShopResources(preview: .init(blobs: [PackageKind.system.manifest: info], html: []))
        #expect(throws: CartridgeError.self) { try ShopPackage(kind: .system, in: files) }
    }

    @Test func pathsAndPreviewsNeedAnExactPinnedPackage() throws {
        for details in [folder, preview] {
            #expect(throws: CartridgeError.self) { try catalog(game(details, id: nil)) }
            #expect(throws: CartridgeError.self) { try catalog(game(details, pinned: false)) }
        }
        for path in ["../game", "games//one", " game", "game ", "/game", ".git", "a%2Fb", "https://cdn.example"] {
            #expect(throws: CartridgeError.self, "\(path)") {
                try catalog(game("<subdirectory>\(path)</subdirectory>"))
            }
            #expect(throws: CartridgeError.self, "\(path)") {
                try catalog(game("<preview src='\(path)/1.png' caption='One'/>"))
            }
        }
        for details in [
            folder + folder, preview + preview.lowercased(), "<preview src='a.png'/>",
            "<preview src='a.svg' caption='One'/>", "<preview src='a.png' caption='A&#x202e;B'/>",
            "<preview src='1.png' caption='\(String(repeating: "a", count: 161))'/>",
        ] {
            #expect(throws: CartridgeError.self) { try catalog(game(details)) }
        }
        let images = (1...8).map { "<preview src='docs/\($0).jpg' caption='Scene \($0)'/>" }.joined()
        let item = try #require(try catalog(game(images + folder)).entries.first)
        #expect(item.previews.map(\.src) == (1...8).map { "docs/\($0).jpg" })
        #expect(throws: CartridgeError.self) { try catalog(game(images + preview)) }
    }

    @Test func nestedPackagesHaveIndependentSourcesAndPreviewKeys() throws {
        let nested = game(folder + identity + preview)
        let root = game(id: "example.root")
        let other = game("<subdirectory>Games/Other</subdirectory>", id: "example.other")
        let result = try catalog(root + nested + other, game(folder, source: alias))
        try #require(Set(result.entries.map(\.id)).count == 3)
        let item = result.entries[1]
        #expect(item.subdirectory == "Games/Blue Lake")
        #expect(result.collections[1].members == [item.id])
        #expect(throws: CartridgeError.self) { try catalog(nested, game()) }
        for (key, value) in [
            ("Blue Lake", "Other"), ("Lake.png", "Other.png"), ("At the lake", "Sunset"), ("31", "32"),
            ("example.lake", "example.bay"), (pin, String(repeating: "b", count: 40)),
        ] {
            let changed = try catalog(nested.replacingOccurrences(of: key, with: value))
            #expect(changed.entries[0].previewKey != item.previewKey, "\(key)")
        }
    }

    @Test func aFailedReviewDoesNotAttachOrReplaceAnItem() throws {
        let item = try package()
        func release(
            owner: Int64 = 31, repo: Int64 = 72, commit: String? = nil, tag: PublishedTag? = nil
        ) throws -> GitHubRelease {
            try GitHubRelease(
                repositoryID: repo, ownerID: owner,
                revision: GitRevision(source: GitHubSource(alias), branch: "main", commit: commit ?? pin),
                info: item.info, tag: tag)
        }
        var shop = try catalog(game(identity + gate, pinned: false))
        let id = shop.entries[0].id
        for bad in [
            try release(owner: 91), try release(repo: 92), try release(commit: String(repeating: "0", count: 40)),
            try release(tag: PublishedTag(name: "v1", commit: pin)),
        ] {
            #expect(throws: CartridgeError.self) { try shop.attach(item, release: bad, to: id) }
            #expect(shop.entries[0].package == nil && shop.history[shop.entries[0].sourceKey]?.review == nil)
        }
        let reviewed = try release()
        try shop.attach(item, release: reviewed, to: id)
        let wrongOwner = try release(owner: 91)
        #expect(throws: CartridgeError.self) { try shop.attach(item, release: wrongOwner, to: id) }
        let changed = try catalog(game("<identity owner='31' repository='99'/>", pinned: false))
        #expect(throws: CartridgeError.self) { try changed.continuing(shop) }
        var restored = changed
        #expect(throws: CartridgeError.self) { try restored.restore(shop.history) }
        #expect(shop.entries[0].release == reviewed && shop.entries[0].access?.purpose == .purchase)
        #expect(!item.info.allowsHTTPS)
    }

    private func pixel() throws -> Data {
        try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    }

    @Test func changingPreviewPathsOrCaptionsDropsStaleImagesButKeepsIdentity() throws {
        let png = try pixel()
        let item = try package(images: [("docs/Lake.png", png)])
        let reviewed = try GitHubRelease(
            repositoryID: 72, ownerID: 31,
            revision: GitRevision(source: GitHubSource(repository), branch: "main", commit: pin),
            info: item.info)
        var shop = try catalog(game(identity + preview))
        let entry = try #require(shop.entries.first)
        try shop.attach(item, release: reviewed, to: entry.id)
        let relabeled = try catalog(game(identity + preview + "<label>Lake</label>")).continuing(shop)
        #expect(relabeled.entries.first?.package?.screenshots == [png])
        for changed in [
            "", preview.replacingOccurrences(of: "Lake.png", with: "Bay.png"),
            preview.replacingOccurrences(of: "At the lake", with: "At the bay"),
        ] {
            let fresh = try catalog(game(identity + changed)).continuing(shop)
            let listing = try #require(fresh.entries.first)
            #expect(listing.package?.screenshots.isEmpty != false, "\(changed)")
            #expect(fresh.history[entry.sourceKey]?.review == InstallReceipt(reviewed))
        }
    }

    @Test func previewsAreFallbacksAndNeverReplaceAuthorScreenshots() throws {
        let png = try pixel()
        let stills = [("docs/Lake.png", png)]
        let invalid = [("docs/Lake.png", Data("broken".utf8))]
        let fallback = try package(listing: "<shopListing><minimumAge>6</minimumAge></shopListing>", images: stills)
        #expect(fallback.screenshots == [png] && fallback.cost.pixels == 1)
        #expect(try package(images: invalid, details: false).screenshots.isEmpty)
        #expect(throws: CartridgeError.self) { try package(images: invalid) }
        let listing = "<shopListing><screenshot src='author.png' caption='Official'/></shopListing>"
        let author = try package(listing: listing, images: invalid, files: ["author.png": png])
        #expect(author.screenshots == [png] && author.info.shopListing?.screenshots.first?.caption == "Official")
        #expect(throws: CartridgeError.self) { try package(listing: listing, images: stills) }
    }
}
