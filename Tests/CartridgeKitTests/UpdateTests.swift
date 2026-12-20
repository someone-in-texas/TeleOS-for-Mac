import Foundation
import Testing

@testable import CartridgeKit

@Test func githubAddressesAreCanonicalAndStrict() throws {
    let canonical = try GitHubSource("https://github.com/Studio/Game.one-2")
    for good in [" https://github.com/Studio/Game.one-2.git/ \n", "HTTPS://GITHUB.COM/Studio/Game.one-2/"] {
        #expect(try GitHubSource(good) == canonical)
    }
    for ssh in ["git@github.com:Studio/Game.one-2.git", "ssh://git@github.com/Studio/Game.one-2.git"] {
        #expect(throws: CartridgeError.self) { try GitHubSource(ssh) }
        #expect(try GitHubSource(ssh, existingClone: true) == canonical)
    }
    for bad in [
        "http://github.com/a/b", "git://github.com/a/b", "file:///tmp/test", "https://github.com.evil.test/a/b",
        "https://github.com@evil.test/a/b", "https://evil.test@github.com/a/b", "https://github.com:443/a/b",
        "https://github.com/a/b?ref=test", "https://github.com/a/b#main", "https://github.com/a/b%2fgit",
        "https://github.com/owner/..", "https://github.com/owner/test.git.git", "https://github.com/a//b",
        "https://github.com/a/b/tree/main", "https://github.com/a/b\nhost", "https://github.com/A/g\u{202e}ame",
        "https://github.com/a/-b/../../", "ssh://git@github.com:443/a/b", "git@other.example:a/b",
        "https://github.com//a", "https://github.com/a/", "https://github.com/-a/b",
        "https://github.com/a/.git", "https://github.com/a/\\b", "https://github.com/a/b\0",
        "https://githuЬ.com/a/b", "https://github.com/a/a?url=https://xyz.invalid",
    ] {
        #expect(throws: CartridgeError.self) { try GitHubSource(bad, existingClone: true) }
        let raw = try JSONEncoder().encode(bad)
        #expect(throws: CartridgeError.self) { try JSONDecoder().decode(GitHubSource.self, from: raw) }
    }
    let valid = String(repeating: "d", count: 40)
    for name in [
        "-option", "a b", ".", "..", "x/../y", "x%20", "main.lock", "HEAD", valid, "refs//a", "q:", "topic?x",
        "/topic", "topic/", "one\nnext",
    ] {
        #expect(throws: CartridgeError.self) { try GitRevision(source: canonical, branch: name, commit: valid) }
    }
    for sha in ["main", valid + "a", String(valid.dropLast()), String(repeating: "z", count: 40)] {
        #expect(throws: CartridgeError.self) { try GitRevision(source: canonical, branch: "main", commit: sha) }
    }
    #expect(try GitRevision(source: canonical, branch: "releases/mac-1.2", commit: valid).short == "dddddddddd")
}

@Test func bothManifestsValidateAnOptionalRepository() throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    try f.write(f.game(), "cartridge.xml")
    try f.write("Hello", "site/index.html")
    try f.write(f.controller(), "Controller.xml")
    let game = try Cartridge(at: f.checkout.appendingPathComponent("cartridge.xml"))
    let pad = try ControllerProfile(at: f.checkout)
    #expect(game.repository == f.source && pad.repository == f.source)
    for invalid in [
        "", "https://example.org/other/user", "git@github.com:a/b", "https://github.com/a/b?main",
        "<a>https://github.com/a/b</a>",
    ] {
        for (kind, xml) in [
            (PackageKind.game, f.game(repository: invalid)), (.controller, f.controller(repository: invalid)),
        ] {
            #expect(throws: (any Error).self) { try ReleaseInfo(kind: kind, data: Data(xml.utf8)) }
        }
    }
    for (kind, xml) in [(PackageKind.game, f.game()), (.controller, f.controller())] {
        let double = xml.replacingOccurrences(
            of: "</repository>", with: "</repository><repository>https://github.com/x/y</repository>")
        #expect(throws: (any Error).self) { try ReleaseInfo(kind: kind, data: Data(double.utf8)) }
        let legacy = xml.replacingOccurrences(of: "<repository>\(f.source.url)</repository>", with: "")
        #expect(try ReleaseInfo(kind: kind, data: Data(legacy.utf8)).repository == nil)
    }
    for malformed in [
        f.game(id: "Bad ID"), f.game(extra: "<title>two</title>"),
        f.game().replacingOccurrences(of: "site", with: "../site"),
        f.game().replacingOccurrences(of: "site", with: ".git"),
        f.game().replacingOccurrences(of: "offline", with: "all"), "<!DOCTYPE abc>" + f.game(),
        f.game().replacingOccurrences(of: "Test Game", with: "One\u{202e}Two"),
    ] {
        #expect(throws: (any Error).self) { try ReleaseInfo(kind: .game, data: Data(malformed.utf8)) }
    }
}

