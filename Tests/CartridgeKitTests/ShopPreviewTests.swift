import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import CartridgeKit

struct ShopPreviewTests {
    private let pin = String(repeating: "a", count: 40)
    private let tip = String(repeating: "b", count: 40)
    private let later = String(repeating: "c", count: 40)

    private func cache() throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    private func game(
        id: String = "example.sun", version: String = "1", screenshots: Bool = true, icon: Bool = true
    ) -> Data {
        let listing =
            screenshots
            ? """
            <shopListing><screenshot src="sun.png" caption="Sunrise"/>
            <screenshot src="moon.png" caption="Moonlight"/></shopListing>
            """ : ""
        return Data(
            """
            <cartridge schema="1" id="\(id)">
              <title>Sun</title><version>\(version)</version>
              <runtime type="web" root="site" entry="play @2.html"/>
              <developerLog src="log.html"/>\(icon ? #"<icon src="cover.png"/>"# : "")
              \(listing)
            </cartridge>
            """.utf8)
    }

    private func listing(_ presentation: String, id: String = "example.sun", revision: String? = nil) -> String {
        """
        <cartridge id="\(id)"><repository>https://github.com/example/sun</repository>
          <commit>\(revision ?? pin)</commit><subdirectory>Games/Sun</subdirectory>
          <identity owner="31" repository="72"/>
          \(presentation)
        </cartridge>
        """
    }

    private func entry(id: String = "example.sun", revision: String? = nil) throws -> ShopEntry {
        let fallback = #"<preview src="gallery/showcase.png" caption="Gallery"/>"#
        return try ShopEntry(XMLElement(xmlString: listing(fallback, id: id, revision: revision)))
    }

    private func catalog(_ presentation: String, in root: URL) throws -> ShopCatalog {
        let xml = """
            <shop format="1">
              <id>example.gallery</id><name>Gallery</name><publisher>Studio</publisher>
              <version>1</version><description>Games</description>
              <collection name="Featured">\(listing(presentation))</collection>
            </shop>
            """
        return try ShopCatalog(at: root, savedManifest: Data(xml.utf8))
    }

