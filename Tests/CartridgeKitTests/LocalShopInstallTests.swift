import Foundation
import Testing

@testable import CartridgeKit

private final class FolderShop: Sendable {
    let root: URL
    var shop: URL { root.appendingPathComponent("Store", isDirectory: true) }
    var personal: URL { root.appendingPathComponent("Player", isDirectory: true) }
    var games: URL { personal.appendingPathComponent("MyCartridges", isDirectory: true) }
    var mappings: URL { personal.appendingPathComponent("MyControllers", isDirectory: true) }
    var controllers: ControllerCatalog {
        ControllerCatalog(bundled: root.appendingPathComponent("Bundled"), personal: mappings)
    }
    let xml = """
        <shop format="1"><id>test.arcade</id><name>Arcade</name><publisher>Test</publisher>
        <version>1</version><description>Example</description><collection name="Picks">
          <cartridge><folder>Game</folder></cartridge>
          <controller><folder>Pad</folder></controller>
          <cartridge><repository>https://github.com/example/remote</repository></cartridge>
        </collection></shop>
        """
    let game = """
        <cartridge schema="1" id="test.local"><title>Local</title><version>1.0</version>
          <runtime type="web" root="site" network="offline"/>
        </cartridge>
        """
    let pad = """
        <controller schema="1" id="test.pad" name="Test Pad" version="1" driver="gamecontroller" layout="standard">
          <match vendor="Test device"/>
        </controller>
        """
    init() throws {
        let tmp = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        root = URL(fileURLWithPath: tmp, isDirectory: true).appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        for folder in ["Bundled", "Store/Game/site/empty", "Store/Pad", "Store/Game/.git"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try write(xml, ShopCatalog.manifest)
        try write(game, "Game/cartridge.xml")
        try write("<body>Local</body>", "Game/site/index.html")
        try write("Hello", "Game/site/code.js")
        try write("", "Game/site/zero")
        try write("Ignored", "Game/.git/config")
        try write("Private", "Game/site/.hidden")
        try write(pad, "Pad/Controller.xml")
        try write("Not installed", "Pad/companion")
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ text: String, _ relative: String) throws {
        try Data(text.utf8).write(to: shop.appendingPathComponent(relative))
    }
    func review(_ index: Int = 0) throws -> LocalShopInstall {
        let catalog = try ShopCatalog(at: shop)
        return try LocalShopInstall(catalog: catalog, entry: catalog.entries[index])
    }
    func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }
}

