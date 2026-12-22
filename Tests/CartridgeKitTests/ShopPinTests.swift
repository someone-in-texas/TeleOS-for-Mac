import Foundation
import Testing

@testable import CartridgeKit

struct ShopPinTests {
    private let key = "github/31/54/main"

    /// Serve metadata for real disposable Git objects. No credentials, network
    /// or listener are involved. A repository can change between inspections.
    private actor Remote {
        let repo: GitCheckout
        let revision: GitRevision
        let tip: String
        let manifest: String
        let data: Data
        let tree: Data
        let transferOwner: Bool
        let tags: [String: String]
        var lookups = 0

        init(
            _ release: GitHubRelease, repo: GitCheckout, folder: String?, transferOwner: Bool,
            tags: [String: String]?
        ) throws {
            self.repo = repo
            revision = release.revision
            tip = try repo.revision().commit
            manifest = (folder.map { $0 + "/" } ?? "") + release.info.kind.manifest
            let commit = release.revision.commit
            data = try repo.git(["show", commit + ":" + manifest])
            self.transferOwner = transferOwner
            self.tags = tags ?? ["v1": commit, "v2": commit]
            let files = try repo.git(["ls-tree", "-rt", "-l", "-z", commit])
            let entries = files.split(separator: 0).map { row -> [String: Any] in
                let parts = String(decoding: row, as: UTF8.self).split(separator: "\t", maxSplits: 1)
                let meta = parts[0].split(separator: " ").map(String.init)
                var entry: [String: Any] = [
                    "mode": meta[0], "type": meta[1], "sha": meta[2], "path": String(parts[1]),
                ]
                if meta[1] == "blob" { entry["size"] = Int(meta[3]) }
                return entry
            }
            tree = try JSONSerialization.data(withJSONObject: ["sha": commit, "truncated": false, "tree": entries])
        }

        func response(_ request: URLRequest) throws -> Data {
            let url = try #require(request.url)
            let stem = "/repos/" + revision.source.slug
            let sha = revision.commit
            switch url.path {
            case stem:
                lookups += 1
                let owner = transferOwner && lookups > 1 ? 999 : 52
                return Data(
                    """
                    {"id":209,"owner":{"id":\(owner)},"full_name":"\(revision.source.slug)","default_branch":"main","disabled":false}
                    """.utf8)
            case stem + "/git/ref/heads/main":
                return Data(#"{"ref":"refs/heads/main","object":{"type":"commit","sha":"\#(tip)"}}"#.utf8)
            case stem + "/releases":
                return try JSONSerialization.data(
                    withJSONObject: tags.keys.sorted().map { name -> [String: Any] in
                        [
                            "tag_name": name, "draft": false, "prerelease": false,
                            "published_at": "2026-01-01T00:00:00Z",
                        ]
                    })
            case stem + "/git/ref/tags/v1", stem + "/git/ref/tags/v2":
                let tag = url.lastPathComponent
                let commit = try #require(tags[tag])
                return Data(#"{"ref":"refs/tags/\#(tag)","object":{"type":"commit","sha":"\#(commit)"}}"#.utf8)
            case let path where path.hasPrefix(stem + "/compare/"):
                let pair = url.lastPathComponent.components(separatedBy: "...")
                guard pair.count == 2, pair.allSatisfy(GitRevision.validCommit) else {
                    throw CartridgeError("Expected two full commits.")
                }
                let behind = (try? repo.git(["merge-base", "--is-ancestor", pair[1], pair[0]])) != nil
                return Data(
                    """
                    {"status":"\(behind ? "behind" : "ahead")","behind_by":1,"ahead_by":0,
                     "base_commit":{"sha":"\(pair[0])"},"merge_base_commit":{"sha":"\(pair[1])"}}
                    """.utf8)
            case stem + "/git/commits/" + sha:
                return Data(#"{"sha":"\#(sha)","tree":{"sha":"\#(sha)"}}"#.utf8)
            case stem + "/git/trees/" + sha: return tree
            case stem + "/contents/" + manifest:
                #expect(url.query == "ref=" + sha)
                return data
            default: throw CartridgeError("Unexpected pinned package request.")
            }
        }
    }

    private func installer(
        _ f: UpdateFixture, _ release: GitHubRelease, folder: String? = nil, transferOwner: Bool = false,
        tags: [String: String]? = nil
    ) throws -> GitHubInstaller {
        let repo = GitCheckout(f.checkout)
        let remote = try Remote(release, repo: repo, folder: folder, transferOwner: transferOwner, tags: tags)
        let client = GitHubClient { request, _ in try await remote.response(request) }
        var installer = GitHubInstaller(client: client, personal: f.personal, games: [], controllers: f.catalog)
        installer.transfer = try f.installer(release).transfer
        return installer
    }

    @Test func pinValidationAndOldReceiptCompatibility() throws {
        let sha = String(repeating: "a", count: 40)
        let pin = try ShopPin(shopKey: key, commit: sha, subdirectory: "Games/Test Game")
        #expect(try JSONDecoder().decode(ShopPin.self, from: JSONEncoder().encode(pin)) == pin)
        for bad in ["", " ", "key\nother", String(repeating: "a", count: 1025)] {
            #expect(throws: CartridgeError.self) { try ShopPin(shopKey: bad, commit: sha) }
        }
        for bad in ["", "abc", sha.uppercased(), String(repeating: "0", count: 40)] {
            #expect(throws: CartridgeError.self) { try ShopPin(shopKey: key, commit: bad) }
        }
        for bad in ["", ".", "../Games", "/tmp", "A/.git", "A//B", "A%2FB"] {
            let json = #"{"shopKey":"shop","commit":"\#(sha)","subdirectory":"\#(bad)"}"#
            #expect(throws: CartridgeError.self) { try JSONDecoder().decode(ShopPin.self, from: Data(json.utf8)) }
        }
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game(), "cartridge.xml")
        let original = InstallReceipt(try f.commit(repo))
        let data = try JSONEncoder().encode(original)
        #expect(!String(decoding: data, as: UTF8.self).contains("\"pin\""))
        #expect(try JSONDecoder().decode(InstallReceipt.self, from: data) == original)
    }

    @Test func trustedOfferInstallsAndUpdatesOnlyItsOriginalShopPin() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let folder = f.root.appendingPathComponent("Games")
        func offer(_ release: GitHubRelease, previous: InstalledPackage? = nil, owner: Int64 = 31) throws
            -> ShopGameOffer?
        {
            let xml = """
                <shop format="1"><id>example.games</id><name>Games</name><publisher>Example</publisher>
                <description>Games</description><version>1</version>
                <collection name="Arcade"><cartridge id="example.demo">
                <repository>\(f.source.url)</repository><commit>\(release.revision.commit)</commit>
                </cartridge></collection></shop>
                """
            try f.write(xml, ShopCatalog.manifest, under: folder)
            let catalog = try ShopCatalog(at: folder).resolving(release, at: f.checkout)
            let revision = try GitRevision(
                source: GitHubSource("https://github.com/example/Games"), branch: "main",
                commit: String(repeating: "b", count: 40))
            let origin = try ShopRevision(ownerID: owner, repositoryID: 55, revision: revision)
            return try ShopGameOffer(
                subscription: ShopSubscription(catalog, reviewed: origin), listing: catalog.entries[0].id,
                updating: previous, runningVersion: "2.1")
        }
        try f.write(f.game("1"), "cartridge.xml")
        try f.write("Original", "site/index.html")
        let first = try f.commit(repo)
        let initial = try #require(try offer(first))
        let added = try await installer(f, first).install(first, pin: initial.pin)
        let old = try InstalledPackage(folder: added.folder, kind: .game, receipt: added.receipt)
        #expect(try offer(first, previous: old) == nil)
        try f.write(f.game("2"), "cartridge.xml")
        try f.write("Updated", "site/index.html")
        let newer = try f.commit(repo)
        #expect(try offer(newer, previous: old, owner: 99) == nil)
        let update = try #require(try offer(newer, previous: old))
        #expect(update.previous == old && update.pin?.shopKey == initial.pin?.shopKey)
        #expect(throws: (any Error).self) { try update.verify(newer, pin: initial.pin) }
        #expect(throws: (any Error).self) { try update.verify(first, pin: update.pin) }
        let installer = try installer(f, newer)
        let fresh = try await installer.client.candidate(for: old, pin: update.pin)
        try update.verify(fresh, pin: update.pin)
        let result = try await installer.install(fresh, updating: update.previous, pin: update.pin)
        #expect(result.folder == old.folder && result.receipt.pin == update.pin)
        #expect(try GitCheckout(result.folder).revision(requireClean: true) == newer.revision)
    }

    @Test func onlyAcceptNewerPinsFromTheSameChannel() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let policy = "<updatePolicy>commit</updatePolicy>"
        try f.write(f.game("1.9", extra: policy), "cartridge.xml")
        try f.write("First", "site/index.html")
        let first = try f.commit(repo)
        try f.write("Work in progress", "site/index.html")
        let work = try f.commit(repo)
        try f.write(f.game("1.10", extra: policy), "cartridge.xml")
        let second = try f.commit(repo)
        let initialPin = try ShopPin(shopKey: key, commit: first.revision.commit)
        let next = try ShopPin(shopKey: key, commit: second.revision.commit)
        let result = try await installer(f, first).install(first, pin: initialPin)
        let clone = GitCheckout(result.folder)
        #expect(try clone.revision(requireClean: true) == first.revision)
        #expect(try clone.git(["for-each-ref", "refs/remotes"]).isEmpty)
        let old = try InstalledPackage(folder: result.folder, kind: .game, receipt: result.receipt)
        #expect(old.pin == initialPin)
        #expect(try !old.available(work))
        let mismatched = InstallReceipt(first, pin: next)
        #expect(throws: CartridgeError.self) {
            try InstalledPackage(folder: result.folder, kind: .game, receipt: mismatched)
        }
        let update = try installer(f, second)
        let client = update.client
        await #expect(throws: CartridgeError.self) { try await client.candidate(for: old) }
        await #expect(throws: CartridgeError.self) { try await update.install(second, updating: old) }
        let otherShop = try ShopPin(shopKey: "other", commit: next.commit)
        let otherFolder = try ShopPin(shopKey: key, commit: next.commit, subdirectory: "Other")
        for bad in [initialPin, otherShop, otherFolder] {
            await #expect(throws: CartridgeError.self) { try await client.candidate(for: old, pin: bad) }
            await #expect(throws: CartridgeError.self) { try await update.install(second, updating: old, pin: bad) }
        }
        // An independent clone without a shop receipt still follows its own origin.
        let direct = try InstalledPackage(folder: f.checkout, kind: .game)
        #expect(direct.pin == nil && direct.source == f.source)
        await #expect(throws: CartridgeError.self) { try await client.candidate(for: direct, pin: next) }
        await #expect(throws: CartridgeError.self) { try await update.install(second, updating: direct, pin: next) }
        let reviewed = try await client.candidate(for: old, pin: next)
        let recreated = GitHubRelease(
            repositoryID: 999, ownerID: reviewed.ownerID, revision: reviewed.revision, info: reviewed.info)
        await #expect(throws: CartridgeError.self) { try await update.install(recreated, updating: old, pin: next) }
        let accepted = try await update.install(reviewed, updating: old, pin: next)
        #expect(accepted.receipt.pin == next)
        #expect(try clone.revision(requireClean: true) == second.revision)
        #expect(try clone.git(["for-each-ref", "refs/remotes"]).isEmpty)
        #expect(throws: CartridgeError.self) { try InstalledPackage(folder: accepted.folder, kind: .game) }
        #expect(throws: CartridgeError.self) {
            try InstalledPackage(folder: accepted.folder, kind: .game, receipt: result.receipt)
        }
    }

    @Test(arguments: [false, true])
    func movedGameCannotLoseItsPinnedChannel(_ subtree: Bool) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let path = subtree ? "Games/One" : nil
        let prefix = path.map { $0 + "/" } ?? ""
        let xml = f.game(repository: "https://github.com/other/Upstream")
        try f.write(xml, "cartridge.xml")
        if subtree { try f.write(xml, prefix + "cartridge.xml") }
        try f.write("Playable", prefix + "site/index.html")
        let release = try f.commit(repo)
        let pin = try ShopPin(shopKey: key, commit: release.revision.commit, subdirectory: path)
        let install = try installer(f, release, folder: path)
        // A marker collision must abort activation without publishing the folder.
        await #expect(throws: CartridgeError.self) {
            try await install.install(
                release, pin: pin,
                authorize: {
                    let stages = try f.fm.contentsOfDirectory(
                        at: install.gamesFolder, includingPropertiesForKeys: nil)
                    for stage in stages where stage.lastPathComponent.hasPrefix(".TeleOS-") {
                        let folder = stage.appendingPathComponent(subtree ? "source" : "package", isDirectory: true)
                        try ShopPinMarker.mark(folder, checkout: !subtree)
                    }
                })
        }
        #expect(try f.fm.contentsOfDirectory(atPath: install.gamesFolder.path) == ["Test Game"])
        let result = try await install.install(release, pin: pin)
        let moved = f.root.appendingPathComponent("Moved Game", isDirectory: true)
        try f.fm.moveItem(at: result.folder, to: moved)
        let game = try Cartridge(at: moved.appendingPathComponent("cartridge.xml"))
        #expect(game.id == release.info.id)
        if !subtree {
            #expect(try Data(contentsOf: moved.appendingPathComponent(".git/teleos-shop-pin")).isEmpty)
        }
        let inventory = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "", games: [game], controllers: f.catalog, receipts: [:])
        #expect(inventory.packages.isEmpty && inventory.issues.count == 1)
        #expect(throws: CartridgeError.self) {
            try InstalledPackage(folder: moved, kind: .game, receipt: InstallReceipt(release))
        }
        let restored = try InstalledPackage(folder: moved, kind: .game, receipt: result.receipt)
        #expect(restored.pin == pin && restored.source == f.source)
    }

    @Test func historicalReleasePinStillDetectsARetargetedTag() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write("Game", "site/index.html")
        func tagged(_ version: String) throws -> GitHubRelease {
            try f.write(f.game(version, extra: "<updatePolicy>release</updatePolicy>"), "cartridge.xml")
            let source = try f.commit(repo)
            return try GitHubRelease(
                repositoryID: source.repositoryID, ownerID: source.ownerID, revision: source.revision,
                info: source.info, tag: PublishedTag(name: "v" + version, commit: source.revision.commit))
        }
        let first = try tagged("1")
        let second = try tagged("2")
        let pin = try ShopPin(shopKey: key, commit: first.revision.commit)
        let result = try await installer(f, first).install(first, pin: pin)
        let old = try InstalledPackage(folder: result.folder, kind: .game, receipt: result.receipt)
        #expect(old.receipt?.tag == first.tag && old.pin == pin)
        let next = try ShopPin(shopKey: key, commit: second.revision.commit)
        let client = try installer(f, second).client
        do {
            _ = try await client.candidate(for: old, pin: next)
            Issue.record("Accepted a moved release tag")
        } catch {
            #expect(error.localizedDescription.contains("v1") && error.localizedDescription.contains("moved"))
        }
        #expect(try GitCheckout(result.folder).revision(requireClean: true) == first.revision)
    }

    @Test(arguments: [UpdatePolicy.version, .commit])
    func leavingReleasePolicyRequiresPublishedEvidence(_ policy: UpdatePolicy) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write("Ready", "site/index.html")
        try f.write(f.game("1", extra: "<updatePolicy>release</updatePolicy>"), "cartridge.xml")
        let first = try f.commit(repo)
        let initial = try ShopPin(shopKey: key, commit: first.revision.commit)
        let original = try installer(f, first, tags: ["v1": initial.commit])
        let approved = try await original.client.pinnedPackage(
            source: f.source, commit: initial.commit, kind: .game)
        let result = try await original.install(approved, pin: initial)
        let old = try InstalledPackage(folder: result.folder, kind: .game, receipt: result.receipt)

        let xml = f.game("2", extra: "<updatePolicy>\(policy.rawValue)</updatePolicy>")
        try f.write(xml, "cartridge.xml")
        let second = try f.commit(repo)
        let next = try ShopPin(shopKey: key, commit: second.revision.commit)
        let missing = try installer(f, second, tags: ["v1": initial.commit])
        let preview = try await missing.client.pinnedPackage(source: f.source, commit: next.commit, kind: .game)
        #expect(preview.tag == nil)
        #expect(try old.canReviewUpdate(preview))
        #expect(throws: CartridgeError.self) { try old.hasUpdate(preview) }
        await #expect(throws: CartridgeError.self) { try await missing.client.candidate(for: old, pin: next) }
        await #expect(throws: CartridgeError.self) { try await missing.install(preview, updating: old, pin: next) }
        #expect(try GitCheckout(result.folder).revision(requireClean: true) == first.revision)

        let update = try installer(f, second, tags: ["v1": initial.commit, "v2": next.commit])
        let fresh = try await update.client.candidate(for: old, pin: next)
        #expect(fresh.tag?.name == "v2" && fresh.tag?.commit == next.commit)
        #expect(try old.available(fresh))
        try old.verifyPinnedUpdate(fresh, preview: preview)
        #expect(throws: CartridgeError.self) { try old.verifyPinnedUpdate(preview, preview: preview) }
        let changed = try GitHubRelease(
            repositoryID: preview.repositoryID, ownerID: preview.ownerID, revision: preview.revision,
            info: ReleaseInfo(kind: .game, data: Data((xml + "\n").utf8)))
        let otherTag = try GitHubRelease(
            repositoryID: preview.repositoryID, ownerID: preview.ownerID, revision: preview.revision,
            info: preview.info, tag: PublishedTag(name: "2", commit: next.commit))
        for different in [changed, otherTag] {
            #expect(throws: CartridgeError.self) { try old.verifyPinnedUpdate(fresh, preview: different) }
        }
        await #expect(throws: CartridgeError.self) { try await missing.install(fresh, updating: old, pin: next) }
        let accepted = try await update.install(fresh, updating: old, pin: next)
        let installed = try InstalledPackage(folder: accepted.folder, kind: .game, receipt: accepted.receipt)
        #expect(installed.pin == next && installed.updatePolicy == policy)
        #expect(installed.receipt?.tag == fresh.tag && installed.version == "2")
    }

    @Test(arguments: [false, true])
    func firstPinNeedsANumericVersionEvenForLegacyAndCommitPolicies(_ commitPolicy: Bool) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let xml =
            commitPolicy
            ? f.game("Early access", extra: "<updatePolicy>commit</updatePolicy>")
            : f.game().replacingOccurrences(of: "<version>1.0</version>", with: "")
        try f.write(xml, "cartridge.xml")
        try f.write("Ready", "site/index.html")
        let release = try f.commit(repo)
        let pin = try ShopPin(shopKey: key, commit: release.revision.commit)
        let install = try installer(f, release)
        do {
            _ = try await install.client.pinnedPackage(source: f.source, commit: pin.commit, kind: .game)
            Issue.record("Preview accepted a pin without a comparable version.")
        } catch {
            #expect(error.localizedDescription.contains("numeric package version"))
        }
        await #expect(throws: CartridgeError.self) { try await install.install(release, pin: pin) }
        #expect(try f.fm.contentsOfDirectory(atPath: install.gamesFolder.path) == ["Test Game"])
        let direct = try await install.install(release)
        #expect(direct.receipt.pin == nil)
    }

    @Test func subdirectoryGameStaysIndependentAndKeepsARecoveryCopy() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let path = "Packages/One Game"
        try f.write(f.game("99", id: "example.parent"), "cartridge.xml")
        try f.write("Not part of the game", "other.txt")
        func publish(_ version: String) throws -> GitHubRelease {
            let xml = f.game(version).replacingOccurrences(of: "<repository>\(f.source.url)</repository>", with: "")
            try f.write(xml, path + "/cartridge.xml")
            try f.write(version, path + "/site/index.html")
            let root = try f.commit(repo)
            return try GitHubRelease(
                repositoryID: root.repositoryID, ownerID: root.ownerID, revision: root.revision,
                info: ReleaseInfo(kind: .game, data: Data(xml.utf8)))
        }
        let first = try publish("1")
        let pin = try ShopPin(shopKey: key, commit: first.revision.commit, subdirectory: path)
        let installed = try await installer(f, first, folder: path).install(first, pin: pin)
        let folder = installed.folder
        #expect(folder.lastPathComponent == "One Game")
        #expect(try f.fm.contentsOfDirectory(atPath: folder.path).sorted() == ["cartridge.xml", "site"])
        let game = try Cartridge(at: folder.appendingPathComponent("cartridge.xml"))
        #expect(game.repository == nil && game.id == "example.demo")
        let inventory = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "", games: [game], controllers: f.catalog,
            receipts: [InstalledPackage.key(.game, game.id): installed.receipt])
        let old = try #require(inventory.packages.first)
        #expect(old.pin == pin && old.checkout == nil && old.revision == first.revision)
        let next = try publish("2")
        let nextPin = try ShopPin(shopKey: key, commit: next.revision.commit, subdirectory: path)
        // The same original files can reappear later on the branch. A higher
        // version at an earlier commit must not roll that installation back.
        let later = try publish("1")
        let laterPin = try ShopPin(shopKey: key, commit: later.revision.commit, subdirectory: path)
        let restored = try InstalledPackage(
            folder: folder, kind: .game, receipt: InstallReceipt(later, pin: laterPin))
        let update = try installer(f, next, folder: path)
        await #expect(throws: CartridgeError.self) {
            try await update.client.candidate(for: restored, pin: nextPin)
        }
        await #expect(throws: CartridgeError.self) {
            try await update.install(
                next, updating: old, pin: nextPin,
                authorize: {
                    let folders = try f.fm.contentsOfDirectory(
                        at: update.gamesFolder, includingPropertiesForKeys: nil)
                    for staged in folders where staged.lastPathComponent.hasPrefix(".TeleOS-") {
                        try f.write("Unexpected", "source/.git/HEAD", under: staged)
                    }
                })
        }
        #expect(try String(contentsOf: folder.appendingPathComponent("site/index.html"), encoding: .utf8) == "1")
        let replaced = try await update.install(next, updating: old, pin: nextPin)
        let previous = try #require(replaced.backup)
        #expect(try String(contentsOf: previous.appendingPathComponent("site/index.html"), encoding: .utf8) == "1")
        #expect(try String(contentsOf: folder.appendingPathComponent("site/index.html"), encoding: .utf8) == "2")
        #expect(replaced.receipt.pin == nextPin && !GitCheckout(folder).isClone)
        try f.write(f.game("3"), "cartridge.xml", under: folder)
        #expect(throws: CartridgeError.self) {
            try InstalledPackage(folder: folder, kind: .game, receipt: replaced.receipt)
        }
    }

    private actor Approval {
        var checks = 0
        func check() throws {
            checks += 1
            if checks > 1 { throw CancellationError() }
        }
    }

    @Test func unpinnedBranchStillChecksOwnerAfterTransfer() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game(), "cartridge.xml")
        try f.write("Ready", "site/index.html")
        let release = try f.commit(repo)
        let install = try installer(f, release, transferOwner: true)
        await #expect(throws: CartridgeError.self) { try await install.install(release) }
        #expect(try f.fm.contentsOfDirectory(atPath: install.gamesFolder.path) == ["Test Game"])
    }

    @Test(arguments: [false, true])
    func anotherGameClaimsTheIDDuringTransfer(_ updating: Bool) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game("2"), "cartridge.xml")
        try f.write("New", "site/index.html")
        let release = try f.commit(repo)
        let old: InstalledPackage?
        if updating {
            try f.write(f.game("1"), "cartridge.xml", under: f.gameFolder)
            try f.write("Old", "site/index.html", under: f.gameFolder)
            old = try InstalledPackage(folder: f.gameFolder, kind: .game)
        } else {
            old = nil
        }
        var install = try installer(f, release)
        let transfer = install.transfer
        let sibling = install.gamesFolder.appendingPathComponent("Other")
        install.transfer = { checkout, revision, client, shallow in
            try transfer(checkout, revision, client, shallow)
            try f.write(f.game("3"), "cartridge.xml", under: sibling)
            try f.write("Other game", "site/index.html", under: sibling)
        }
        do {
            _ = try await install.install(release, updating: old)
            Issue.record("Accepted a second game with the same save identity.")
        } catch {
            #expect(error.localizedDescription.contains("already uses this ID"))
        }
        #expect(try f.fm.contentsOfDirectory(atPath: install.gamesFolder.path).sorted() == ["Other", "Test Game"])
        #expect(try InstalledPackage(folder: sibling, kind: .game).version == "3")
        if let old { #expect(try InstalledPackage(folder: f.gameFolder, kind: .game) == old) }
    }

    @Test func rejectRedirectedLibrariesAndChangedStaging() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game(), "cartridge.xml")
        try f.write("Ready", "site/index.html")
        let release = try f.commit(repo)
        let pin = try ShopPin(shopKey: key, commit: release.revision.commit)
        let install = try installer(f, release)
        let games = install.gamesFolder
        let outside = f.root.appendingPathComponent("Unrelated")
        try f.fm.moveItem(at: games, to: outside)
        try f.fm.createSymbolicLink(at: games, withDestinationURL: outside)
        await #expect(throws: CartridgeError.self) { try await install.install(release, pin: pin) }
        #expect(try f.fm.contentsOfDirectory(atPath: outside.path) == ["Test Game"])
        try f.fm.removeItem(at: games)
        try f.fm.moveItem(at: outside, to: games)
        await #expect(throws: CartridgeError.self) {
            try await install.install(
                release, pin: pin,
                authorize: {
                    let folders = try f.fm.contentsOfDirectory(at: games, includingPropertiesForKeys: nil)
                    for staged in folders where staged.lastPathComponent.hasPrefix(".TeleOS-") {
                        try f.write(f.game("99"), "package/cartridge.xml", under: staged)
                    }
                })
        }
        #expect(try f.fm.contentsOfDirectory(atPath: games.path) == ["Test Game"])
    }

    @Test(
        arguments: [false, true],
        ["site/index.html", "site/game.js", "site/ignored.js", "new.js", ".assets/data.js"])
    func rejectChangedGameFilesAfterApproval(_ subtree: Bool, _ path: String) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let folder = subtree ? "Packages/Game" : nil
        let prefix = folder.map { $0 + "/" } ?? ""
        try f.write(f.game(), "cartridge.xml")
        if subtree { try f.write(f.game(), prefix + "cartridge.xml") }
        try f.write("site/ignored.js\n", prefix + ".gitignore")
        for name in ["site/index.html", "site/game.js", ".assets/data.js"] {
            try f.write("First", prefix + name)
        }
        let release = try f.commit(repo)
        let pin = try ShopPin(shopKey: key, commit: release.revision.commit, subdirectory: folder)
        let install = try installer(f, release, folder: folder)
        let games = install.gamesFolder
        await #expect(throws: CartridgeError.self) {
            try await install.install(
                release, pin: pin,
                authorize: {
                    let folders = try f.fm.contentsOfDirectory(at: games, includingPropertiesForKeys: nil)
                    for staged in folders where staged.lastPathComponent.hasPrefix(".TeleOS-") {
                        try f.write("Other", (subtree ? "source/" : "package/") + path, under: staged)
                    }
                })
        }
        #expect(try f.fm.contentsOfDirectory(atPath: games.path) == ["Test Game"])
        // Tracked dotfiles are valid in a Git game and must survive an unchanged transfer.
        let accepted = try await install.install(release, pin: pin)
        let hidden = accepted.folder.appendingPathComponent(".assets/data.js")
        #expect(try String(contentsOf: hidden, encoding: .utf8) == "First")
    }

    @Test func rejectCleanCloneOnADifferentBranchAtActivation() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game(), "cartridge.xml")
        try f.write("Ready", "site/index.html")
        let release = try f.commit(repo)
        let install = try installer(f, release)
        let games = install.gamesFolder
        await #expect(throws: CartridgeError.self) {
            try await install.install(
                release,
                authorize: {
                    let folders = try f.fm.contentsOfDirectory(at: games, includingPropertiesForKeys: nil)
                    for staged in folders where staged.lastPathComponent.hasPrefix(".TeleOS-") {
                        let stagedRepo = GitCheckout(staged.appendingPathComponent("package"))
                        try stagedRepo.git(["branch", "-m", "other"])
                        #expect(try stagedRepo.revision(requireClean: true).branch == "other")
                    }
                })
        }
        #expect(try f.fm.contentsOfDirectory(atPath: games.path) == ["Test Game"])
    }

    @Test func recheckSourceAndRevocationBeforePublishingXML() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.controller(repository: "https://github.com/other/Pad"), "Controller.xml")
        try f.write("Never install", "other.txt")
        let release = try f.commit(repo, .controller)
        let pin = try ShopPin(shopKey: key, commit: release.revision.commit)
        let transferred = try installer(f, release, transferOwner: true)
        await #expect(throws: CartridgeError.self) { try await transferred.install(release, pin: pin) }
        let approval = Approval()
        let importer = try installer(f, release)
        await #expect(throws: CancellationError.self) {
            try await importer.install(release, pin: pin, authorize: { try await approval.check() })
        }
        #expect(await approval.checks == 2)
        #expect(f.catalog.profiles.isEmpty)
        let result = try await importer.install(release, pin: pin)
        #expect(try f.fm.contentsOfDirectory(atPath: result.folder.path) == ["Controller.xml"])
        #expect(throws: CartridgeError.self) { try InstalledPackage(folder: result.folder, kind: .controller) }
        #expect(throws: CartridgeError.self) {
            try InstalledPackage(
                folder: result.folder, kind: .controller, receipt: InstallReceipt(release, xmlOnly: true))
        }
        let installed = try InstalledPackage(folder: result.folder, kind: .controller, receipt: result.receipt)
        #expect(installed.pin == pin && installed.source == f.source && result.receipt.xmlOnly)
    }
}
