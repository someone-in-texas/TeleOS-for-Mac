import Foundation
import Testing

@testable import CartridgeKit

/// Helper for existing photo and save tests. They only inspect game metadata.
func starterGame() throws -> Cartridge {
    let example = StarterExample()
    defer { example.remove() }
    return try example.game()
}

private struct StarterExample {
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    let personal = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    var library: StarterLibrary { StarterLibrary(personal: personal, resources: resources) }
    func game() throws -> Cartridge {
        try library.install()
        return try Cartridge(at: library.destination.appendingPathComponent("cartridge.xml"))
    }
    func remove() { try? FileManager.default.removeItem(at: personal) }
    @discardableResult
    func example(_ name: String, id: String = "demo.test") throws -> URL {
        let folder = personal.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("<body>offline</body>".utf8).write(to: folder.appendingPathComponent("index.html"))
        let xml = """
        <cartridge schema="1" id="\(id)">
          <title>Local Test</title><version>1</version><runtime type="web"/>
        </cartridge>
        """
        try Data(xml.utf8).write(to: folder.appendingPathComponent("cartridge.xml"))
        return folder
    }
}

struct StarterTests {
    private let fm = FileManager.default

    @Test func cleanInstallKeepsIdentityOnlyForTheReviewedTree() throws {
        let x = StarterExample()
        defer { x.remove() }
        let game = try x.game()
        let install = x.library
        #expect(game.id == "teleos.comet-run")
        #expect(game.version == "5.1.0")
        #expect(game.repository?.matches(CometRelease.source) == true)
        #expect(game.manifest.deletingLastPathComponent().path == install.destination.path)
        #expect(StarterLibrary.reviewed(game, resources: x.resources))
        #expect(try !install.install())
        let extra = game.site.appendingPathComponent("extra.js")
        try Data("custom".utf8).write(to: extra)
        #expect(!StarterLibrary.reviewed(game, resources: x.resources))
        try fm.removeItem(at: extra)
        let js = game.site.appendingPathComponent("game.js")
        try Data("custom".utf8).write(to: js)
        #expect(!StarterLibrary.reviewed(game, resources: x.resources))
        #expect(try !install.install())
        #expect(try Data(contentsOf: js) == Data("custom".utf8))
        try fm.removeItem(at: install.destination)
        #expect(install.configured && !fm.fileExists(atPath: install.destination.path))
        #expect(try !install.install())
        #expect(Library.discover(in: install.games).isEmpty)
    }

    @Test func preserveAnExistingGameAndSkipCollisionsAndRedirects() throws {
        let x = StarterExample()
        defer { x.remove() }
        let install = x.library
        let game = try x.example("MyCartridges/My own copy", id: CometRelease.id)
        let old = try x.example("Cartridges/Arcade")
        let saved = try x.example("MyCartridges/arcade", id: "demo.other")
        let other = try x.example("Cartridges/Racing", id: "demo.other")
        let linked = x.personal.appendingPathComponent("Cartridges/Sibling")
        try fm.createSymbolicLink(at: linked, withDestinationURL: game)
        #expect(try !install.install())
        for path in [game, old, saved, other, linked] {
            #expect(fm.fileExists(atPath: path.path))
        }
        #expect(!fm.fileExists(atPath: install.destination.path))
        #expect(Library.discover(in: install.games).count == 2)
    }

    @Test func respectStandaloneAndExternalGamesWhenTheAppHasALinkedCheckout() throws {
        let x = StarterExample()
        defer { x.remove() }
        let own = try x.example("Home/Local", id: CometRelease.id)
        let shop = try x.example("Home/MyShops", id: "demo.shop")
        let outside = try x.example("Elsewhere/Game", id: "demo.other")
        let old = try x.example("Cartridges/Duplicate", id: "demo.other")
        let move = try x.example("Cartridges/Move", id: "demo.shop")
        let home = own.deletingLastPathComponent()
        let install = StarterLibrary(personal: x.personal, resources: x.resources,
            external: [outside.appendingPathComponent("cartridge.xml")], standalone: home)
        #expect(try !install.install())
        #expect(install.configured && !fm.fileExists(atPath: install.destination.path))
        #expect(!fm.fileExists(atPath: move.path))
        for folder in [own, shop, outside, old, install.games.appendingPathComponent("Move")] {
            #expect(fm.fileExists(atPath: folder.appendingPathComponent("cartridge.xml").path))
        }
    }

    @Test func moveLooseGamesButCopyOnlyFromOldApplications() throws {
        let x = StarterExample()
        defer { x.remove() }
        let loose = try x.example("Cartridges/Racing")
        let history = loose.appendingPathComponent(".git")
        try fm.createDirectory(at: history, withIntermediateDirectories: false)
        let prior = try x.example("Previous.app/Contents/Resources/Cartridges/Puzzle", id: "demo.puzzle")
        let previous = prior.deletingLastPathComponent().deletingLastPathComponent()
        #expect(try x.library.install(previousResources: previous))
        #expect(fm.fileExists(atPath: prior.path) && !fm.fileExists(atPath: loose.path))
        #expect(fm.fileExists(atPath: x.library.games.appendingPathComponent("Racing/.git").path))
        #expect(Library.discover(in: x.library.games).count == 3)
    }