    private func image(_ value: CGFloat) throws -> Data {
        let data = NSMutableData()
        let target = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        let context = try #require(
            CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: value, green: 0.5, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(target))
        return data as Data
    }

    private func files(screenshots: Bool = true) throws -> [String: Data] {
        let log = """
            <!doctype html><html><head><title>Ignore this</title><style>hidden</style></head>
            <body><script>sendSecret()</script><h1>Launch</h1><p>Better &amp; brighter.</p>
            <img src="https://example.invalid/pixel.png"></body></html>
            """
        return try [
            "Games/Sun/cartridge.xml": game(screenshots: screenshots),
            "Games/Sun/site/play @2.html": Data("<script>never()</script>".utf8),
            "Games/Sun/site/log.html": Data(log.utf8),
            "Games/Sun/cover.png": image(0), "Games/Sun/sun.png": image(0.1),
            "Games/Sun/moon.png": image(0.2), "gallery/showcase.png": image(0.3),
        ]
    }

    private actor Downloads {
        var paths = [String]()
        func add(_ path: String) { paths.append(path) }
    }

    private func client(
        pinned: [String: Data], head: [String: Data] = [:], branch: String? = nil,
        downloads: Downloads = Downloads(), owner: Int = 31, cancelAt: String? = nil
    ) throws -> GitHubClient {
        let top = branch ?? pin
        var responses: [String: Data] = [:]
        func add(_ path: String, _ json: [String: Any]) throws {
            responses[path] = try JSONSerialization.data(withJSONObject: json)
        }
        try add(
            "",
            [
                "id": 72, "owner": ["id": owner], "full_name": "example/sun", "default_branch": "main",
                "disabled": false,
            ])
        try add("/git/ref/heads/main", ["ref": "refs/heads/main", "object": ["type": "commit", "sha": top]])
        try add(
            "/compare/\(top)...\(pin)?per_page=1",
            [
                "status": "behind", "ahead_by": 0, "behind_by": 1,
                "base_commit": ["sha": top], "merge_base_commit": ["sha": pin],
            ])
        for (commit, files) in [(pin, pinned), (top, head)] where !files.isEmpty {
            var nodes: [[String: Any]] = []
            var folders = Set<String>()
            for (file, data) in files {
                var prefix = ""
                for part in file.split(separator: "/").dropLast() {
                    prefix += (prefix.isEmpty ? "" : "/") + part
                    if folders.insert(prefix).inserted {
                        nodes.append(["type": "tree", "mode": "040000", "path": prefix, "sha": commit])
                    }
                }
                nodes.append([
                    "type": "blob", "mode": "100644", "path": file, "sha": GitHubClient.blobID(data),
                    "size": data.count,
                ])
                responses["/contents/\(file)?ref=\(commit)"] = data
            }
            try add("/git/commits/\(commit)", ["sha": commit, "tree": ["sha": commit]])
            try add("/git/trees/\(commit)?recursive=1", ["sha": commit, "truncated": false, "tree": nodes])
        }
        let paths = responses
        return GitHubClient { request, _ in
            let url = try #require(request.url?.absoluteString.removingPercentEncoding)
            let base = "https://api.github.com/repos/example/sun"
            try #require(url.hasPrefix(base))
            let path = String(url.dropFirst(base.count))
            if path.hasPrefix("/contents/") { await downloads.add(path) }
            if let cancelAt, path.contains(cancelAt) { throw CancellationError() }
            return try #require(paths[path], "Unexpected request \(path)")
        }
    }

    @Test func preferListingArtAndReuseUnchangedBlobsAcrossCommits() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry()
        let art = try image(0.65)
        func listing(_ version: String) -> Data {
            let text = String(decoding: game(version: version), as: UTF8.self)
            return Data(
                text.replacingOccurrences(of: "<shopListing>", with: "<shopListing><icon src='shop.png'/>").utf8)
        }
        var pinned = try files()
        pinned["Games/Sun/cartridge.xml"] = listing("1")
        pinned["Games/Sun/shop.png"] = art
        let head = ["Games/Sun/cartridge.xml": listing("2"), "Games/Sun/shop.png": art]
        let downloads = Downloads()
        let api = try client(pinned: pinned, head: head, branch: tip, downloads: downloads)
        let result = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(result.cover == art && result.package.icon == art)
        #expect(result.package.cost.pixels == 4)
        #expect(await downloads.paths.filter { $0.contains(".png") } == ["/contents/Games/Sun/shop.png?ref=" + pin])

        let next = try image(0.91)
        let inline = "<icon encoding='base64'>" + next.base64EncodedString() + "</icon>"
        let html = String(decoding: game(version: "3"), as: UTF8.self)
            .replacingOccurrences(of: "<icon src=\"cover.png\"/>", with: inline)
        let api2 = try client(pinned: pinned, head: ["Games/Sun/cartridge.xml": Data(html.utf8)], branch: later)
        let updated = try await ShopPreview.load(item, in: root, client: api2, details: false)
        #expect(updated.cover == next && updated.package.icon == art && updated.package.info.version == "1")
        #expect(updated.package.cost.pixels == 8)
    }

    @Test func cancelledOrInvalidDetailsLeaveTheSmallCardInPlace() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry()
        var pinned = try files()
        let api = try client(pinned: pinned, cancelAt: "log.html")
        let first = try await ShopPreview.load(item, in: root, client: api, details: false)
        await #expect(throws: CancellationError.self) {
            try await ShopPreview.load(item, in: root, client: api, details: true)
        }
        pinned["Games/Sun/moon.png"] = Data("<p>Not a screenshot</p>".utf8)
        let broken = try client(pinned: pinned)
        await #expect(throws: CartridgeError.self) {
            try await ShopPreview.load(item, in: root, client: broken, details: true)
        }
        #expect(try ShopPreview.cached(item, in: root, details: true) == nil)
        #expect(try ShopPreview.cached(item, in: root, details: false)?.date == first.date)
    }

    @Test func lazyCardsKeepReviewedMetadataAndLoadSafeDetailsOnDemand() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry()
        let pinned = try files()
        let fresh = try image(1)
        let head = ["Games/Sun/cartridge.xml": game(version: "2"), "Games/Sun/cover.png": fresh]
        let downloads = Downloads()
        let api = try client(pinned: pinned, head: head, branch: tip, downloads: downloads)
        #expect(try ShopPreview.cached(item, in: root, details: false) == nil)
        let small = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(small.release.revision.commit == pin && small.package.info.version == "1")
        #expect(small.package.players == nil && small.package.hasDeveloperLog)
        #expect(small.cover == fresh && small.package.icon == pinned["Games/Sun/cover.png"])
        #expect(small.screenshots.isEmpty && small.log == nil && small.detailsDate == nil)
        #expect(await downloads.paths.allSatisfy { $0.contains("cartridge.xml") || $0.contains("cover.png") })
        #expect(try ShopPreview.cached(item, in: root, details: true) == nil)
        let large = try await ShopPreview.load(item, in: root, client: api, details: true)
        #expect(large.screenshots.count == 2)
        #expect(large.screenshots.first == pinned["Games/Sun/sun.png"])
        #expect(large.screenshots.last == pinned["Games/Sun/moon.png"])
        #expect(large.captions == ["Sunrise", "Moonlight"])
        #expect(large.log == "Launch Better & brighter.")
        #expect(large.package.cost.pixels == 16)
        #expect(await !downloads.paths.contains { $0.contains("play @2") || $0.contains("gallery") })
        let offline = try #require(try ShopPreview.cached(item, in: root, details: true))
        #expect(offline.release == small.release && offline.cover == fresh)
        #expect(offline.log == large.log && offline.screenshots == large.screenshots)
        #expect(offline.date == large.date && offline.detailsDate == large.detailsDate)
        #expect(try ShopPreview.cached(item, in: root, details: false)?.screenshots.isEmpty == true)
        #expect(try ShopPreview.cached(entry(revision: tip), in: root, details: false) == nil)
        #expect(try ShopPreview.cached(entry(id: "example.other"), in: root, details: false) == nil)

        let update = try image(0.75)
        let newer = ["Games/Sun/cartridge.xml": game(version: "3"), "Games/Sun/cover.png": update]
        let api2 = try client(pinned: pinned, head: newer, branch: later)
        let cover = try await ShopPreview.load(item, in: root, client: api2, details: false)
        let merged = try large.refreshingCover(cover)
        #expect(merged.cover == update && merged.package.info.version == "1")
        #expect(merged.detailsDate == large.detailsDate && merged.screenshots == large.screenshots)
        #expect(merged.package.cost.pixels == 16)
        #expect(merged.package.cost.media == large.package.cost.media - fresh.count + update.count)
        let candidate = try await ShopPreview.load(
            entry(revision: tip), in: root,
            client: client(pinned: pinned, head: pinned, branch: tip), details: false)
        #expect(throws: CartridgeError.self) { try merged.refreshingCover(candidate) }
        #expect(try ShopPreview.cached(item, in: root, details: true)?.cover == update)
    }

    @Test func curatedRepositoryFramesUseTheReviewedRootAndKeepThePackageFacts() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let frames = """
            <screenshot src="gallery/dusk.png" caption="Dusk"/>
            <screenshot src="gallery/showcase.png" caption="Morning"/>
            """
        let display = """
            <description>Watch the horizon.</description><genre>Exploration</genre>
            <screenshots source="repository">\(frames)</screenshots>
            """
        var shop = try catalog(display, in: root)
        let item = try #require(shop.entries.first)
        let manifest = Data(
            """
            <cartridge schema="1" id="example.sun">
              <title>Sun</title><developer>Sky</developer><version>1</version>
              <description>Find the stars.</description><genre>Puzzle</genre>
              <players min="1" max="3"/><minimumTeleOSVersion>2.1</minimumTeleOSVersion>
              <runtime type="web" root="site" entry="play @2.html" network="https"/>
              <icon src="cover.png"/>
              <shopListing>
                <minimumAge>7</minimumAge><screenshot src="sun.png" caption="Sunrise"/>
                <screenshot src="moon.png" caption="Moonlight"/>
              </shopListing>
            </cartridge>
            """.utf8)
        var pinned = try files()
        pinned["Games/Sun/cartridge.xml"] = manifest
        let dusk = try image(0.45)
        pinned["gallery/dusk.png"] = dusk
        let morning = try #require(pinned["gallery/showcase.png"])
        let head = [
            "Games/Sun/cartridge.xml": game(version: "2"), "Games/Sun/cover.png": try image(1),
            "gallery/dusk.png": morning, "gallery/showcase.png": dusk,
        ]
        let downloads = Downloads()
        let api = try client(pinned: pinned, head: head, branch: tip, downloads: downloads)
        let card = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(card.screenshots.isEmpty && card.detailsDate == nil)
        #expect(await !downloads.paths.contains { $0.contains("gallery/") })
        let details = try await ShopPreview.load(item, in: root, client: api, details: true)
        let paths = await downloads.paths
        #expect(
            paths.filter { $0.contains("gallery/") } == [
                "/contents/gallery/dusk.png?ref=\(pin)", "/contents/gallery/showcase.png?ref=\(pin)",
            ])
        #expect(!paths.contains { $0.contains("/sun.png") || $0.contains("/moon.png") })
        #expect(details.screenshots == [dusk, morning] && details.captions == ["Dusk", "Morning"])
        #expect(details.release.revision.commit == pin && details.cover == head["Games/Sun/cover.png"])
        #expect(try details.package.info == ReleaseInfo(kind: .game, data: manifest))
        #expect(details.package.developer == "Sky" && details.package.players == (1...3))
        #expect(details.package.info.allowsHTTPS && details.package.info.minimumTeleOSVersion == "2.1")
        #expect(details.package.info.shopListing?.minimumAge == 7)
        #expect(details.package.summary == "Find the stars." && details.package.genre == "Puzzle")
        let offline = try #require(try ShopPreview.cached(item, in: root, details: true))
        try shop.attach(offline.package, release: offline.release, to: item.id)
        let accepted = try #require(shop.entries.first)
        #expect(accepted.pictures == [dusk, morning] && accepted.captions == ["Dusk", "Morning"])
        #expect(accepted.summary == "Watch the horizon." && accepted.genre == "Exploration")

        // Identical paths have different meanings as legacy fallback previews.
        let legacy = frames.replacingOccurrences(of: "screenshot ", with: "preview ")
        let fallback = try #require(try catalog(legacy, in: root).entries.first)
        #expect(try ShopPreview.cached(fallback, in: root, details: true) == nil)
        let inherited = try await ShopPreview.load(fallback, in: root, client: api, details: true)
        #expect(inherited.captions == ["Sunrise", "Moonlight"] && inherited.release == details.release)
        #expect(throws: CartridgeError.self) { try details.refreshingCover(inherited) }
        #expect(try ShopPreview.cached(item, in: root, details: true)?.screenshots == [dusk, morning])
    }

    @Test func shopArtworkSurvivesWarmupAndOfflineDetailsWithoutRequestingHiddenMedia() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let poster = try image(0.5)
        let still = try image(0.6)
        try poster.write(to: root.appendingPathComponent("poster.png"))
        try still.write(to: root.appendingPathComponent("still.png"))
        let cover = #"<cover src="poster.png" mode="override"/>"#
        let screens = #"<screenshots><screenshot src="still.png" caption="On the hill"/></screenshots>"#
        var shop = try catalog(cover + screens, in: root)
        let item = try #require(shop.entries.first)
        #expect(item.package == nil && item.presentation.resolvedCover(nil) == poster)
        #expect(item.pictures == [still] && item.captions == ["On the hill"])
        let downloads = Downloads()
        let pinned = try files()
        let head = ["Games/Sun/cartridge.xml": game(version: "2"), "Games/Sun/cover.png": try image(1)]
        let api = try client(pinned: pinned, head: head, branch: tip, downloads: downloads)
        let card = try await ShopPreview.load(item, in: root, client: api, details: false)
        try shop.attach(card.package, release: card.release, to: item.id)
        #expect(shop.entries.first?.pictures == [still])
        let details = try await ShopPreview.load(item, in: root, client: api, details: true)
        #expect(details.screenshots.isEmpty && details.captions.isEmpty)
        #expect(details.log == "Launch Better & brighter.")
        #expect(details.package.icon == pinned["Games/Sun/cover.png"] && details.package.cost.pixels == 4)
        // The package icon is validated at the pin. No newer branch media or game screenshots are needed.
        let paths = await downloads.paths
        #expect(paths.allSatisfy { $0.hasSuffix("?ref=\(pin)") })
        #expect(paths.filter { $0.contains(".png") } == ["/contents/Games/Sun/cover.png?ref=\(pin)"])
        let fallback = try #require(try catalog(#"<cover src="poster.png"/>"# + screens, in: root).entries.first)
        let inherited = try #require(try catalog(cover, in: root).entries.first)
        for other in [fallback, inherited] {
            #expect(try ShopPreview.cached(other, in: root, details: false) == nil)
        }

        // Shop bytes live in the catalog. Reusing the package cache must not restore old artwork.
        let updated = try image(0.8)
        try updated.write(to: root.appendingPathComponent("still.png"))
        var reopened = try catalog(cover + screens.replacingOccurrences(of: "hill", with: "beach"), in: root)
        let next = try #require(reopened.entries.first)
        let offline = try #require(try ShopPreview.cached(next, in: root, details: true))
        try reopened.attach(offline.package, release: offline.release, to: next.id)
        let accepted = try #require(reopened.entries.first)
        #expect(accepted.presentation.resolvedCover(offline.cover) == poster)
        #expect(accepted.pictures == [updated] && accepted.captions == ["On the beach"])
        #expect(item.pictures == [still] && offline.log == details.log)
    }

    @Test func fallbackCoverYieldsToVerifiedDeveloperArtAndKeepsItOffline() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let poster = try image(0.6)
        try poster.write(to: root.appendingPathComponent("poster.png"))
        let item = try #require(try catalog(#"<cover src="poster.png"/>"#, in: root).entries.first)
        var pinned = try files()
        pinned["Games/Sun/cartridge.xml"] = game(icon: false)
        pinned["Games/Sun/cover.png"] = nil
        let first = try await ShopPreview.load(item, in: root, client: client(pinned: pinned), details: false)
        #expect(first.cover == nil && item.presentation.resolvedCover(first.cover) == poster)
        let fresh = try image(1)
        let head = ["Games/Sun/cartridge.xml": game(version: "2"), "Games/Sun/cover.png": fresh]
        let api = try client(pinned: pinned, head: head, branch: tip)
        let next = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(item.presentation.resolvedCover(next.cover) == fresh)
        #expect(next.release == first.release && next.package.icon == nil)
        let offline = try #require(try ShopPreview.cached(item, in: root, details: false))
        #expect(offline.release == first.release && item.presentation.resolvedCover(offline.cover) == fresh)
    }

    @Test func invalidNewCoverOrFailedRefreshRetainsPreviousArtworkAndPin() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry()
        let pinned = try files(screenshots: false)
        let good = try image(1)
        let head = ["Games/Sun/cartridge.xml": game(version: "2"), "Games/Sun/cover.png": good]
        let prior = try await ShopPreview.load(
            item, in: root, client: client(pinned: pinned, head: head, branch: tip), details: true)
        #expect(prior.captions == ["Gallery"] && prior.screenshots.first == pinned["gallery/showcase.png"])
        #expect(prior.package.cost.pixels == 12)
        for replacement in [
            ["Games/Sun/cartridge.xml": game(version: "3"), "Games/Sun/cover.png": Data("bad".utf8)],
            ["Games/Sun/cartridge.xml": game(id: "example.fake"), "Games/Sun/cover.png": try image(0.4)],
        ] {
            let api = try client(pinned: pinned, head: replacement, branch: later)
            let result = try await ShopPreview.load(item, in: root, client: api, details: false)
            #expect(result.cover == good && result.date == prior.date)
        }
        let offline = GitHubClient { _, _ in throw URLError(.notConnectedToInternet) }
        var missing = pinned
        missing["Games/Sun/site/play @2.html"] = nil
        var wrong = pinned
        wrong["Games/Sun/cartridge.xml"] = game(id: "example.different")
        for api in [
            offline, try client(pinned: pinned, owner: 99), try client(pinned: missing), try client(pinned: wrong),
        ] {
            await #expect(throws: CartridgeError.self) {
                try await ShopPreview.load(item, in: root, client: api, details: false)
            }
        }
        let retained = try #require(try ShopPreview.cached(item, in: root, details: true))
        #expect(retained.release == prior.release && retained.cover == good)
        #expect(retained.detailsDate == prior.detailsDate && retained.screenshots == prior.screenshots)
    }

    @Test func controllerWithoutAPinUsesTheDevelopersChannelAndNeedsNoGameFiles() async throws {
        let root = try cache()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try ShopEntry(
            XMLElement(
                xmlString: """
                    <controller><repository>https://github.com/example/sun</repository></controller>
                    """))
        let xml = """
            <controller schema="1" id="example.pad" version="1" name="Sun" driver="gamecontroller" layout="standard">
              <match vendor="Sun"/>
              <shopListing><developer>Sea</developer><icon src="pad.png"/></shopListing>
            </controller>
            """
        let pad = try image(0.3)
        let api = try client(pinned: ["Controller.xml": Data(xml.utf8), "pad.png": pad])
        let preview = try await ShopPreview.load(item, in: root, client: api, details: true)
        #expect(preview.package.developer == "Sea" && preview.release.info.id == "example.pad")
        #expect(preview.cover == pad && preview.screenshots.isEmpty && preview.log == nil)
        #expect(try ShopPreview.cached(item, in: root, details: true)?.cover == pad)
        var recognized = item
        recognized.expectedID = "example.pad"
        #expect(try ShopPreview.cached(recognized, in: root, details: true)?.cover == pad)
        recognized.expectedID = "example.other"
        #expect(try ShopPreview.cached(recognized, in: root, details: true) == nil)
    }

    @Test func damagedOrLinkedCacheCannotLoadOrRedirectWrites() async throws {
        let root = try cache()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let item = try entry()
        let api = try client(pinned: files())
        _ = try await ShopPreview.load(item, in: root, client: api, details: false)
        let folder = root.appendingPathComponent("Previews-v1")
        let card = try #require(try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        var bytes = try Data(contentsOf: card)
        bytes[9] ^= 1
        try bytes.write(to: card)
        #expect(throws: CartridgeError.self) { try ShopPreview.cached(item, in: root, details: false) }
        let protected = root.appendingPathComponent("protected")
        try fm.moveItem(at: card, to: protected)
        try fm.createSymbolicLink(at: card, withDestinationURL: protected)
        #expect(throws: CartridgeError.self) { try ShopPreview.cached(item, in: root, details: false) }
        await #expect(throws: CartridgeError.self) {
            try await ShopPreview.load(item, in: root, client: api, details: false)
        }
        #expect(try Data(contentsOf: protected) == bytes)
        try fm.removeItem(at: card)
        try fm.linkItem(at: protected, to: card)
        #expect(throws: CartridgeError.self) { try ShopPreview.cached(item, in: root, details: false) }
        let linked = root.appendingPathComponent("redirect")
        try fm.createSymbolicLink(at: linked, withDestinationURL: root)
        #expect(throws: CartridgeError.self) { try ShopPreview.cached(item, in: linked, details: false) }
    }

    @Test func cacheCapsProtectCurrentPreviewAndLeaveUnrelatedNamesAlone() async throws {
        let root = try cache()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let item = try entry()
        let api = try client(pinned: files())
        let original = try await ShopPreview.load(item, in: root, client: api, details: true)
        let folder = root.appendingPathComponent("Previews-v1")
        func entries() throws -> [URL] {
            try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        }
        let card = try #require(try entries().first(where: { $0.pathExtension == "card" }))
        let other = folder.appendingPathComponent("unrelated")
        try fm.copyItem(at: card, to: other)
        for i in 0..<256 {
            let name = ReleaseInfo.hash(Data("slot \(i)".utf8)) + ".card"
            try fm.copyItem(at: card, to: folder.appendingPathComponent(name))
        }
        _ = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(try entries().count == 257)
        // Sparse files exercise the byte cap without writing 136 MiB.
        let large = try entries().filter { $0 != other && $0 != card && $0.pathExtension == "card" }.prefix(8)
        for url in large {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: 17 * 1_048_576)
            try handle.close()
        }
        _ = try await ShopPreview.load(item, in: root, client: api, details: false)
        #expect(large.filter { fm.fileExists(atPath: $0.path) }.count <= 7)
        #expect(fm.fileExists(atPath: other.path))
        #expect(try ShopPreview.cached(item, in: root, details: true)?.screenshots == original.screenshots)
    }
}
