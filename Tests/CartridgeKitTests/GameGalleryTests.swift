import Foundation
import Testing

@testable import CartridgeKit

private let shops = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Shops", isDirectory: true)
private let seed = GameGallery.seed
private let later = String(repeating: "a", count: 40)
private let latest = String(repeating: "b", count: 40)
private let identity = "<identity owner='52' repository='209'/>"
private let pin = "<commit>\(later)</commit>"
private let game = """
    <cartridge id='example.demo'><repository>https://github.com/example/first</repository>\(identity)\(pin)</cartridge>
    """
private let manifest = """
    <cartridge schema="1" id="example.demo"><title>Demo</title><version>1.0</version>
      <runtime type="web"/><shopListing><minimumAge>7</minimumAge></shopListing>
    </cartridge>
    """

private final class GalleryFolder {
    let root: URL

    init() throws {
        let temp = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        root = URL(fileURLWithPath: temp, isDirectory: true).appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func catalog(
        _ items: String = game, version: String = "2", id: String = "org.teleos.game-gallery",
        publisher: String = "TeleOS", policy: String = "version"
    ) throws -> ShopCatalog {
        let xml = """
            <shop format="1"><id>\(id)</id><name>TeleOS Game Gallery</name><publisher>\(publisher)</publisher>
            <version>\(version)</version><description>Games</description><updatePolicy>\(policy)</updatePolicy>
            <collection name="Featured">\(items)</collection></shop>
            """
        try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
        return try ShopCatalog(at: root)
    }
}

struct GameGalleryTests {
    private func revision(
        _ commit: String = later, source: GitHubSource = seed.revision.source, owner: Int64 = seed.ownerID,
        repository: Int64 = seed.repositoryID, branch: String = "main", tag: PublishedTag? = nil
    ) throws -> ShopRevision {
        try ShopRevision(
            ownerID: owner, repositoryID: repository,
            revision: GitRevision(source: source, branch: branch, commit: commit), tag: tag)
    }