    @Test func copyFromPreviousAppWhenMacNormalizesItsResourcePath() throws {
        let x = StarterExample()
        defer { x.remove() }
        // Foundation can enumerate /private/tmp through the equivalent /tmp path.
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let previous = root.appendingPathComponent("Previous.app/Contents/Resources")
        let old = previous.appendingPathComponent("Cartridges")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        let original = try x.example("Spare", id: "demo.spare")
        let bundled = old.appendingPathComponent("Extra")
        try fm.copyItem(at: original, to: bundled)
        let linked = try x.example("Other", id: "demo.other")
        try fm.createSymbolicLink(at: old.appendingPathComponent("Link"), withDestinationURL: linked)

        #expect(try x.library.install(previousResources: previous))
        let copy = x.library.games.appendingPathComponent("Extra")
        try #require(fm.fileExists(atPath: copy.path))
        #expect(try StarterLibrary.contents(of: copy) == StarterLibrary.contents(of: bundled.standardizedFileURL))
        #expect(!fm.fileExists(atPath: x.library.games.appendingPathComponent("Link").path))
        #expect(Library.discover(in: x.library.games).count == 2)
    }

    @Test func refuseLinkedDestinationAndUnrelatedName() throws {
        let x = StarterExample()
        defer { x.remove() }
        let target = try x.example("Existing")
        try fm.createSymbolicLink(at: x.library.games, withDestinationURL: target)
        #expect(throws: CartridgeError.self) { try x.library.install() }
        #expect(!x.library.configured)
        try fm.removeItem(at: x.library.games)
        try x.example("MyCartridges/COMETRUN")
        #expect(throws: CartridgeError.self) { try x.library.install() }
        #expect(!x.library.configured)
    }

    @Test func checkDigestAndCanonicalRegularFiles() throws {
        let x = StarterExample()
        var plain = try Data(contentsOf: x.resources.appendingPathComponent("CometRun.tar"))
        #expect(try CometPackage.unpack(plain).count == 115)
        plain[514] ^= 1
        #expect(throws: CartridgeError.self) { try CometPackage(plain, release: .bundled) }
        for (offset, change) in [(0, "../hack"), (156, "2"), (156, "1"), (345, "Elsewhere"), (124, "77777777777")] {
            var data = plain
            data.replaceSubrange(offset..<(offset + change.utf8.count), with: change.utf8)
            data.replaceSubrange(148..<156, with: "        ".utf8)
            let sum = data.prefix(512).reduce(0) { $0 + Int($1) }
            data.replaceSubrange(148..<156, with: (String(format: "%06o", sum) + "\0 ").utf8)
            #expect(throws: CartridgeError.self) { try CometPackage.unpack(data) }
        }
    }

    @Test func latestCompatibleIsNumericAndNeverDowngrades() throws {
        func entry(_ v: String, _ minimum: String) -> [String: Any] {
            ["version":v, "minimumTeleOSVersion":minimum, "bytes":CometRelease.bundled.bytes,
                "commit":CometRelease.bundled.commit, "sha256":CometRelease.bundled.sha256]
        }
        func choose(_ entries: [[String: Any]]) throws -> String? {
            let data = try JSONSerialization.data(withJSONObject: [
                "format":1, "id":"teleos.comet-run", "releases":entries] as [String: Any])
            return try CometRelease.newest(data, host: "3.0.1")?.version
        }
        let eligible = entry("5.10.0", "3.0.1")
        #expect(try choose([entry("5.9.9", "3.0.0"), entry("6.0.0", "3.1.0"), eligible]) == "5.10.0")
        #expect(try choose([entry("5.1.0", "0.0.0"), entry("5.0.0", "0.0.0")]) == nil)
        #expect(throws: CartridgeError.self) { try choose([eligible, eligible]) }
        #expect(throws: CartridgeError.self) { try choose([entry("5.2.0-rc.1", "3.0.0")]) }
    }

