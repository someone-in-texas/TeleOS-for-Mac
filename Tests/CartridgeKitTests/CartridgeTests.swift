import Foundation
import Testing

@testable import CartridgeKit

private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    var game: URL { root.appendingPathComponent("Game") }
    var site: URL { game.appendingPathComponent("web") }
    var manifest: URL { game.appendingPathComponent("cartridge.xml") }

    init() throws {
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: site.appendingPathComponent("index.html"))
    }

    func write(_ xml: String) throws { try Data(xml.utf8).write(to: manifest) }
    func read(_ body: String = "", id: String = "test.game", attrs: String = "") throws -> Cartridge {
        try write(
            """
            <cartridge id="\(id)" schema="1">
              <title>Sky &amp; Sea</title>
              <runtime type="web" root="web" \(attrs)/>\(body)
            </cartridge>
            """)
        return try Cartridge(at: manifest)
    }

    deinit { try? fm.removeItem(at: root) }
}

@Test func updateMarkersFollowReleases() throws {
    let domain = "TeleOS.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let updates = GameUpdates(defaults: defaults)
    let f = try Fixture()
    let body = "<version>1.0</version><updated>2026-12-16</updated>"
    let initial = try f.read(body)
    #expect(!updates.isUnread(initial, lastPlayed: nil))
    #expect(updates.isUnread(initial, lastPlayed: Date(timeIntervalSince1970: 1)))
    updates.played(initial)
    let copied = try f.read(body + "<genre>Arcade</genre>")
    #expect(!updates.isUnread(copied, lastPlayed: Date()))
    let sameDay = try f.read(body.replacingOccurrences(of: "1.0", with: "1.1"))
    #expect(updates.isUnread(sameDay, lastPlayed: Date()))
    let newDay = try f.read(body.replacingOccurrences(of: "-16", with: "-17"))
    #expect(updates.isUnread(newDay, lastPlayed: Date()))
    try Data("new bundle".utf8).write(to: f.site.appendingPathComponent("index.html"))
    let rebuild = try f.read(body)
    #expect(updates.isUnread(rebuild, lastPlayed: Date()))
    updates.played(rebuild)
    updates.markUnread(rebuild)
    let restored = GameUpdates(defaults: UserDefaults(suiteName: domain)!)
    #expect(restored.isUnread(rebuild, lastPlayed: Date()))
    let other = try f.read(body, id: "other.game")
    #expect(!restored.isUnread(other, lastPlayed: nil))
    restored.played(rebuild)
    #expect(!updates.isUnread(rebuild, lastPlayed: Date()))
}