struct LocalShopInstallTests {
    @Test func independentGameCopySkipsGitAndHiddenFiles() async throws {
        let f = try FolderShop()
        let review = try f.review()
        #expect(review.digest.count == 64)
        try f.write("Ignored change", "Game/.git/config")
        #expect(try f.review().digest == review.digest)
        let target = try await review.install(personal: f.personal, games: [], controllers: f.controllers)
        #expect(try f.names(f.games) == ["test.local"])
        #expect(try f.names(target) == ["cartridge.xml", "site"])
        #expect(try f.names(target.appendingPathComponent("site")) == ["code.js", "empty", "index.html", "zero"])
        let game = try Cartridge(at: target.appendingPathComponent("cartridge.xml"))
        #expect(game.id == "test.local")
        try f.write("Later", "Game/site/code.js")
        #expect(try Data(contentsOf: game.site.appendingPathComponent("code.js")) == Data("Hello".utf8))
        #expect(try f.review().digest != review.digest)
        let changed = try f.review()
        await #expect(throws: CartridgeError.self) {
            try await changed.install(personal: f.personal, games: [], controllers: f.controllers)
        }
        #expect(try Data(contentsOf: game.site.appendingPathComponent("code.js")) == Data("Hello".utf8))
        #expect(try f.names(f.games) == ["test.local"])
    }

    @Test func mappingImportsOnlyXMLAndRechecksHardware() async throws {
        let f = try FolderShop()
        let review = try f.review(1)
        let stale = f.controllers
        let target = try await review.install(personal: f.personal, games: [], controllers: stale)
        #expect(try f.names(f.mappings) == ["Test Pad"])
        #expect(try f.names(target) == ["Controller.xml"])
        #expect(try Data(contentsOf: target.appendingPathComponent("Controller.xml")) == Data(f.pad.utf8))
        #expect(f.controllers.profiles.map(\.id) == ["test.pad"])
        #expect(try f.names(f.shop.appendingPathComponent("Pad")) == ["Controller.xml", "companion"])
        try f.write(
            f.pad.replacingOccurrences(of: "Test Pad", with: "Other").replacingOccurrences(
                of: "test.pad", with: "test.other"), "Pad/Controller.xml")
        let other = try f.review(1)
        await #expect(throws: CartridgeError.self) {
            try await other.install(personal: f.personal, games: [], controllers: stale)
        }
        #expect(try f.names(f.mappings) == ["Test Pad"])
    }

    @Test func remoteSourceAndManifestSwapsNeedFreshReview() async throws {
        let f = try FolderShop()
        #expect(throws: CartridgeError.self) { try f.review(2) }
        let catalog = try ShopCatalog(at: f.shop)
        let review = try f.review()
        try f.write(f.game.replacingOccurrences(of: "offline", with: "https"), "Game/cartridge.xml")
        #expect(throws: CartridgeError.self) { try LocalShopInstall(catalog: catalog, entry: catalog.entries[0]) }
        await #expect(throws: CartridgeError.self) {
            try await review.install(personal: f.personal, games: [], controllers: f.controllers)
        }
        try f.write(f.game, "Game/cartridge.xml")
        try f.write(f.xml + "\n", ShopCatalog.manifest)
        await #expect(throws: CartridgeError.self) {
            try await review.install(personal: f.personal, games: [], controllers: f.controllers)
        }
        #expect(try f.names(f.games).isEmpty)
    }

    @Test func stopIfTheSourceOrPermissionChangesDuringStaging() async throws {
        let f = try FolderShop()
        for file in ["Game/site/code.js", "Pad/companion"] {
            let isGame = file.hasPrefix("Game")
            let directory = isGame ? f.games : f.mappings
            let review = try f.review(isGame ? 0 : 1)
            await #expect(throws: CancellationError.self) {
                try await review.install(personal: f.personal, games: [], controllers: f.controllers) {
                    if FileManager.default.fileExists(atPath: directory.path), try !f.names(directory).isEmpty {
                        throw CancellationError()
                    }
                }
            }
            #expect(try f.names(directory).isEmpty)
            await #expect(throws: CartridgeError.self) {
                try await review.install(personal: f.personal, games: [], controllers: f.controllers) {
                    if try !f.names(directory).isEmpty { try f.write("Later", file) }
                }
            }
            #expect(try f.names(directory).isEmpty)
        }
    }

    @Test func staleListsCannotOverwriteAnExistingPackage() async throws {
        let f = try FolderShop()
        let external = try Cartridge(at: f.shop.appendingPathComponent("Game/cartridge.xml"))
        let review = try f.review()
        await #expect(throws: CartridgeError.self) {
            try await review.install(personal: f.personal, games: [external], controllers: f.controllers)
        }
        let stale = f.controllers
        for index in 0...1 {
            let item = try f.review(index)
            let directory = index == 0 ? f.games : f.mappings
            let source = f.shop.appendingPathComponent(index == 0 ? "Game" : "Pad")
            await #expect(throws: CartridgeError.self) {
                try await item.install(personal: f.personal, games: [], controllers: stale) {
                    if FileManager.default.fileExists(atPath: directory.path), try !f.names(directory).isEmpty {
                        try FileManager.default.copyItem(
                            at: source, to: directory.appendingPathComponent("Existing"))
                    }
                }
            }
            #expect(try f.names(directory) == ["Existing"])
        }
    }

    @Test func localShopRejectsLinksAndOversizedFiles() async throws {
        let f = try FolderShop()
        let fm = FileManager.default
        let outside = f.root.appendingPathComponent("outside")
        try Data("Keep".utf8).write(to: outside)
        let extra = f.shop.appendingPathComponent("Game/site/extra")
        try fm.createSymbolicLink(at: extra, withDestinationURL: outside)
        #expect(throws: CartridgeError.self) { try f.review() }
        try fm.removeItem(at: extra)
        try fm.linkItem(at: outside, to: extra)
        #expect(throws: CartridgeError.self) { try f.review() }
        try fm.removeItem(at: extra)
        try Data().write(to: extra)
        let handle = try FileHandle(forWritingTo: extra)
        try handle.truncate(atOffset: 512 * 1_048_576 + 1)
        try handle.close()
        #expect(throws: CartridgeError.self) { try f.review() }
        try fm.removeItem(at: extra)
        let review = try f.review()
        try fm.createDirectory(at: f.personal, withIntermediateDirectories: false)
        let elsewhere = f.root.appendingPathComponent("Bundled")
        try fm.createSymbolicLink(at: f.games, withDestinationURL: elsewhere)
        await #expect(throws: CartridgeError.self) {
            try await review.install(personal: f.personal, games: [], controllers: f.controllers)
        }
        #expect(try f.names(elsewhere).isEmpty)
        #expect(try Data(contentsOf: outside) == Data("Keep".utf8))
    }

    @Test func stagedEditsAndTaskCancellationLeaveNoCopy() async throws {
        let f = try FolderShop()
        let review = try f.review()
        try FileManager.default.createDirectory(at: f.games, withIntermediateDirectories: true)
        for path in ["site/code.js", ".git", "site/new.js"] {
            await #expect(throws: CartridgeError.self) {
                try await review.install(personal: f.personal, games: [], controllers: f.controllers) {
                    if let stage = try f.names(f.games).first {
                        let file = f.games.appendingPathComponent(stage).appendingPathComponent(path)
                        try Data("Other".utf8).write(to: file)
                    }
                }
            }
            #expect(try f.names(f.games).isEmpty)
        }
        let task = Task {
            try await review.install(personal: f.personal, games: [], controllers: f.controllers) {
                if try !f.names(f.games).isEmpty { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try f.names(f.games).isEmpty)
    }

    @Test func simultaneousInstallsClaimOnlyOneDestination() async throws {
        let f = try FolderShop()
        let review = try f.review()
        try FileManager.default.createDirectory(at: f.games, withIntermediateDirectories: true)
        let count = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    (try? await review.install(personal: f.personal, games: [], controllers: f.controllers)) != nil
                }
            }
            var total = 0
            for await success in group where success { total += 1 }
            return total
        }
        #expect(count == 1)
        #expect(try f.names(f.games) == ["test.local"])
    }
}