    @Test func bundledGalleryIsAvailableOfflineWithReviewedPinsAndNoResolvedPackages() throws {
        let bundled = try GameGallery.bundled(in: shops)
        #expect(bundled.reviewed == seed && GameGallery.recognizes(bundled.reviewed))
        #expect(seed.revision.source.url == "https://github.com/someone-in-texas/TeleOS-Game-Gallery")
        #expect(seed.ownerID == 225_304_264 && seed.repositoryID == 1_504_715_970)
        #expect(seed.revision.branch == "main" && seed.tag == nil)
        #expect(bundled.catalog.id == "org.teleos.game-gallery" && bundled.catalog.updatePolicy == .version)
        #expect(
            bundled.catalog.entries.map(\.packageID) == [
                "games.soccer-breaker", "games.lantern-isles", "teleos.comet-run", "games.splitstone",
                "games.sustain",
            ])
        #expect(bundled.arrivals.isEmpty)
        let notice = try String(contentsOf: bundled.catalog.root.appendingPathComponent("NOTICE"), encoding: .utf8)
        for entry in bundled.catalog.entries {
            #expect(entry.access == nil && entry.release == nil && entry.package == nil)
            #expect(entry.identity != nil && entry.previews.isEmpty)
            #expect(entry.genre != nil && entry.summary != nil)
            #expect(entry.presentation.cover?.mode == .fallback && entry.presentation.artwork != nil)
            #expect(entry.captions.count == (entry.packageID == "games.soccer-breaker" ? 6 : 4))
            if entry.packageID == "games.sustain" {
                #expect(entry.pictures.count == 4 && entry.presentation.screenshots?.source == .shop)
            } else {
                #expect(entry.pictures.isEmpty && entry.presentation.screenshots?.source == .repository)
            }
            let channel = try #require(try bundled.pin(for: entry))
            #expect(channel.shopKey == seed.sourceKey && channel.commit == entry.commit)
            #expect(channel.subdirectory == entry.subdirectory)
            guard case .repository(let repo) = entry.source else {
                Issue.record("The Gallery needs an independent source for every listing.")
                continue
            }
            #expect(
                notice.contains(repo.url + "/blob/" + channel.commit + "/")
                    || notice.contains(repo.url + "/tree/" + channel.commit))
            if entry.packageID == CometRelease.id {
                #expect(channel.subdirectory == nil)
                #expect(repo.matches(CometRelease.source))
                #expect(channel.commit == CometRelease.bundled.commit)
            }
        }
    }

    @Test func onlyTheExactFormerSeedMigratesOfflineAndKeepsUnseenGames() throws {
        let current = try GameGallery.bundled(in: shops)
        let encoded = try JSONEncoder().encode(current.record)
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let first = current.catalog.entries[0].id
        object["visited"] = current.catalog.entries.dropFirst().map(\.id)
        object["version"] = "1.0.0"
        object["digest"] = "d2bf3b8644411cae91eb0fe1abe5a0ab747e095c093adb5e01844bfbe0d026f8"
        func restore(_ commit: String) throws -> ShopSubscription? {
            let reviewed = try JSONEncoder().encode(revision(commit))
            object["reviewed"] = try JSONSerialization.jsonObject(with: reviewed)
            let record = try JSONDecoder().decode(
                ShopSubscription.Record.self, from: JSONSerialization.data(withJSONObject: object))
            return try GameGallery.restore(record, in: shops)
        }
        let original = "8fc13f4f562d5efe2e1ae9e27205c29733e0fff3"
        let upgraded = try #require(try restore(original))
        #expect(upgraded.reviewed == seed)
        #expect(upgraded.arrivals.map(\.id) == [first])
        #expect(upgraded.catalog.version == "1.2.3")
        #expect(try GameGallery.restore(upgraded.record, in: shops)?.arrivals.map(\.id) == [first])
        object["version"] = "1.1.0"
        object["digest"] = "85b35475c021d7ad96bdcddb387c5af02f51aa1ac8dff93d5c31a6c077f58ef1"
        let legacy = "68b0440d763733f66d3e31f004d6ea4168243fb9"
        let migrated = try #require(try restore(legacy))
        #expect(migrated.arrivals.map(\.packageID) == ["games.soccer-breaker"])
        #expect(try restore(original) == nil)
        #expect(try restore(later) == nil)
        object["version"] = "1.2.0"
        let former = "b787ae33de420c4ab0c47ee071278cb2bbbc7076"
        #expect(try restore(former) == nil)
        object["digest"] = "b318853b366a370960ce736dd330f2c5038328df0bacd34b69f634efacecc857"
        let updated = try #require(try restore(former))
        #expect(updated.reviewed == seed && updated.catalog.version == "1.2.3")
        #expect(updated.arrivals.map(\.id) == [first])
        #expect(try restore(legacy) == nil)
        #expect(try restore(original) == nil)
        object["version"] = "1.2.1"
        let last = "4be6c5bd381f4e9cb8ebd6fca56d5306b7027330"
        #expect(try restore(last) == nil)
        object["digest"] = "4d267e6694464052a7719f3bf71b7255686cd6e75290cc682ef496fb2d197608"
        let refreshed = try #require(try restore(last))
        #expect(refreshed.reviewed == seed && refreshed.catalog.version == "1.2.3")
        #expect(refreshed.arrivals.map(\.id) == [first])
        object["version"] = "1.2.2"
        let previous = "1a9021fcd656c63bcdce39b9383766e200dcd0e9"
        #expect(try restore(previous) == nil)
        object["digest"] = "332a852eb11746e38283e3b41b862992fca617e25747386c969a12cda69862f6"
        let latest = try #require(try restore(previous))
        #expect(latest.reviewed == seed && latest.catalog.version == "1.2.3")
        #expect(latest.arrivals.map(\.id) == [first])
        #expect(try restore(last) == nil)
        object["version"] = "1.0.0"
        object["digest"] = String(repeating: "c", count: 64)
        #expect(try restore(original) == nil)
    }

    @Test func missingOrSubstitutedBundleFilesCannotInheritTheReviewedRevision() throws {
        let folder = try GalleryFolder()
        let copy = folder.root.appendingPathComponent(GameGallery.folder)
        let fm = FileManager.default
        try fm.copyItem(at: shops.appendingPathComponent(GameGallery.folder), to: copy)
        let alternate = shops.appendingPathComponent("Orbit Arcade/assets")
        for (file, replacement) in [
            ("assets/teleos.png", "orbit.png"), ("assets/rings.webp", "sky.webp"),
            ("assets/soccer-breaker.webp", "sky.webp"), ("assets/sustain.webp", "sky.webp"),
            ("assets/sustain-motel.webp", "sky.webp"),
            ("assets/starlane.mp3", "moonglow.mp3"), (ShopCatalog.manifest, ""),
        ] {
            let target = copy.appendingPathComponent(file)
            let original = try Data(contentsOf: target)
            try fm.removeItem(at: target)
            #expect(throws: CartridgeError.self, "Missing \(file)") { try GameGallery.bundled(in: folder.root) }
            let substitute =
                try replacement.isEmpty
                ? original + Data([10]) : Data(contentsOf: alternate.appendingPathComponent(replacement))
            try substitute.write(to: target)
            // The substitute is a valid file. Its bytes differ from the reviewed bundle.
            _ = try ShopCatalog(at: copy)
            #expect(throws: CartridgeError.self, "Changed \(file)") { try GameGallery.bundled(in: folder.root) }
            try original.write(to: target)
        }
        #expect(try GameGallery.bundled(in: folder.root).reviewed == seed)
    }

    @Test func aCopyOfTheCatalogNeverConfersABadgeOrReservesItsName() throws {
        let folder = try GalleryFolder()
        let catalog = try folder.catalog()
        let alias = try GitHubSource(GameGallery.address.lowercased() + ".git/")
        #expect(GameGallery.recognizes(alias))
        #expect(try GameGallery.recognizes(revision(source: alias)))
        let local = try ShopSubscription(catalog)
        #expect(!GameGallery.recognizes(local.reviewed))
        let copy = try GitHubSource("https://github.com/example/TeleOS-Game-Gallery")
        let independent = try ShopSubscription(catalog, reviewed: revision(source: copy))
        #expect(!GameGallery.recognizes(copy) && !GameGallery.recognizes(independent.reviewed))
        for spoof in try [
            revision(owner: 52), revision(repository: 209), revision(branch: "other"),
            revision(tag: PublishedTag(name: "v2", commit: later)),
        ] {
            #expect(!GameGallery.recognizes(spoof))
            #expect(throws: CartridgeError.self) { try ShopSubscription(catalog, reviewed: spoof) }
        }
    }

    @Test func onlyFreePinnedSourcesMayEnterOrRefreshTheOfficialCatalog() throws {
        let folder = try GalleryFolder()
        let pad = """
            <controller id="example.pad"><repository>https://github.com/example/second</repository>
            <identity owner="52" repository="210"/>\(pin)</controller>
            """
        let approved = try folder.catalog(game + pad, version: "1")
        var shop = try ShopSubscription(approved, reviewed: seed)
        let next = try revision()
        let local = folder.root.appendingPathComponent("Game", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: false)
        try Data(manifest.utf8).write(to: local.appendingPathComponent("cartridge.xml"))
        try Data("Demo".utf8).write(to: local.appendingPathComponent("index.html"))
        var invalid = try [
            folder.catalog(game.replacingOccurrences(of: pin, with: "")),
            folder.catalog(game.replacingOccurrences(of: identity, with: "")),
            folder.catalog(game.replacingOccurrences(of: " id='example.demo'", with: "")),
            folder.catalog("<cartridge><folder>Game</folder></cartridge>"),
            folder.catalog(id: "example.gallery"), folder.catalog(publisher: "Example"),
            folder.catalog(policy: "commit"),
        ]
        let independent = try revision(source: GitHubSource("https://github.com/example/first"))
        for reason in ["age-check", "account", "purchase"] {
            let gate = "<access type='\(reason)' url='https://store.example/check'/>"
            let gated = try folder.catalog(game + pad.replacingOccurrences(of: pin, with: pin + gate))
            let other = try ShopSubscription(gated, reviewed: independent)
            #expect(other.catalog.entries.last?.access?.purpose.rawValue == reason)
            #expect(!GameGallery.recognizes(other.reviewed))
            invalid.append(gated)
        }
        for candidate in invalid {
            #expect(throws: CartridgeError.self) { try ShopSubscription(candidate, reviewed: next) }
            #expect(throws: CartridgeError.self) { try shop.refresh(candidate, reviewed: next) }
            #expect(throws: CartridgeError.self) { try shop.record.recovering(candidate, reviewed: next) }
        }
        #expect(shop.reviewed == seed && shop.catalog.manifestDigest == approved.manifestDigest)
        #expect(try shop.refresh(folder.catalog(game + pad), reviewed: next))
    }

    private actor Requests {
        var paths: [String] = []
        func record(_ path: String) { paths.append(path) }
    }

    /// Respond only to exact GitHub routes. No credentials, listeners or URLSession.
    private func api(
        _ remote: ShopRevision = seed, renamed: String? = nil,
        visibility: String = #""private":false,"visibility":"public""#,
        ancestor: String? = nil, status: String = "behind", packageAt: String? = nil, calls: Requests = Requests()
    ) -> GitHubClient {
        let repo = remote.revision.source.slug
        let visibilityFields = visibility.isEmpty ? "" : "," + visibility
        let branch = remote.revision.branch
        let tip = remote.revision.commit
        let commit = packageAt ?? tip
        let package = Data(manifest.utf8)
        let tree = String(repeating: "c", count: 40)
        let root = "https://api.github.com/repos/" + repo
        let routes = [
            "": """
            {"id":\(remote.repositoryID),"owner":{"id":\(remote.ownerID)},"full_name":"\(renamed ?? repo)",
            "default_branch":"\(branch)","disabled":false\(visibilityFields)}
            """,
            "/git/ref/heads/" + branch: """
            {"ref":"refs/heads/\(branch)","object":{"type":"commit","sha":"\(tip)"}}
            """,
            "/compare/\(tip)...\(ancestor ?? tip)?per_page=1": """
            {"status":"\(status)","ahead_by":0,"behind_by":1,"base_commit":{"sha":"\(tip)"},
             "merge_base_commit":{"sha":"\(ancestor ?? tip)"}}
            """,
            "/git/commits/" + commit: """
            {"sha":"\(commit)","tree":{"sha":"\(tree)"}}
            """,
            "/git/trees/\(tree)?recursive=1": """
            {"sha":"\(tree)","truncated":false,"tree":[{"type":"blob","path":"cartridge.xml",
             "mode":"100644","size":\(package.count),"sha":"\(GitHubClient.blobID(package))"}]}
            """,
            "/contents/cartridge.xml?ref=" + commit: manifest,
        ]
        return GitHubClient(token: "fixture") { request, _ in
            let url = try #require(request.url?.absoluteString)
            #expect(url.hasPrefix(root))
            let path = String(url.dropFirst(root.count))
            await calls.record(path)
            let response = try #require(routes[path], "Unexpected fixture route \(path)")
            return Data(response.utf8)
        }
    }

    @Test func addingOrReaddingTheGalleryChecksPublicOriginAndShippedHistory() async throws {
        let source = seed.revision.source
        let current = try await api().shopRevision(source: source)
        #expect(current.revision == seed)
        for changed in try [
            revision(seed.revision.commit, owner: 52), revision(seed.revision.commit, repository: 209),
            revision(seed.revision.commit, branch: "next"),
        ] {
            await #expect(throws: CartridgeError.self) { try await api(changed).shopRevision(source: source) }
        }
        await #expect(throws: CartridgeError.self) {
            try await api(renamed: "example/relocated").shopRevision(source: source)
        }
        for policy in [UpdatePolicy.commit, .release] {
            await #expect(throws: CartridgeError.self) {
                try await api().shopRevision(source: source, policy: policy)
            }
        }
        let newer = try revision()
        let calls = Requests()
        let first = api(newer, ancestor: seed.revision.commit, calls: calls)
        let result = try await first.shopRevision(source: source)
        #expect(result.revision == newer)
        #expect(await calls.paths.last == "/compare/\(later)...\(seed.revision.commit)?per_page=1")
        await #expect(throws: CartridgeError.self) {
            try await api(newer, ancestor: seed.revision.commit, status: "diverged").shopRevision(source: source)
        }

        // A subsequent check must descend from the accepted update, even
        // when another tip could descend directly from the bundled revision.
        let updated = try revision(latest)
        let next = try await api(updated, ancestor: later).shopRevision(source: source, previous: newer)
        #expect(next.revision == updated)
        await #expect(throws: CartridgeError.self) {
            try await api(updated, ancestor: later, status: "ahead").shopRevision(source: source, previous: newer)
        }
    }

    @Test func privateOrUnconfirmedSourcesCannotUseTheOfficialChannel() async throws {
        let source = try GitHubSource("https://github.com/example/first")
        let package = try revision(source: source, owner: 52, repository: 209)
        for flags in [
            "", #""visibility":"public""#, #""private":true"#,
            #""private":true,"visibility":"public""#, #""private":false,"visibility":"internal""#,
        ] {
            await #expect(throws: CartridgeError.self) {
                try await api(visibility: flags).shopRevision(source: seed.revision.source)
            }
            let calls = Requests()
            let independent = api(package, visibility: flags, calls: calls)
            let restricted = independent.requiringPublicSources()
            await #expect(throws: CartridgeError.self) {
                try await restricted.pinnedPackage(source: source, commit: later, kind: .game)
            }
            #expect(await calls.paths == [""])
            let ordinary = try await independent.shopRevision(source: source)
            #expect(ordinary.revision == package && !GameGallery.recognizes(ordinary.revision))
            let ownPin = try ShopPin(shopKey: ordinary.revision.sourceKey, commit: later)
            let allowed = try await independent.scoped(to: ownPin).pinnedPackage(
                source: source, commit: later, kind: .game)
            #expect(allowed.revision == package.revision)
        }
    }

    @Test func publicPackageRetainsItsReviewedCommitAndAdvisoryAgeAsTheBranchMoves() async throws {
        let folder = try GalleryFolder()
        let source = try GitHubSource("https://github.com/example/first")
        let current = try revision(latest, source: source, owner: 52, repository: 209)
        let client = api(current, ancestor: later, packageAt: later).requiringPublicSources()
        let release = try await client.pinnedPackage(source: source, commit: later, kind: .game)
        #expect(release.revision.commit == later && release.info.shopListing?.minimumAge == 7)
        var shop = try ShopSubscription(folder.catalog(), reviewed: seed)
        let entry = try #require(shop.catalog.entries.first)
        let bytes = ShopResources.Preview(blobs: ["cartridge.xml": Data(manifest.utf8)], html: ["index.html"])
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: bytes))
        let wrong = GitHubRelease(repositoryID: 210, ownerID: 52, revision: release.revision, info: release.info)
        #expect(throws: CartridgeError.self) { try shop.attach(package, release: wrong, to: entry.id) }
        try shop.attach(package, release: release, to: entry.id)
        #expect(shop.catalog.entries.first?.release?.revision.commit == entry.commit)
        #expect(shop.catalog.entries.first?.access == nil)
    }

    @Test func startupReuseRechecksIdentityAndTipBeforeSkippingTheTree() async throws {
        let folder = try GalleryFolder()
        let cache = folder.root.appendingPathComponent("Empty cache")
        let accepted = try GameGallery.bundled(in: shops)
        let source = seed.revision.source
        func transfer(_ client: GitHubClient) -> ShopTransfer {
            var result = ShopTransfer(cache: cache, client: client)
            result.transfer = { _, _, _ in
                Issue.record("Unexpected Git transfer")
                throw CancellationError()
            }
            return result
        }
        let calls = Requests()
        let unchanged = try await transfer(api(calls: calls)).fetch(
            source: source, previous: seed, reusing: accepted)
        #expect(unchanged.revision == seed && unchanged.catalog.root == accepted.catalog.root)
        #expect(await calls.paths == ["", "/git/ref/heads/main"])
        for invalid in try [
            api(revision(seed.revision.commit, owner: 1)), api(revision(seed.revision.commit, repository: 2)),
            api(visibility: #""private":true"#),
        ] {
            await #expect(throws: CartridgeError.self) {
                try await transfer(invalid).fetch(source: source, previous: seed, reusing: accepted)
            }
        }
        // The newer commit's tree contains a game and no shop manifest.
        // It must reach validation instead of reusing the old snapshot.
        let advanced = api(try revision(), ancestor: seed.revision.commit, calls: calls)
        await #expect(throws: CartridgeError.self) {
            try await transfer(advanced).fetch(source: source, previous: seed, reusing: accepted)
        }
        #expect(await calls.paths.contains("/git/commits/" + later))
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    @Test func privateGalleryPinsStopAtMetadataDuringUpdateChecksAndFinalReview() async throws {
        let folder = try GalleryFolder()
        let root = folder.root.resolvingSymlinksInPath()
        let source = try GitHubSource("https://github.com/example/first")
        let remote = try revision(latest, source: source, owner: 52, repository: 209)
        let calls = Requests()
        let client = api(remote, visibility: #""private":true"#, calls: calls)
        let bytes = Data(manifest.utf8)
        try bytes.write(to: root.appendingPathComponent("cartridge.xml"))
        let info = try ReleaseInfo(kind: .game, data: bytes)
        let original = try GitHubRelease(
            repositoryID: 209, ownerID: 52, revision: GitRevision(source: source, branch: "main", commit: later),
            info: info)
        let prior = try ShopPin(shopKey: seed.sourceKey, commit: later, subdirectory: "Games/Demo")
        let next = try ShopPin(shopKey: seed.sourceKey, commit: latest, subdirectory: prior.subdirectory)
        let installed = try InstalledPackage(
            folder: root, kind: .game, receipt: InstallReceipt(original, pin: prior))
        await #expect(throws: CartridgeError.self) { try await client.checkedUpdate(for: installed, pin: next) }
        #expect(await calls.paths == [""])

        // Recheck a previously public package even if the caller supplies
        // an ordinary client with access to private repositories.
        let pads = ControllerCatalog(
            bundled: root.appendingPathComponent("Bundled"),
            personal: root.appendingPathComponent("MyControllers"))
        var installer = GitHubInstaller(client: client, personal: root, games: [], controllers: pads)
        installer.transfer = { _, _, _, _ in
            Issue.record("The private package reached staging")
            throw CancellationError()
        }
        let reviewed = GitHubRelease(repositoryID: 209, ownerID: 52, revision: remote.revision, info: info)
        await #expect(throws: CartridgeError.self) { try await installer.install(reviewed, pin: next) }
        #expect(await calls.paths == ["", ""])
        #expect(!FileManager.default.fileExists(atPath: installer.gamesFolder.path))
    }
}
