import Foundation
import Testing

@testable import CartridgeKit

private let project = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let one = String(repeating: "1", count: 40)
private let two = String(repeating: "2", count: 40)
private let first = "<cartridge><repository>https://github.com/example/first</repository></cartridge>"
private let second = "<controller><repository>https://github.com/example/second</repository></controller>"

private final class ShopFixture {
    let fm = FileManager.default
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    var manifest: URL { root.appendingPathComponent(ShopCatalog.manifest) }
    var package: URL { root.appendingPathComponent("package", isDirectory: true) }

    init() throws {
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try write("Hello", "package/index.html")
    }
    deinit { try? fm.removeItem(at: root) }

    func write(_ contents: String, _ path: String = ShopCatalog.manifest) throws {
        try Data(contents.utf8).write(to: root.appendingPathComponent(path))
    }

    func xml(_ items: String = first, version: String = "1.9", extra: String = "") -> String {
        """
        <shop format="1">
          <id>studio.arcade</id><publisher>Studio</publisher><name>Arcade</name>
          <description>Games &amp; more.</description><version>\(version)</version>
          \(extra)<collection name="Featured">\(items)</collection>
        </shop>
        """
    }

    func read(_ items: String = first, version: String = "1.9", extra: String = "") throws -> ShopCatalog {
        try write(xml(items, version: version, extra: extra))
        return try ShopCatalog(at: root)
    }

    @discardableResult
    func game(id: String = "studio.first", extra: String = "", runtime: String = "") throws -> Data {
        let content = """
            <cartridge schema="1" id="\(id)">
              <title>Jump</title><version>1.4</version>
              <runtime type="web" \(runtime)/>\(extra)
            </cartridge>
            """
        try write(content, "package/cartridge.xml")
        return Data(content.utf8)
    }

    func release(
        _ bytes: Data, source: String = "example/first", commit: String = one, owner: Int64 = 1, repo: Int64 = 4
    ) throws -> GitHubRelease {
        try GitHubRelease(
            repositoryID: repo, ownerID: owner,
            revision: GitRevision(
                source: GitHubSource("https://github.com/" + source), branch: "main", commit: commit),
            info: ReleaseInfo(kind: .game, data: bytes))
    }
}

struct ShopCatalogTests {
    @Test func bundledExampleIsSelfContainedAndOrdered() throws {
        let root = project.appendingPathComponent("Shops/Orbit Arcade")
        let shop = try ShopCatalog(at: root.appendingPathComponent("TeleOS-Shop.xml"))
        #expect(shop.id == "local.orbit-arcade")
        #expect(shop.updatePolicy == .version)
        #expect(shop.collections.map(\.name) == ["Featured", "Take a break", "Controllers"])
        #expect(shop.collections[0].members == shop.collections[1].members)
        #expect(shop.entries.count == 2)
        #expect(shop.entries.map(\.kind) == [.game, .controller])
        #expect(shop.theme?.accentColor == "#FFC767")
        #expect(shop.theme?.music?.isEmpty == false && shop.theme?.logo != nil && shop.theme?.background != nil)
        let game = try #require(shop.entries.first?.package)
        #expect(game.info.title == "Orbit Relay" && game.info.id == "local.orbit-arcade.relay")
        #expect(game.info.updatePolicy == .version && !game.info.allowsHTTPS)
        #expect(game.developer == "TeleOS Examples" && game.genre == "Puzzle")
        #expect(game.players == 1...1)
        #expect(game.screenshots.count == 2 && game.screenshots[0] != game.screenshots[1])
        #expect(game.icon != nil && game.info.shopListing?.screenshots[1].caption.contains("moon") == true)
        #expect(game.info.shopListing?.minimumAge == 6)
        #expect(game.info.shopListing?.requirements.count == 1)
        #expect(game.info.shopListing?.details.count == 2)
        let pad = try #require(shop.entries.last?.package)
        #expect(pad.info.id == "local.orbit-arcade.pad" && pad.icon != nil)
        #expect(pad.developer == game.developer && pad.players == nil)
        #expect(pad.summary?.contains("fictional") == true)
    }