@Test func parseCartridge() throws {
    let f = try Fixture()
    let c = try f.read(
        """
        <updated>2026-12-15</updated>
        <players min="2" max="4"/>
        <input controllerPanel=".slot" gamepads="horipad-native" windowedOnly="#export, [data-import]"/>
        """, attrs: #"viewportWidth="1440" network="https" suspension="cooperative""#)
    #expect(c.title == "Sky & Sea")
    #expect(c.startURL.absoluteString == "teleos://test.game/index.html")
    #expect(c.site.path == f.site.resolvingSymlinksInPath().path)
    #expect(c.playerLabel == "2–4 players")
    #expect(c.updated == "2026-12-15")
    #expect(c.rawHoripad && c.controllerPanel == ".slot")
    #expect(c.windowedOnly == "#export, [data-import]")
    #expect(c.viewportWidth == 1440 && !c.managed && c.allowHTTPS)
}

@Test func malformedManifests() throws {
    let f = try Fixture()
    for id in ["Bad", ".game", "", "foo..bar", "a/b", "z-", "1234", "a@b", "a b", "a:bad"] {
        #expect(throws: (any Error).self) { try f.read(id: id) }
    }
    for body in [
        #"<players min="5" max="6"/>"#, #"<players min="2" max="1"/>"#,
        #"<players max="NaN"/>"#, "<updated>2025-02-29</updated>", "<title>Duplicate</title>",
        #"<icon encoding="base64">YnJva2Vu</icon>"#, #"<icon src="../photo.png"/>"#,
    ] {
        #expect(throws: (any Error).self) { try f.read(body) }
    }
    for attrs in [
        #"entry="../index.html""#, #"entry="https://example.com/index.html""#,
        #"entry="/index.html""#, #"entry="missing.html""#, #"viewportWidth="0""#,
        #"suspension="typo""#, #"network="all""#,
    ] {
        #expect(throws: (any Error).self) { try f.read(attrs: attrs) }
    }
    for xml in ["<broken>", "<cartridge/>", #"<!DOCTYPE x [<!ENTITY secret "text">]><cartridge/>"#] {
        try f.write(xml)
        #expect(throws: (any Error).self) { try Cartridge(at: f.manifest) }
    }
}

@Test func symlinksAndAssetBoundary() throws {
    let f = try Fixture()
    let c = try f.read()
    try f.fm.createSymbolicLink(at: f.site.appendingPathComponent("leak"), withDestinationURL: f.manifest)
    try f.fm.createSymbolicLink(at: f.site.appendingPathComponent("folder"), withDestinationURL: f.game)
    for path in ["../cartridge.xml", "leak", "folder/cartridge.xml", "/etc/hosts", "x//y", "."] {
        #expect(throws: (any Error).self) { try LocalFile.resolve(path, under: c.site) }
    }
    for raw in [
        "teleos://test.game/%2e%2e/cartridge.xml", "teleos://test.game/leak",
        "teleos://another.game/index.html", "teleos://test.game:1234/index.html",
        "https://test.game/index.html", "teleos://fake@test.game/index.html",
    ] {
        #expect(throws: (any Error).self) { try Asset.load(URLRequest(url: URL(string: raw)!), game: c) }
    }
    var post = URLRequest(url: c.startURL)
    post.httpMethod = "POST"
    #expect(throws: (any Error).self) { try Asset.load(post, game: c) }
}

@Test func requestsAndSeeking() throws {
    let f = try Fixture()
    let c = try f.read()
    let home = try Asset.load(URLRequest(url: c.startURL), game: c)
    #expect(home.status == 200 && home.data == Data("hello".utf8))
    #expect(home.headers["Content-Security-Policy"]?.contains("https:") == false)
    try Data("abcdefghij".utf8).write(to: f.site.appendingPathComponent("intro movie.mp4"))
    var request = URLRequest(url: URL(string: "teleos://test.game/intro%20movie.mp4?v=1")!)
    for (range, want) in [("2-5", "cdef"), ("7-", "hij"), ("-3", "hij"), ("8-99", "ij"), ("-99", "abcdefghij")] {
        request.setValue("bytes=" + range, forHTTPHeaderField: "Range")
        let response = try Asset.load(request, game: c)
        #expect(response.status == 206)
        #expect(response.headers["Content-Type"] == "video/mp4")
        #expect(response.headers["Content-Length"] == String(want.count))
        #expect(response.data == Data(want.utf8))
    }
    for range in ["bytes=10-", "bytes=-0", "bytes=2-1", "bytes=1-2,4-6", "bytes=foo", "bits=0-2"] {
        request.setValue(range, forHTTPHeaderField: "Range")
        let response = try Asset.load(request, game: c)
        #expect(response.status == 416 && response.headers["Content-Range"] == "bytes */10")
    }
    request.setValue(nil, forHTTPHeaderField: "Range")
    request.httpMethod = "HEAD"
    let head = try Asset.load(request, game: c)
    #expect(head.data.isEmpty && head.headers["Content-Length"] == "10")
}

@Test func discoveryAndRecents() throws {
    let a = try Fixture()
    let b = try Fixture()
    let duplicate = try Fixture()
    let bad = try Fixture()
    let one = try a.read(id: "game.a")
    let two = try b.read(id: "game.b")
    _ = try duplicate.read(id: "game.b")
    try bad.write("<broken/>")
    let urls = Library.discover(in: a.root) + [a.manifest, b.manifest, duplicate.manifest, bad.manifest]
    let library = Library(manifests: urls, lastPlayed: [:])
    #expect(library.games.map(\.id) == [one.id, two.id])
    #expect(library.issues.count == 2)
    let recent = Library(manifests: urls, lastPlayed: [one.id: .distantPast, two.id: Date()])
    #expect(recent.games.map(\.id) == [two.id, one.id])
}

@Test func movedCheckoutKeepsItsOriginAndSharesOneCoverWithItsLibraryLink() throws {
    let shelf = try Fixture()
    let original = try shelf.read(id: "game.first")
    let local = shelf.root.appendingPathComponent("MyCartridges")
    let links = shelf.root.appendingPathComponent("Games/TeleOS")
    let fm = shelf.fm
    try fm.createDirectory(at: local, withIntermediateDirectories: true)
    try fm.createDirectory(at: links, withIntermediateDirectories: true)
    let checkout = local.appendingPathComponent("first")
    try fm.moveItem(at: shelf.game, to: checkout)
    try fm.createSymbolicLink(at: links.appendingPathComponent("First Game"), withDestinationURL: checkout)

    func refresh() -> Library {
        Library(
            manifests: Library.discover(in: local) + Library.discover(in: links),
            lastPlayed: [original.id: .distantPast])
    }
    let first = refresh()
    #expect(first.games.map(\.id) == [original.id])
    #expect(first.issues.isEmpty)
    let moved = try #require(first.games.first)
    #expect(moved.startURL == original.startURL)
    let page = try Asset.load(URLRequest(url: original.startURL), game: moved)
    #expect(page.data == Data("hello".utf8))

    let game = try Fixture()
    _ = try game.read(id: "game.second")
    try fm.moveItem(at: game.game, to: local.appendingPathComponent("second"))
    let both = refresh()
    #expect(both.games.map(\.id) == ["game.second", original.id])
    #expect(both.issues.isEmpty)
}

@Test func unplayedLeadUntilFirstPlay() throws {
    let fixtures = try (0..<4).map { _ in try Fixture() }
    let ids = ["game.a", "game.b", "game.c", "game.d"]
    for (file, id) in zip(fixtures, ids) { _ = try file.read(id: id) }
    let manifests = fixtures.map(\.manifest)
    var dates: [String: Date] = ["game.a": .distantPast, "game.c": .distantFuture]
    let first = Library(manifests: manifests, lastPlayed: dates).games
    #expect(first.map(\.id) == ["game.b", "game.d", "game.c", "game.a"])
    #expect(
        Library.ordered(first, lastPlayed: dates, unplayedFirst: false).map(\.id)
            == ["game.c", "game.a", "game.b", "game.d"])

    dates["game.b"] = Date(timeIntervalSince1970: 1)
    let next = Library.ordered(first, lastPlayed: dates)
    #expect(next.map(\.id) == ["game.d", "game.c", "game.b", "game.a"])
    #expect(Library(manifests: manifests, lastPlayed: dates).games.map(\.id) == next.map(\.id))
    dates["game.d"] = dates["game.b"]
    let allPlayed = Library(manifests: manifests, lastPlayed: dates)
    #expect(allPlayed.games.map(\.id) == ["game.c", "game.b", "game.d", "game.a"])
}

