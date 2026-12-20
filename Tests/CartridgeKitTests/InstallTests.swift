import Foundation
import Testing

@testable import CartridgeKit

@Test func installPlayableGitHubGameAndProtectItsSaveIdentity() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game(repository: "https://github.com/upstream/Game"), "cartridge.xml")
    try f.write("Ready", "site/index.html")
    try f.write("exit 1", "install.sh")
    let release = try f.commit(repo)
    let result = try await f.installer(release).install(release)
    let installed = try Cartridge(at: result.folder.appendingPathComponent("cartridge.xml"))
    #expect(installed.id == "example.demo" && installed.repository != f.source)
    let package = try InstalledPackage(folder: result.folder, kind: .game, receipt: result.receipt)
    #expect(package.source == f.source && package.revision == release.revision)
    #expect(try !package.hasUpdate(release))
    #expect(try GitCheckout(result.folder).revision(requireClean: true) == release.revision)
    #expect(result.backup == nil)
    let config = try String(contentsOf: result.folder.appendingPathComponent(".git/config"), encoding: .utf8)
    #expect(!config.contains("test-only") && !config.contains("extraHeader"))
    let second = try f.installer(release, games: [installed])
    await #expect(throws: CartridgeError.self) { try await second.install(release) }
    #expect(throws: CartridgeError.self) { try LocalFile.resolve(".git/config", under: result.folder) }
}

@Test func replaceSharedGameAtomicallyAndPreserveExternalFolders() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game("2"), "cartridge.xml")
    try f.write("New", "site/index.html")
    let release = try f.commit(repo)
    for folder in [f.gameFolder, f.root.appendingPathComponent("External", isDirectory: true)] {
        try f.write(f.game(), "cartridge.xml", under: folder)
        try f.write("Old", "site/index.html", under: folder)
        try f.write("Keep", "personal.txt", under: folder)
        let old = try InstalledPackage(folder: folder, kind: .game)
        let game = try Cartridge(at: folder.appendingPathComponent("cartridge.xml"))
        let result = try await f.installer(release, games: [game]).install(release, updating: old)
        let backup = try #require(result.backup)
        #expect(try String(contentsOf: backup.appendingPathComponent("personal.txt"), encoding: .utf8) == "Keep")
        #expect(try String(contentsOf: backup.appendingPathComponent("site/index.html"), encoding: .utf8) == "Old")
        #expect(try InstalledPackage(folder: result.folder, kind: .game).version == "2")
        if folder == f.gameFolder {
            #expect(result.folder == folder && backup != folder)
            try f.fm.removeItem(at: result.folder)
        } else {
            #expect(backup == folder && result.folder != folder)
        }
    }
}

@Test func incompleteOrChangedDownloadsKeepWorkingCopies() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game("2"), "cartridge.xml")
    let next = try f.commit(repo)
    try f.write(f.game(), "cartridge.xml", under: f.gameFolder)
    try f.write("Old", "site/index.html", under: f.gameFolder)
    let old = try InstalledPackage(folder: f.gameFolder, kind: .game)
    await #expect(throws: CartridgeError.self) { try await f.installer(next).install(next, updating: old) }
    #expect(try InstalledPackage(folder: f.gameFolder, kind: .game) == old)
    try f.write("Ready", "site/index.html")
    let changed = try f.commit(repo)
    let live = try f.installer(changed)
    await #expect(throws: CartridgeError.self) { try await live.install(next, updating: old) }
    try f.write(f.game("1.1"), "cartridge.xml", under: f.gameFolder)
    await #expect(throws: CartridgeError.self) { try await live.install(changed, updating: old) }
    #expect(
        try String(contentsOf: f.gameFolder.appendingPathComponent("site/index.html"), encoding: .utf8) == "Old")
}

@Test func controllerGitHubImportOnlyCopiesMappingAndRestoresPreviousXML() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    let original = f.controller(repository: "https://github.com/upstream/Pad")
    try f.write(original, "Controller.xml")
    try f.write("Never copied", "companion.command")
    let release = try f.commit(repo, .controller)
    let result = try await f.installer(release).install(release)
    #expect(result.receipt.xmlOnly && f.catalog.profiles.count == 1)
    #expect(try f.fm.contentsOfDirectory(atPath: result.folder.path) == ["Controller.xml"])
    let old = try InstalledPackage(folder: result.folder, kind: .controller, receipt: result.receipt)
    #expect(old.source == f.source && old.revision == release.revision)
    let inventory = UpdateInventory(
        checkout: nil, installed: nil, systemVersion: "", games: [], controllers: f.catalog,
        receipts: [old.id: result.receipt])
    #expect(inventory.packages == [old])
    try f.write(f.controller("2.1"), "Controller.xml")
    let next = try f.commit(repo, .controller)
    let replacement = try await f.installer(next).install(next, updating: old)
    let backup = try #require(replacement.backup)
    #expect(try String(contentsOf: backup, encoding: .utf8) == original)
    #expect(try ControllerProfile(at: replacement.folder).version == "2.1")
    try f.write(f.controller("3"), "Controller.xml", under: replacement.folder)
    #expect(throws: CartridgeError.self) {
        try InstalledPackage(folder: replacement.folder, kind: .controller, receipt: replacement.receipt)
    }
}