    @Test func examplesExplainOfflineAndInvalidStates() throws {
        let fixtures = project.appendingPathComponent("Tests/Fixtures/Shops")
        let remote = try ShopCatalog(at: fixtures.appendingPathComponent("RemotePin"))
        let item = try #require(remote.entries.first)
        #expect(item.commit == "0123456789abcdef0123456789abcdef01234567")
        #expect(item.expectedID == "studio.puzzle" && item.package == nil)
        for (folder, diagnostic) in [
            ("BadFormat", "Unsupported shop format"), ("BadRepository", "https://github.com/OWNER/REPOSITORY"),
            ("ConflictingIDs", "Conflicting package ID"), ("EscapingAsset", "relative path"),
        ] {
            do {
                _ = try ShopCatalog(at: fixtures.appendingPathComponent(folder))
                Issue.record("Accepted \(folder)")
            } catch {
                #expect(error.localizedDescription.contains(diagnostic), "\(error)")
            }
        }
    }

    @Test func strictManifestSyntaxAndSize() throws {
        let f = try ShopFixture()
        let xml = f.xml()
        let head = #"<?xml version="1.0" encoding="UTF-8"?>"#
        try f.write(head + "<!-- release -->" + xml)
        let valid = try ShopCatalog(at: f.root)
        #expect(valid.summary == "Games & more." && valid.updatePolicy == .version)
        for bad in [
            "", xml + xml, xml + "junk", String(xml.dropLast()), xml + "\0",
            "<?xml version='1.0' encoding='UTF-16'?>" + xml,
            "<!DOCTYPE shop><shop/>", "<!DOCTYPE shop SYSTEM 'file:///absent'>" + xml,
            "<!DOCTYPE shop [<!ENTITY data 'no'>]>" + xml, "<?xml-stylesheet href='page'?>" + xml,
            f.xml(extra: "<![CDATA[<script/>]]>"), f.xml(extra: "<id>another.id</id>"),
            f.xml(extra: "<theme><logo><path/></logo></theme>"),
            f.xml(extra: "<theme><music>https://example.org/audio.mp3</music></theme>"),
            f.xml(extra: "<theme><accentColor>#235</accentColor></theme>"),
            f.xml(extra: "<theme><logo>untrusted.svg</logo></theme>"),
            f.xml(extra: "<updatePolicy>guess</updatePolicy>"),
            f.xml(version: "nightly"), f.xml(version: "1.09"), f.xml(version: "1.0\n2"),
            f.xml(extra: "<official>true</official>"), f.xml(extra: "<script>run</script>"),
            f.xml("<shop/>"), f.xml("<controller trust='true'/>"), f.xml(""),
            f.xml("<cartridge><title>Replacement</title><folder>a</folder></cartridge>"),
            f.xml(extra: "<theme><style>display:none</style></theme>"),
            f.xml(extra: "<name xmlns='urn:other'>Other</name>"),
            xml.replacingOccurrences(of: "<shop ", with: "<shop xmlns='urn:other' "),
            xml.replacingOccurrences(of: "<shop ", with: "<shop official='true' "),
            xml.replacingOccurrences(of: "studio.arcade", with: "Team"),
            xml.replacingOccurrences(of: "<name>Arcade</name>", with: ""),
            xml.replacingOccurrences(of: "Arcade", with: "Arc&#x202e;ade"),
            xml.replacingOccurrences(of: "Studio", with: String(repeating: "a", count: 101)),
            String(repeating: " ", count: 262144) + xml,
            f.xml(extra: String(repeating: "<!-- -->", count: 4097)),
            f.xml(extra: String(repeating: "<a>", count: 17) + String(repeating: "</a>", count: 17)),
        ] {
            try f.write(bad)
            #expect(throws: (any Error).self, "\(bad.prefix(130))") { try ShopCatalog(at: f.root) }
        }
        try f.fm.removeItem(at: f.manifest)
        try f.write(xml, "teleos-shop.xml")
        #expect(throws: CartridgeError.self) { try ShopCatalog(at: f.root) }
        try f.fm.removeItem(at: f.root.appendingPathComponent("teleos-shop.xml"))
        try f.write(xml, "other.xml")
        try f.fm.createSymbolicLink(at: f.manifest, withDestinationURL: f.root.appendingPathComponent("other.xml"))
        #expect(throws: CartridgeError.self) { try ShopCatalog(at: f.manifest) }
    }