@Test func lanternIslesIconIsEmbeddedAndReadable() throws {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Examples/LanternIsles/cartridge.xml")
    let f = try Fixture()
    try Data("log".utf8).write(to: f.site.appendingPathComponent("developer-log.html"))
    try f.fm.moveItem(at: f.site, to: f.game.appendingPathComponent("site"))
    try f.fm.copyItem(at: source, to: f.manifest)
    let game = try Cartridge(at: f.manifest)
    #expect(game.title == "Lantern Isles" && !game.rawHoripad && game.managed)
    #expect((game.icon?.count ?? 0) > 100_000)
}

@Test func localDeveloperLogReloadsFromDisk() throws {
    let f = try Fixture()
    let file = f.site.appendingPathComponent("updates.html")
    try Data("first".utf8).write(to: file)
    let c = try f.read(#"<developerLog src="updates.html"/>"#)
    let url = try #require(c.logURL)
    let request = URLRequest(url: url)
    let first = try Asset.load(request, game: c)
    #expect(first.data == Data("first".utf8) && first.headers["Cache-Control"] == "no-store")
    try Data("second".utf8).write(to: file, options: .atomic)
    #expect(try Asset.load(request, game: c).data == Data("second".utf8))
    #expect(throws: (any Error).self) { try f.read(#"<developerLog src="../log.html"/>"#) }
    #expect(throws: (any Error).self) { try f.read(#"<developerLog src="https://example.com/log.html"/>"#) }
}

@Test func directLogSourceAndBuildImports() throws {
    let f = try Fixture()
    let source = f.game.appendingPathComponent("log.html")
    let assets = f.game.appendingPathComponent("public")
    let compiled = f.site.appendingPathComponent("assets")
    try f.fm.createDirectory(at: assets, withIntermediateDirectories: true)
    try f.fm.createDirectory(at: compiled, withIntermediateDirectories: true)
    try Data("compiled".utf8).write(to: f.site.appendingPathComponent("log.html"))
    try Data("live".utf8).write(to: source)
    try Data("original".utf8).write(to: assets.appendingPathComponent("photo.jpg"))
    let js = compiled.appendingPathComponent("log-01.js")
    try Data("export {}".utf8).write(to: js)
    try Data().write(to: compiled.appendingPathComponent("log-02.css"))
    let game = try f.read(
        """
        <developerLog src="log.html">
          <source html="log.html" assets="public">
            <import path="src/log.ts" bundle="assets/log-*.js"/>
            <import path="src/log.css" bundle="assets/log-*.css"/>
          </source>
        </developerLog>
        """)
    let files = try #require(game.logSource).resolve(in: game)
    let request = URLRequest(url: try #require(game.logURL))
    #expect(try Asset.load(request, game: game).data == Data("compiled".utf8))
    #expect(try Asset.load(request, game: game, log: files).data == Data("live".utf8))
    try Data("new article".utf8).write(to: source, options: .atomic)
    #expect(try Asset.load(request, game: game, log: files).data == Data("new article".utf8))
    func get(_ path: String, using files: LogFiles? = nil) throws -> Asset {
        let url = game.startURL.deletingLastPathComponent().appendingPathComponent(path)
        return try Asset.load(URLRequest(url: url), game: game, log: files)
    }
    #expect(try get("photo.jpg", using: files).data == Data("original".utf8))
    #expect(try get("src/log.ts", using: files).data == Data(#"import "/assets/log-01.js";"#.utf8))
    #expect(try get("src/log.css", using: files).headers["Content-Type"] == "text/css")
    #expect(throws: (any Error).self) { try get("photo.jpg") }
    #expect(throws: (any Error).self) { try get("cartridge.xml", using: files) }
    try f.fm.createSymbolicLink(at: assets.appendingPathComponent("bad"), withDestinationURL: f.manifest)
    #expect(throws: (any Error).self) { try get("bad", using: files) }
    try f.fm.moveItem(at: js, to: compiled.appendingPathComponent("log-03.js"))
    let update = try #require(game.logSource).resolve(in: game)
    #expect(try get("src/log.ts", using: update).data == Data(#"import "/assets/log-03.js";"#.utf8))
    try Data().write(to: js)
    #expect(throws: (any Error).self) { try game.logSource?.resolve(in: game) }
}

@Test func invalidLogPathsAndChangingSymlinks() throws {
    let f = try Fixture()
    try Data().write(to: f.site.appendingPathComponent("updates.html"))
    for fragment in [
        #"<source html="../outside.html"/>"#, #"<source html="file.html" assets="."/>"#,
        #"<source html="a.html"><import path="x" bundle="../outside.js"/></source>"#,
        #"<source html="a.html"><import path="../x.ts" bundle="ok.js"/></source>"#,
        #"<source html="a.html"><import path="x" bundle="script.sh"/></source>"#,
    ] {
        #expect(throws: (any Error).self) {
            try f.read("<developerLog src=\"updates.html\">\(fragment)</developerLog>")
        }
    }
    #expect(throws: (any Error).self) { try f.read(#"<developerLog src="index.html"/>"#) }
    let game = try f.read()
    try f.fm.moveItem(at: f.site, to: f.game.appendingPathComponent("old"))
    try Data("outside".utf8).write(to: f.root.appendingPathComponent("index.html"))
    try f.fm.createSymbolicLink(at: f.site, withDestinationURL: f.root)
    #expect(throws: (any Error).self) { try Asset.load(URLRequest(url: game.startURL), game: game) }
}

@Test func allGamesOrdersUseTheRightDatesAndKeepShelfOrderForTies() throws {
    let f = try Fixture()
    func game(_ id: String, _ title: String, _ players: Int, _ date: String?) throws -> Cartridge {
        let updated = date.map { "<updated>\($0)</updated>" } ?? ""
        try f.write(
            """
            <cartridge id="game.\(id)" schema="1">
              <title>\(title)</title><players min="1" max="\(players)"/>\(updated)
              <runtime type="web" root="web"/>
            </cartridge>
            """)
        return try Cartridge(at: f.manifest)
    }
    let a = try game("a", "Circuit 2", 1, "2025-01-05")
    let b = try game("b", "Circuit 12", 2, nil)
    let c = try game("c", "Air", 1, "2026-10-01")
    let d = try game("d", "Stars", 4, "2026-10-01")
    let shelf = [d, b, c, a]
    let calendar = PlayHistory.calendar
    func day(_ n: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: n, hour: 14))!
    }
    var history = PlayHistory()
    for (game, n, seconds) in [(b, 7, 50), (c, 4, 700), (a, 1, 300), (a, 3, 250), (b, 8, 500)] {
        history.record(
            id: game.id, title: game.title, seconds: Double(seconds), endingAt: day(n), calendar: calendar)
    }
    let records = history.records(calendar: calendar)
    func order(_ mode: LibraryOrder) -> [String] {
        mode.ordered(shelf, records: records, lastPlayed: [a.id: day(3), b.id: day(8)]).map(\.id)
    }
    #expect(order(.home) == [d.id, b.id, c.id, a.id])
    #expect(order(.title) == [c.id, a.id, b.id, d.id])
    #expect(order(.first) == [a.id, c.id, b.id, d.id])
    #expect(order(.recent) == [b.id, c.id, a.id, d.id])
    #expect(order(.time) == [c.id, b.id, a.id, d.id])
    #expect(order(.days) == [b.id, a.id, c.id, d.id])
    #expect(order(.updated) == [d.id, c.id, a.id, b.id])
    #expect(order(.players) == [d.id, b.id, c.id, a.id])
}