    @Test func removalPreservesTheWholeGameAndDoesNotBlockReinstallation() throws {
        let x = StarterExample()
        defer { x.remove() }
        let game = try x.game()
        let installed = try InstalledPackage(folder: x.library.destination, kind: .game)
        #expect(installed.source.matches(CometRelease.source))
        #expect(installed.updatePolicy == .version)
        #expect(installed.receipt == nil && installed.pin == nil)
        let extra = game.site.appendingPathComponent("extra.txt")
        try Data("custom".utf8).write(to: extra)
        let kept = try x.library.remove(game)
        #expect(try Data(contentsOf: kept.appendingPathComponent("site/extra.txt")) == Data("custom".utf8))
        #expect(Library.discover(in: x.library.games).isEmpty)
        #expect(try !x.library.install())
        let fresh = x.library.games.appendingPathComponent(CometRelease.source.folder)
        try CometPackage(resources: x.resources).write(to: fresh)
        #expect(try !x.library.install())
        #expect(Library.discover(in: x.library.games).count == 1)
        // Only a receipt from the official shop can remove the reinstalled copy.
        let local = try Cartridge(at: fresh.appendingPathComponent("cartridge.xml"))
        #expect(!x.library.canRemove(local, pin: nil))
        #expect(throws: CartridgeError.self) { try x.library.remove(local) }

        // The official Gallery checks out the entire repository at its pin.
        // Its tools and documentation must not change the original pilot source.
        let shops = x.resources.deletingLastPathComponent().appendingPathComponent("Shops")
        let gallery = try GameGallery.bundled(in: shops)
        let entry = try #require(gallery.catalog.entries.first { $0.expectedID == game.id })
        let pin = try #require(try gallery.pin(for: entry))
        #expect(pin.subdirectory == nil && pin.commit == CometRelease.bundled.commit)
        for name in [".git/HEAD", ".gitignore", "README.md", "Tests/input.cjs", "scripts/art.py", "docs/images/test.jpg"] {
            let file = fresh.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        #expect(StarterLibrary.reviewed(local, resources: x.resources))
        #expect(x.library.canRemove(local, pin: pin))
        let nested = local.site.appendingPathComponent("docs/extra.js")
        try fm.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("custom".utf8).write(to: nested)
        #expect(!StarterLibrary.reviewed(local, resources: x.resources))
        let saved = try x.library.remove(local, pin: pin)
        #expect(try Data(contentsOf: saved.appendingPathComponent(".git/HEAD")) == Data("fixture".utf8))
        #expect(try !x.library.install())
        #expect(Library.discover(in: x.library.games).isEmpty)
    }

    @Test func willNotClaimAnExistingOfficialProjectOrFollowAHardLink() throws {
        let x = StarterExample()
        defer { x.remove() }
        try fm.createDirectory(at: x.library.games, withIntermediateDirectories: true)
        let game = try CometPackage(resources: x.resources).write(to: x.library.destination)
        #expect(try !x.library.install())
        #expect(!x.library.canRemove(game, pin: nil))
        try fm.linkItem(at: game.site.appendingPathComponent("game.js"), to: x.personal.appendingPathComponent("js"))
        #expect(!StarterLibrary.reviewed(game, resources: x.resources))
    }

    @Test func verifiedPublicInstallUsesOneImmutableIndexAndTheCompatibleArtifact() async throws {
        let x = StarterExample()
        defer { x.remove() }
        var tar = try Data(contentsOf: x.resources.appendingPathComponent("CometRun.tar"))
        let from = Data("<version>5.1.0</version>".utf8)
        let range = try #require(tar.range(of: from))
        tar.replaceSubrange(range, with: Data("<version>5.2.0</version>".utf8))
        let bytes = tar
        let digest = ReleaseInfo.hash(bytes)
        let sha = String(repeating: "a", count: 40)
        let source = CometRelease.source.slug
        func repository(_ id: Int, visibility: String = "public") -> GitHubClient {
            GitHubClient { request, _ in
                let url = try #require(request.url)
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                if url.absoluteString == "https://api.github.com/repos/" + source {
                    return Data("""
                    {"id":\(id),"owner":{"id":225304264},"full_name":"\(source)","default_branch":"main",
                    "disabled":false,"private":false,"visibility":"\(visibility)"}
                    """.utf8)
                }
                if url.absoluteString == "https://api.github.com/repos/" + source + "/git/ref/heads/main" {
                    return Data("""
                    {"ref":"refs/heads/main","object":{"type":"commit","sha":"\(sha)"}}
                    """.utf8)
                }
                #expect(url.absoluteString == "https://raw.githubusercontent.com/\(source)/\(sha)/installer.json")
                return Data("""
                {"format":1,"id":"teleos.comet-run","releases":[
                {"version":"5.2.0","minimumTeleOSVersion":"0.0.0","commit":"\(sha)","bytes":\(bytes.count),"sha256":"\(digest)"},
                {"version":"6.0.0","minimumTeleOSVersion":"3.1.0","commit":"\(sha)","bytes":\(bytes.count),"sha256":"\(digest)"}]}
                """.utf8)
            }
        }
        let result = try await CometRelease.latest(host: "3.0.1", client: repository(1514345102)) { url, size in
            #expect(url.absoluteString == "https://github.com/\(source)/releases/download/v5.2.0/CometRun.tar")
            #expect(size == bytes.count)
            return bytes
        }
        #expect(try x.library.install(offer: result))
        let game = try Cartridge(at: x.library.destination.appendingPathComponent("cartridge.xml"))
        #expect(game.version == "5.2.0")
        for client in [repository(1), repository(1514345102, visibility: "private")] {
            await #expect(throws: CartridgeError.self) {
                try await CometRelease.latest(host: "3.0.1", client: client) { _, _ in
                    Issue.record("Never follow a changed repository")
                    return bytes
                }
            }
        }
        await #expect(throws: CartridgeError.self) {
            try await CometRelease.latest(host: "3.0.1", client: repository(1514345102)) { _, _ in Data() }
        }
    }
}