    @Test func orderDeduplicationAndIdentity() throws {
        let f = try ShopFixture()
        let alias =
            "<cartridge id='studio.first'><repository>https://GitHub.com/Example/FIRST.git/</repository></cartridge>"
        let group = "<collection name='New'>\(alias)</collection>"
        let result = try f.read(second + first + alias, extra: group)
        #expect(result.collections[0].members == [result.entries[0].id])
        #expect(result.collections[1].members == [result.entries[1].id, result.entries[0].id])
        #expect(result.entries.count == 2 && result.entries[0].expectedID == "studio.first")
        let other = try GitHubSource("https://github.com/another/first")
        let origin = try GitHubSource("https://github.com/example/first")
        #expect(result.entries[0].conflicts(with: "studio.first", from: other))
        #expect(result.entries[0].conflicts(with: "studio.first", from: nil))
        #expect(!result.entries[0].conflicts(with: "studio.first", from: origin))
        let pin = "<commit>\(one)</commit>"
        for entry in [
            first.replacingOccurrences(of: "cartridge", with: "controller") + first,
            alias + alias.replacingOccurrences(of: "studio.first", with: "studio.other"),
            alias + alias.replacingOccurrences(of: "Example", with: "Other"),
            first + first.replacingOccurrences(of: "</cartridge>", with: pin + "</cartridge>"),
            "<cartridge><folder>package</folder>\(pin)</cartridge>",
            "<cartridge><repository>https://github.com/a/b</repository><folder>package</folder></cartridge>",
            "<controller id='teleos.fake'><repository>https://github.com/a/b</repository></controller>",
            String(repeating: first, count: 513),
        ] {
            #expect(throws: CartridgeError.self) { try f.read(entry) }
        }
        for pin in ["abc", String(repeating: "A", count: 40), String(repeating: "0", count: 40)] {
            #expect(throws: CartridgeError.self) {
                try f.read(
                    first.replacingOccurrences(of: "</cartridge>", with: "<commit>\(pin)</commit></cartridge>"))
            }
        }
        #expect(throws: CartridgeError.self) { try f.read(extra: group + group) }
        let many = (1...129).map { first.replacingOccurrences(of: "first", with: "source\($0)") }.joined()
        #expect(throws: CartridgeError.self) { try f.read(many) }
    }

    @Test func exactPathsAndLegacyEmptyVersions() throws {
        let f = try ShopFixture()
        let local = "<cartridge><folder>package</folder></cartridge>"
        try f.write(
            "<cartridge schema='1' id='studio.first'><title>Legacy</title><version/>"
                + "<runtime type='web'/></cartridge>", "package/cartridge.xml")
        let game = try #require(try f.read(local).entries.first?.package)
        #expect(game.info.version == nil && game.info.updatePolicy == nil)
        for folder in [" package", "package ", " package "] {
            #expect(throws: CartridgeError.self) {
                try f.read(local.replacingOccurrences(of: "package", with: folder))
            }
        }
        let png = try Data(contentsOf: project.appendingPathComponent("Shops/Orbit Arcade/assets/orbit.png"))
        try png.write(to: f.package.appendingPathComponent("art.png"))
        try f.write("Log", "package/log.html")
        let padded = "<theme><logo> package/art.png </logo></theme>"
        #expect(throws: CartridgeError.self) { try f.read(local, extra: padded) }
        for extra in ["<icon src=' art.png'/>", "<developerLog src='log.html '/>"] {
            _ = try f.game(extra: extra)
            #expect(throws: CartridgeError.self) { try f.read(local) }
        }
        for runtime in ["entry=' index.html '", "root=' . '"] {
            _ = try f.game(runtime: runtime)
            #expect(throws: CartridgeError.self) { try f.read(local) }
            _ = try Cartridge(at: f.package.appendingPathComponent("cartridge.xml"))
        }
    }

    @Test func trustOnlyTheCheckedPackageRoot() throws {
        let f = try ShopFixture()
        let local = "<cartridge id='studio.first'><folder>package</folder></cartridge>"
        _ = try f.game(extra: "<developer>Someone</developer><players min='1' max='2'/>")
        let item = try #require(try f.read(local).entries.first?.package)
        #expect(item.info.title == "Jump" && item.players == 1...2)
        #expect(item.info.version == "1.4" && item.developer == "Someone")
        #expect(throws: CartridgeError.self) {
            try f.read(local + first.replacingOccurrences(of: "<cartridge>", with: "<cartridge id='studio.first'>"))
        }
        _ = try f.game(id: "studio.other")
        #expect(throws: CartridgeError.self) { try f.read(local) }
        _ = try f.game(runtime: "entry='missing.html'")
        do {
            _ = try f.read(local)
            Issue.record("Accepted a missing entry")
        } catch {
            #expect(error.localizedDescription.contains("missing.html"))
            #expect(!error.localizedDescription.contains(f.root.path))
        }
        for field in [
            "<players max='9'/>", "<icon src='../unsafe.png'/>", "<description>x&#x202e;y</description>",
            "<shopListing><screenshot src='missing.webp' caption='Start'/></shopListing>",
            "<icon encoding='base64'>AAAA</icon>",
        ] {
            _ = try f.game(extra: field)
            #expect(throws: CartridgeError.self) { try f.read(local) }
        }
        let entry = f.package.appendingPathComponent("index.html")
        try f.fm.removeItem(at: entry)
        try f.fm.createSymbolicLink(at: entry, withDestinationURL: f.manifest)
        _ = try f.game()
        #expect(throws: CartridgeError.self) { try f.read(local) }
        try f.write("<controller/>", "package/Controller.xml")
        #expect(throws: CartridgeError.self) { try f.read("<controller><folder>package</folder></controller>") }
    }
}