@Test func gitTreesExcludeLinksCollisionsAndPersonalFolders() throws {
    func tree(_ extra: String, mode: String = "100644", size: String = "3", kind: PackageKind = .game) -> Data {
        Data(("100644 blob a 4\t" + kind.manifest + "\0" + mode + " blob b " + size + "\t" + extra + "\0").utf8)
    }
    try GitCheckout.validateTree(tree("site/index.html"), kind: .game)
    try GitCheckout.validateTree(tree("MyPhotos/.gitkeep", size: "0", kind: .system), kind: .system)
    try GitCheckout.validateTree(tree("MyShops/.gitkeep", size: "0", kind: .system), kind: .system)
    for path in [
        "cartridge.xml", "CARTRIDGE.XML", "../../foo", "bad\\path", "bad:name", "a\nb", "app/.GIT/config",
        ".gitmodules", "site/.lfsconfig", "/.hidden",
    ] {
        #expect(throws: CartridgeError.self) { try GitCheckout.validateTree(tree(path), kind: .game) }
    }
    for area in [
        "MyPhotos/one.png", "mycontrollers/New/Controller.xml", "MyCartridges/game", "BUILD/TeleOS.app",
        ".build/secret", "MyPhotos/.gitkeep", "MyShops/.gitkeep", "myshops/Projects/Test/TeleOS-Shop.xml",
    ] {
        #expect(throws: CartridgeError.self) {
            try GitCheckout.validateTree(tree(area, kind: .system), kind: .system)
        }
    }
    for bad in [
        tree("file", mode: "120000"), tree("mod", mode: "160000"), tree("large", size: "999999999"),
        tree("bad", size: "-1"),
    ] {
        #expect(throws: CartridgeError.self) { try GitCheckout.validateTree(bad, kind: .game) }
    }
}

@Test func sharedFilesTrackNewerVersionsAndIndependentReminders() throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    try f.write(f.game("1.9"), "cartridge.xml")
    let local = try InstalledPackage(folder: f.checkout, kind: .game)
    func release(_ version: String) throws -> GitHubRelease {
        try GitHubRelease(
            repositoryID: 1, ownerID: 2,
            revision: GitRevision(source: f.source, branch: "main", commit: String(repeating: "b", count: 40)),
            info: ReleaseInfo(kind: .game, data: Data(f.game(version).utf8)))
    }
    let next = try release("1.10")
    #expect(local.revision == nil && local.source == f.source)
    #expect(try !local.hasUpdate(release("1.8")))
    #expect(try !local.hasUpdate(release("1.9")))
    #expect(try local.hasUpdate(next))
    var settings = UpdateReminders()
    settings.hide(local.id, version: local.reminderVersion(next))
    #expect(!settings.shows(local.id, version: "1.10"))
    #expect(settings.shows(local.id, version: "1.11"))
    settings.mute(local.id, enabled: true)
    #expect(!settings.shows(local.id, version: "2"))
    #expect(settings.shows(InstalledPackage.key(.controller, local.itemID), version: "2"))
    let data = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(UpdateReminders.self, from: data) == settings)
}

@Test func verifyAPIIdentityAndPinnedCommit() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.game(), "cartridge.xml")
    let release = try f.commit(repo)
    let data = Data(f.game().utf8)
    let client = UpdateFixture.api(release, data: data)
    let checked = try await client.release(source: f.source, kind: .game)
    #expect(checked == release)
    try checked.verify(release)
    let changed = UpdateFixture.api(release, data: data, owner: 123)
    let new = try await changed.release(source: f.source, kind: .game)
    #expect(!InstallReceipt(release).accepts(new))
    #expect(throws: CartridgeError.self) { try checked.verify(new) }
    let renamed = UpdateFixture.api(release, data: data, repoName: "example/Other")
    await #expect(throws: CartridgeError.self) { try await renamed.release(source: f.source, kind: .game) }
    let privateClient = GitHubClient { _, _ in throw GitHubUnavailable() }
    await #expect(throws: GitHubUnavailable.self) { try await privateClient.release(source: f.source, kind: .game) }
    let offline = GitHubClient { _, _ in throw URLError(.notConnectedToInternet) }
    await #expect(throws: CartridgeError.self) { try await offline.release(source: f.source, kind: .game) }
}