@Test func migrationNeedsAValidSaveContractAndOnlyBoundedLocalKeys() throws {
    let fixture = try Fixture()
    let rules = #"{"type":"object","properties":{},"additionalProperties":false}"#
    try Data(rules.utf8).write(to: fixture.site.appendingPathComponent("rules.json"))
    let saves = #"<portableSaves api="1" model="independent" slots="2" schema="1" validator="rules.json"/>"#
    let text = #"{"version":1,"slots":[{"slot":2,"keys":["old","copy"],"maxBytes":512,"versions":{"v":1}}]}"#
    let file = fixture.site.appendingPathComponent("teleos-save-migration.json")
    let original = try fixture.read(saves)
    #expect(original.portableSaves?.migration == nil)
    #expect(original.saveInputsMatch())
    try Data(text.utf8).write(to: file)
    #expect(!original.saveInputsMatch())
    let checked = try fixture.read(saves)
    #expect(checked.portableSaves?.migration == text)
    #expect(checked.saveInputsMatch())
    try Data((rules + " ").utf8).write(to: fixture.site.appendingPathComponent("rules.json"))
    #expect(!checked.saveInputsMatch())
    try Data(rules.utf8).write(to: fixture.site.appendingPathComponent("rules.json"))
    try Data(text.replacing("512", with: "513").utf8).write(to: file)
    #expect(!checked.saveInputsMatch())
    #expect(throws: (any Error).self) { try fixture.read() }
    for invalid in [
        text + text, "", String(repeating: " ", count: 32769),
        text.replacing("old", with: "teleos://other/key"), text.replacing("copy", with: "old"),
        text.replacing("512", with: "0"), text.replacing(#""slot":2"#, with: #""slot":3"#)
    ] {
        try Data(invalid.utf8).write(to: file)
        #expect(throws: (any Error).self) { try fixture.read(saves) }
    }
    try Data([0xff]).write(to: file)
    #expect(throws: (any Error).self) { try fixture.read(saves) }
    try fixture.fm.removeItem(at: file)
    #expect(!checked.saveInputsMatch())
    let other = fixture.root.appendingPathComponent("other.json")
    try Data(text.utf8).write(to: other)
    try fixture.fm.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(!original.saveInputsMatch())
    #expect(throws: (any Error).self) { try fixture.read(saves) }
}