struct ShopRefreshTests {
    @Test func catalogVersionsAndMembershipAreIndependent() throws {
        let f = try ShopFixture()
        var subscription = try ShopSubscription(f.read())
        let old = subscription.catalog
        #expect(subscription.arrivals.isEmpty)
        for version in ["1.8", "1.9.0", "1.9+build"] {
            try f.write(f.xml(first + second, version: version))
            let changed = try subscription.refresh(at: f.root)
            #expect(!changed && subscription.catalog.manifestDigest == old.manifestDigest)
        }
        let updated = try subscription.refresh(f.read(second + first, version: "1.10"))
        #expect(updated && subscription.arrivals.map(\.kind) == [.controller])
        let revision = subscription.catalog.collectionRevision
        #expect(revision != old.collectionRevision)
        try subscription.refresh(f.read(first + second + first, version: "1.11"))
        #expect(subscription.catalog.collectionRevision == revision && subscription.arrivals.count == 1)
        subscription.markVisited()
        try subscription.refresh(f.read(second + first, version: "1.12"))
        #expect(subscription.arrivals.isEmpty)
        try subscription.refresh(f.read(version: "1.13"))
        #expect(subscription.arrivals.isEmpty && subscription.catalog.collectionRevision == old.collectionRevision)
        let changed = try f.read(version: "2", extra: "<updatePolicy>commit</updatePolicy>")
        #expect(throws: CartridgeError.self) { try subscription.refresh(changed) }
        try f.write(f.xml(version: "2").replacingOccurrences(of: "studio.arcade", with: "studio.other"))
        #expect(throws: CartridgeError.self) { try subscription.refresh(at: f.root) }
        let elsewhere = try ShopFixture()
        #expect(throws: CartridgeError.self) { try subscription.refresh(elsewhere.read(version: "2")) }
        #expect(subscription.catalog.version == "1.13")
    }

    @Test func aBrokenRefreshPreservesTheValidatedImageAndArrivals() throws {
        let f = try ShopFixture()
        var subscription = try ShopSubscription(f.read())
        let png = try Data(contentsOf: project.appendingPathComponent("Shops/Orbit Arcade/assets/orbit.png"))
        let file = f.package.appendingPathComponent("logo.png")
        try png.write(to: file)
        _ = try f.game(extra: "<shopListing><icon src='logo.png'/></shopListing>")
        let local = "<cartridge><folder>package</folder></cartridge>"
        let theme = "<theme><logo>package/logo.png</logo></theme>"
        try subscription.refresh(f.read(first + local, version: "1.10", extra: theme))
        try f.write("no image", "package/logo.png")
        try f.write(f.xml(first + local, version: "2", extra: theme))
        #expect(throws: CartridgeError.self) { try subscription.refresh(at: f.root) }
        try f.fm.removeItem(at: f.manifest)
        #expect(throws: CartridgeError.self) { try subscription.refresh(at: f.root) }
        #expect(subscription.catalog.version == "1.10")
        #expect(subscription.catalog.theme?.logo == png)
        #expect(subscription.arrivals.first?.package?.icon == png)
    }