@Test func existingCloneFastForwardsAndPreservesPreviousCommit() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try repo.git(["remote", "set-url", "origin", "git@github.com:example/Test-Project.git"])
    try f.write(f.game(), "cartridge.xml")
    try f.write("One", "site/index.html")
    try f.write("unpublished/\n", ".gitignore")
    let first = try f.commit(repo)
    try f.write("Two", "site/index.html")
    let second = try f.commit(repo)
    try repo.git(["checkout", "--quiet", "-B", "main", first.revision.commit])
    try f.write("Leave this", "unpublished/user")
    let old = try InstalledPackage(folder: f.checkout, kind: .game)
    #expect(try old.hasUpdate(second))
    #expect(old.reminderVersion(second) == second.revision.commit)
    let result = try await f.installer(second).install(second, updating: old)
    #expect(result.folder.path == f.checkout.path)
    #expect(try repo.revision(requireClean: true) == second.revision)
    #expect(
        try String(decoding: repo.git(["rev-parse", "refs/teleos/previous"]), as: UTF8.self) == first.revision
            .commit + "\n")
    #expect(
        try String(decoding: repo.git(["config", "remote.origin.url"]), as: UTF8.self)
            == "git@github.com:example/Test-Project.git\n")
    #expect(try String(contentsOf: f.checkout.appendingPathComponent("site/index.html"), encoding: .utf8) == "Two")
    #expect(
        try String(contentsOf: f.checkout.appendingPathComponent("unpublished/user"), encoding: .utf8)
            == "Leave this")
    let current = try InstalledPackage(folder: f.checkout, kind: .game)
    #expect(try !current.available(first))
    await #expect(throws: CartridgeError.self) { try await f.installer(first).install(first, updating: current) }
    #expect(try repo.revision(requireClean: true) == second.revision)
}

@Test func preserveDirtyIgnoredAndDivergedCheckouts() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game(), "cartridge.xml")
    try f.write("One", "site/index.html")
    try f.write("site/local.txt\n", ".gitignore")
    let first = try f.commit(repo)
    try f.write("Two", "site/index.html")
    try f.write("Upstream", "site/local.txt")
    try repo.git(["add", "--force", "site/local.txt"])
    let next = try f.commit(repo)
    try repo.git(["checkout", "--quiet", "-B", "main", first.revision.commit])
    let old = try InstalledPackage(folder: f.checkout, kind: .game)
    let installer = try f.installer(next)
    try f.write("Uncommitted", "site/index.html")
    await #expect(throws: CartridgeError.self) { try await installer.install(next, updating: old) }
    #expect(
        try String(contentsOf: f.checkout.appendingPathComponent("site/index.html"), encoding: .utf8)
            == "Uncommitted")
    try f.write("One", "site/index.html")
    try f.write("Personal file", "site/local.txt")
    await #expect(throws: CartridgeError.self) { try await installer.install(next, updating: old) }
    #expect(
        try String(contentsOf: f.checkout.appendingPathComponent("site/local.txt"), encoding: .utf8)
            == "Personal file")
    try f.fm.removeItem(at: f.checkout.appendingPathComponent("site/local.txt"))
    try f.write("Local branch", "site/index.html")
    let local = try f.commit(repo)
    let fork = try InstalledPackage(folder: f.checkout, kind: .game)
    #expect(throws: CartridgeError.self) { try fork.available(next) }
    await #expect(throws: CartridgeError.self) { try await installer.install(next, updating: fork) }
    #expect(try repo.revision(requireClean: true) == local.revision)
}

@Test func blockUntrustedGitConfigurationAndInvalidOriginsBeforeReadingMetadata() throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game(), "cartridge.xml")
    let release = try f.commit(repo)
    let config = f.checkout.appendingPathComponent(".git/config")
    let original = try Data(contentsOf: config)
    for setting in [
        "url.https://other.invalid/.insteadOf", "core.hooksPath", "http.proxy", "filter.test.smudge",
        "include.path", "core.fsmonitor", "core.worktree",
    ] {
        try repo.git(["config", "--local", setting, "https://github.com/"])
        #expect(throws: CartridgeError.self) { try repo.revision() }
        try original.write(to: config)
    }
    try repo.git(["remote", "set-url", "origin", "https://other.invalid/my/game"])
    #expect(throws: CartridgeError.self) { try InstalledPackage(folder: f.checkout, kind: .game) }
    try original.write(to: config)
    try repo.git(["remote", "set-url", "--add", "origin", "https://github.com/example/Other"])
    #expect(throws: CartridgeError.self) { try repo.revision() }
    try original.write(to: config)
    #expect(try repo.revision() == release.revision)
}