    @Test func onlyResolveTheReviewedSourcePinAndBytes() throws {
        let f = try ShopFixture()
        let data = try f.game()
        let pin = first.replacingOccurrences(of: "</cartridge>", with: "<commit>\(one)</commit></cartridge>")
        let catalog = try f.read(pin)
        let reviewed = try f.release(data)
        for bad in [
            try f.release(data, commit: two), try f.release(data, source: "example/fork"),
            try f.release(data, owner: 0), try f.release(data, repo: 0),
        ] {
            #expect(throws: CartridgeError.self) { try catalog.resolving(bad, at: f.package) }
        }
        _ = try f.game(extra: "<description>Changed</description>")
        #expect(throws: CartridgeError.self) { try catalog.resolving(reviewed, at: f.package) }
        _ = try f.game()
        let resolved = try catalog.resolving(reviewed, at: f.package)
        #expect(resolved.entries[0].release == reviewed && resolved.entries[0].package?.info.title == "Jump")
        #expect(catalog.entries[0].package == nil)
        let other = first.replacingOccurrences(of: "example/first", with: "example/other")
        let combined = try f.read(first + other).resolving(reviewed, at: f.package)
        #expect(throws: CartridgeError.self) {
            try combined.resolving(f.release(data, source: "example/other"), at: f.package)
        }
    }

    @Test func refreshKeepsVerifiedSourcesAndRejectsRecreatedRepositories() throws {
        let f = try ShopFixture()
        let bytes = try f.game()
        let initial = try f.release(bytes)
        var shop = try ShopSubscription(f.read())
        try shop.resolve(initial, at: f.package)
        try shop.refresh(f.read(version: "1.10"))
        #expect(shop.catalog.entries.first?.release == initial)
        #expect(shop.catalog.entries.first?.package?.info.title == "Jump")
        let next = try f.read(version: "2")
        for released in [try f.release(bytes, owner: 5), try f.release(bytes, repo: 9)] {
            #expect(throws: CartridgeError.self) { try shop.resolve(released, at: f.package) }
            let changed = try next.resolving(released, at: f.package)
            #expect(throws: CartridgeError.self) { try shop.refresh(changed) }
        }
        let kind = first.replacingOccurrences(of: "cartridge", with: "controller")
        #expect(throws: CartridgeError.self) { try shop.refresh(f.read(kind, version: "2")) }
        let changedID = first.replacingOccurrences(of: "<cartridge>", with: "<cartridge id='studio.different'>")
        #expect(throws: CartridgeError.self) { try shop.refresh(f.read(changedID, version: "2")) }
        let fork = first.replacingOccurrences(of: "example/first", with: "other/first")
        let conflict = try f.read(fork, version: "2").resolving(
            f.release(bytes, source: "other/first"), at: f.package)
        #expect(throws: CartridgeError.self) { try shop.refresh(conflict) }
        let pin = first.replacingOccurrences(of: "</cartridge>", with: "<commit>\(two)</commit></cartridge>")
        let pending = try f.read(pin, version: "2")
        #expect(throws: CartridgeError.self) { try shop.refresh(pending) }
        #expect(shop.catalog.entries.first?.release == initial)
        let checked = try pending.resolving(f.release(bytes, commit: two), at: f.package)
        try shop.refresh(checked)
        #expect(shop.catalog.entries.first?.release?.revision.commit == two)
        #expect(shop.arrivals.isEmpty)
    }

    @Test func removedSourcesKeepTheirIdentityWithoutRetainingMedia() throws {
        let f = try ShopFixture()
        let bytes = try f.game()
        let original = try f.release(bytes)
        var shop = try ShopSubscription(f.read().resolving(original, at: f.package))
        let replacement = first.replacingOccurrences(of: "example/first", with: "example/other")
        try shop.refresh(f.read(replacement, version: "2"))
        try shop.refresh(f.read(replacement, version: "3"))
        #expect(shop.catalog.entries.count == 1 && shop.catalog.entries[0].package == nil)
        let duplicate = try f.release(bytes, source: "example/other")
        #expect(throws: CartridgeError.self) { try shop.resolve(duplicate, at: f.package) }
        let claimed = replacement.replacingOccurrences(of: "<cartridge>", with: "<cartridge id='studio.first'>")
        #expect(throws: CartridgeError.self) { try shop.refresh(f.read(claimed, version: "4")) }
        try shop.refresh(f.read(version: "4"))
        #expect(shop.catalog.entries[0].package == nil)
        #expect(throws: CartridgeError.self) { try shop.resolve(f.release(bytes, owner: 3), at: f.package) }
        #expect(throws: CartridgeError.self) { try shop.resolve(f.release(bytes, repo: 5), at: f.package) }
        let changed = try f.game(extra: "<genre>Puzzle</genre>")
        #expect(throws: CartridgeError.self) { try shop.resolve(f.release(changed), at: f.package) }
        let restored = try f.game()
        #expect(restored == bytes)
        try shop.resolve(original, at: f.package)
        #expect(shop.catalog.entries[0].release == original)
    }

    @Test func historicalIdentitiesStayBounded() throws {
        let f = try ShopFixture()
        func batch(_ batch: Int) throws -> ShopCatalog {
            let entries = (1...128).map {
                first.replacingOccurrences(of: "example/first", with: "example/game-\(batch)-\($0)")
            }
            return try f.read(entries.joined(), version: "\(batch)")
        }
        var shop = try ShopSubscription(batch(1))
        for index in 2...32 { try shop.refresh(batch(index)) }
        #expect(throws: CartridgeError.self) { try shop.refresh(batch(33)) }
        #expect(shop.catalog.version == "32")
    }

    @Test func anUncheckedSourceCannotSilentlyChangePins() throws {
        let f = try ShopFixture()
        let pin = first.replacingOccurrences(of: "</cartridge>", with: "<commit>\(one)</commit></cartridge>")
        let changed = pin.replacingOccurrences(of: one, with: two)
        var shop = try ShopSubscription(f.read(pin))
        try shop.refresh(f.read(pin, version: "2"))
        let next = try f.read(changed, version: "3")
        #expect(throws: CartridgeError.self) { try shop.refresh(next) }
        #expect(shop.catalog.version == "2" && shop.catalog.entries[0].commit == one)
        let data = try f.game()
        try shop.refresh(next.resolving(f.release(data, commit: two), at: f.package))
        #expect(shop.catalog.entries[0].release?.revision.commit == two)
        var plain = try ShopSubscription(f.read())
        #expect(throws: CartridgeError.self) { try plain.refresh(next) }
        try plain.resolve(f.release(data, commit: two), at: f.package)
        try plain.refresh(next)
        #expect(plain.catalog.entries[0].release?.revision.commit == two)
    }

    @Test func commitAndReleaseReuseTheInstalledPolicy() throws {
        let f = try ShopFixture()
        let commitPolicy = "<updatePolicy>commit</updatePolicy>"
        let source = try GitHubSource("https://github.com/example/catalog")
        func revision(
            _ sha: String, owner: Int64 = 1, repo: Int64 = 4, branch: String = "main",
            tag: String? = nil
        ) throws -> ShopRevision {
            try ShopRevision(
                ownerID: owner, repositoryID: repo,
                revision: GitRevision(source: source, branch: branch, commit: sha),
                tag: tag.map { try PublishedTag(name: $0, commit: sha) })
        }
        let catalog = try f.read(extra: commitPolicy)
        var local = try ShopSubscription(catalog)
        let changed = try local.refresh(f.read(first + second, extra: commitPolicy))
        #expect(changed)
        var commits = try ShopSubscription(catalog, reviewed: revision(one))
        for change in [try revision(two, owner: 3), try revision(two, repo: 7), try revision(two, branch: "fork")] {
            #expect(throws: CartridgeError.self) { try commits.refresh(catalog, reviewed: change) }
        }
        #expect(throws: CartridgeError.self) { try commits.refresh(catalog) }
        let commitChange = try commits.refresh(catalog, reviewed: revision(two))
        #expect(commitChange && commits.arrivals.isEmpty)
        let policy = "<updatePolicy>release</updatePolicy>"
        let old = try f.read(extra: policy)
        let new = try f.read(version: "1.10", extra: policy)
        #expect(throws: CartridgeError.self) { try ShopSubscription(old) }
        let receipt = try revision(one, tag: "v1.9")
        var releases = try ShopSubscription(old, reviewed: receipt)
        let correct = try revision(two, tag: "v1.10")
        let moved = try PublishedTag(name: "v1.9", commit: two)
        #expect(throws: CartridgeError.self) { try releases.refresh(new, reviewed: correct, recheckedTag: moved) }
        #expect(throws: CartridgeError.self) { try releases.refresh(new, reviewed: correct) }
        #expect(throws: CartridgeError.self) {
            try releases.refresh(new, reviewed: revision(two, tag: "v2.0"), recheckedTag: receipt.tag)
        }
        #expect(releases.reviewed?.tag == receipt.tag)
        let success = try releases.refresh(new, reviewed: correct, recheckedTag: receipt.tag)
        #expect(success && releases.reviewed?.tag == correct.tag && releases.arrivals.isEmpty)
    }
}
