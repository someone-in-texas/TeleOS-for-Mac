#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkLibrary(_ host: ConsoleWindow) async throws {
        let c = host.console
        try checkCheckoutFolders(c)
        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing sample game")
        }
        let ordered = c.games.map(\.id)
        let selected = c.selected?.id
        c.present(.details)
        try require(!c.choices.contains { $0.title.hasPrefix("Close Game") }, "Close offered with no session")
        c.dismissPanel()
        c.perform(.allGames)
        try require(c.choices.prefix(ordered.count).map(\.id) == ordered, "Default order changed")
        c.row = c.libraryGames.firstIndex { $0.id == game.id }!
        c.handle(.select)
        try require(
            c.choices.map(\.title) == ["Play", "Go To", "Developer Log", "Play Stats", "Save Data"], "Wrong action order")
        c.row = 3
        c.handle(.select)
        try require(c.stats.records[game.id] == nil && c.choices[c.row].title == "Back", "Unplayed record invented")
        try await pause(0.3)
        try capture(host.homeView, "game-stats-empty")
        c.handle(.back)
        try require(c.row == 3, "Lost stats row")
        c.handle(.back)
        try require(c.choices[c.row].id == game.id, "Lost game in library")
        let calendar = c.stats.calendar
        var history = PlayHistory()
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        for (offset, duration) in [(-12, 92.0), (-4, 3240), (-4, 3000), (-2, 287.0)] {
            history.record(
                id: game.id, title: game.title, seconds: duration,
                endingAt: calendar.date(byAdding: .day, value: offset, to: noon)!)
        }
        c.stats.setFixture(history)
        try require(c.stats.records[game.id]?.bestTime == 6240, "Incorrect daily total")
        for kind in LibraryOrder.allCases {
            try require(c.libraryOrder == kind, "Couldn't cycle through all orders")
            if kind == .time {
                try require(c.libraryGames.first?.id == game.id, "Duration sort")
                try await pause(0.3)
                try capture(host.homeView, "library")
            }
            c.handle(.next, fromController: true)
        }
        try require(c.libraryOrder == .home && c.games.map(\.id) == ordered, "Home changed with sort")
        c.handle(.left)
        try require(c.libraryOrder == .players, "Order didn't wrap")
        c.row = c.libraryGames.firstIndex { $0.id == game.id }!
        try await tap(1, c)
        try await pause(0.3)
        try capture(host.homeView, "library-actions")
        try await tap(13, c)
        try await tap(13, c)
        try await tap(1, c)
        try await wait("selected library log") { c.reader?.loading == false }
        try require(c.reader?.game.id == game.id && c.selected?.id == selected, "Log targeted the Home game")
        c.closeLog()
        try require(c.choices[c.row].title == "Developer Log", "Lost game on reader return")
        try await tap(13, c)
        try await tap(1, c)
        guard case .gameStats(game.id, true) = c.panel else { throw CartridgeError("Missing per-game stats") }
        try await pause(0.3)
        try capture(host.homeView, "game-stats")
        try await tap(1, c)
        try require(c.stats.filter == game.id && c.stats.day == c.stats.records[game.id]?.bestDay, "Wrong calendar")
        try await tap(0, c)
        try await tap(0, c)
        try await tap(0, c)
        try require(
            c.choices[c.row].id == game.id && c.selected?.id == selected && c.lastPlayed.isEmpty,
            "Statistics changed the shelf or lost the row")
        c.handle(.select)
        c.handle(.down)
        c.handle(.select)
        try require(
            c.panel == nil && c.selected?.id == game.id && c.tool == nil && c.session == nil, "Go To launched")
        c.perform(.allGames)
        c.row = c.libraryGames.firstIndex { $0.id == game.id }!
        c.handle(.select)
        c.handle(.select)
        let live = try await playing(c, id: game.id)
        c.home()
        c.perform(.allGames)
        c.row = c.libraryGames.firstIndex { $0.id == game.id }!
        c.handle(.select)
        try require(c.choices.first?.value == "Resume", "Missing resume hint")
        c.handle(.select)
        try require(c.session === live && c.state == .playing, "Play did not resume the suspended game")
        c.home()
        for confirm in [false, true] {
            try await tap(3, c)  // X on the simulated HORIPAD
            guard case .details = c.panel, c.choices.prefix(2).map(\.title) == ["Resume Game", "Close Game…"]
            else { throw CartridgeError("X did not place Close Game directly below Resume Game") }
            try await tap(13, c)
            if !confirm { try capture(host.homeView, "resume-close") }
            try await tap(1, c)
            guard case .closeGame(nil, nil) = c.panel, c.row == 0, c.choices[c.row].title == "Cancel",
                c.session === live && c.suspended
            else { throw CartridgeError("Close Game must ask first and default to Cancel") }
            if confirm {
                try await tap(13, c)
                try require(c.choices[c.row].danger, "Expected explicit close confirmation")
            } else {
                try capture(host.homeView, "close-confirmation")
            }
            try await tap(1, c)
            if !confirm {
                try require(c.panel == nil && c.session === live && c.suspended, "Cancel lost the game")
            }
        }
        try await wait("close library session") { c.session == nil }
        print("PASS library sort, Play, Go To, reader, best day, calendar, Back, resume and X close confirmation")
        try await checkOrbitRelay(c)
        try await checkLongShelf(host)
    }

    private static func checkLongShelf(_ host: ConsoleWindow) async throws {
        let c = host.console
        let fm = FileManager.default
        let root = c.personal.appendingPathComponent("MyCartridges", isDirectory: true)
        try require(c.testing && Library.discover(in: root).count == 1
            && c.games.first?.manifest.path.hasPrefix(root.path + "/") == true, "Expected one installed starter")
        // The preceding library checks leave the player-count order selected.
        c.libraryOrder = .home
        let bundled = c.games.count
        guard bundled <= 20 else { throw CartridgeError("Expected a small default test bundle") }
        func add(_ n: Int) throws {
            let folder = root.appendingPathComponent(String(format: "Sample%02d", n), isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let manifest = """
                <cartridge schema="1" id="example.shelf-\(n)">
                  <title>Sample \(n)</title><version>1</version><runtime type="web"/>
                </cartridge>
                """
            try Data(manifest.utf8).write(to: folder.appendingPathComponent("cartridge.xml"))
            try Data("<title>Sample</title>".utf8).write(to: folder.appendingPathComponent("index.html"))
        }
        for i in bundled..<20 { try add(i) }
        c.reloadLibrary()
        c.focusCard(19)
        c.handle(.right, fromController: true)
        try require(c.games.count == 20 && c.card == c.addGameCard && c.allGamesCard == nil,
            "Twenty games must lead straight to Add Game")
        try add(20)
        c.reloadLibrary()
        c.focusCard(19)
        let all = c.games.map(\.id)
        try require(all.count == 21 && c.selected?.id == all[19] && c.addGameCard == 21,
            "Only twenty covers should precede All Games and Add Game")
        c.handle(.right, fromController: true)
        c.handle(.details, fromController: true)
        try require(c.card == c.allGamesCard && c.selected == nil && c.panel == nil,
            "The library tile has no game details")
        try await pause(0.4)
        try capture(host.homeView, "home-all-games")
        c.handle(.select, fromController: true)
        guard case .library = c.panel else { throw CartridgeError("Missing All Games") }
        try require(c.row == 19 && c.choices[c.row].id == all[19], "Expected the twentieth game")
        try await pause(0.3)
        try capture(host.homeView, "library-twentieth")
        c.handle(.down, fromController: true)
        c.handle(.select, fromController: true)
        c.handle(.down, fromController: true)
        c.handle(.select, fromController: true)
        try require(c.panel == nil && c.selected?.id == all[20] && c.card == 19 && c.games.map(\.id) == all,
            "Go To must reveal the hidden game without reordering the library")
        c.handle(.right)
        c.handle(.right)
        c.handle(.right)
        try require(c.card == c.addGameCard && c.selected == nil, "Add Game must be the final card")
        c.handle(.left)
        c.handle(.select)
        c.sortLibrary(1)
        c.dismissPanel()
        c.startSelected()
        try require(c.row == 19 && c.choices[19].id == c.libraryGames[19].id, "Lost the current order")
        c.handle(.back)
        try require(c.card == c.allGamesCard && c.tool == nil, "Back must restore the shelf shortcut")
        c.perform(.allGames)
        try require(c.row == 0 && c.libraryGames.count == 21, "Footer must open the full list at the top")
        c.handle(.back)
        for i in bundled...20 {
            try fm.removeItem(at: root.appendingPathComponent(String(format: "Sample%02d", i)))
        }
        c.reloadLibrary()
        try require(c.games.count == bundled && c.allGamesCard == nil, "Shelf did not shrink after refresh")
        c.focusCard(0)
        c.handle(.details)
        guard let remove = c.choices.first(where: { $0.title == "Remove from Library" }) else {
            throw CartridgeError("Missing starter removal action")
        }
        remove.action()
        c.reloadLibrary()
        let setup = StarterLibrary(personal: c.personal, resources: Resources.root)
        let reinstalled = try setup.install()
        try require(!reinstalled && c.games.isEmpty && setup.configured, "Removed starter returned on refresh")
        print("PASS starter removal, preserved setup marker and empty shelf")
        print("PASS 20/21 games, controller shelf, twentieth row, hidden Go To, sort, Back and footer")
    }

    /// Launch just the bundled fixture in the disposable test session. Neither
    /// the validator nor the library scanner should run a listed game.
    private static func checkOrbitRelay(_ c: Console) async throws {
        let game = try Cartridge(
            at: Resources.shops.appendingPathComponent("Orbit Arcade/packages/Orbit Relay/cartridge.xml"))
        try require(!c.games.contains { $0.id == game.id }, "Listed game was installed automatically")
        c.play(game)
        let live = try await playing(c, id: game.id)
        let web = live.view
        try await webWait(web, "document.querySelector('#turns')?.textContent === '0 turns'")
        try await advance(c)
        try await tap(1, c)
        try await webWait(web, "document.querySelector('#turns').textContent === '1 turn'")
        try await tap(9, c)
        try await webWait(web, "document.querySelector('dialog').open")
        try await tap(1, c)
        try await webWait(web, "!document.querySelector('dialog').open")
        c.home()
        try await webWait(web, "TeleOS.suspended")
        c.resume()
        try require(c.session === live, "Orbit Relay lost its session")
        try await webWait(web, "!TeleOS.suspended && document.querySelector('#turns').textContent === '1 turn'")
        try await advance(c)
        for turns in [2, 3] {
            try await tap(15, c)
            for _ in 0..<turns { try await tap(1, c) }
        }
        try await webWait(
            web, "document.querySelector('main.won') && document.querySelector('#turns').textContent === '6 turns'")
        // Offscreen WebKit may not advance CSS transitions. On the finish
        // screen the beam must already be complete and all arrows point right.
        try await webWait(
            web,
            """
            document.querySelectorAll('.satellite i, #beam').length === 4 &&
            [...document.querySelectorAll('.satellite i, #beam')].every(element =>
                Math.abs(new DOMMatrix(getComputedStyle(element).transform).a - 1) < 0.001)
            """)
        try await snapshot(web, "orbit-relay")
        try await tap(1, c)
        try await webWait(web, "document.querySelector('#turns').textContent === '0 turns'")
        c.closeGame()
        try await wait("close Orbit Relay") { c.session == nil }
        try require(!c.games.contains { $0.id == game.id }, "Preview changed the game library")
        print("PASS bundled Orbit Relay, pause, suspend, six turns, replay and unchanged library")
    }

    private static func checkCheckoutFolders(_ console: Console) throws {
        let fm = FileManager.default
        let local =
            !Resources.bundled
            || fm.fileExists(atPath: Resources.root.appendingPathComponent("LocalCartridges.txt").path)
        let expected =
            local ? Resources.project : fm.homeDirectoryForCurrentUser.appendingPathComponent("Games/TeleOS")
        try require(Resources.personal.path == expected.path, "Incorrect personal folder")
        try require(
            Resources.personalShops.path == expected.appendingPathComponent("MyShops").path,
            "Incorrect personal shop folder")
        let sample = try ShopCatalog(at: Resources.shops.appendingPathComponent("Orbit Arcade"))
        try require(
            sample.entries.count == 2 && sample.entries.allSatisfy { $0.package != nil },
            "Missing offline shop example")
        let base = console.personal.appendingPathComponent("test-library")
        let project = base.appendingPathComponent("console")
        let folder = project.appendingPathComponent("MyCartridges")
        let legacy = base.appendingPathComponent("neighbor/cartridge.xml")
        let manifest = folder.appendingPathComponent("Example/cartridge.xml")
        try fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: legacy)
        try require(Resources.localManifests(in: project).isEmpty, "Scanned an unrelated sibling")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(".gitkeep"))
        try require(Resources.localManifests(in: project).isEmpty, "Placeholder is visible")
        try fm.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: manifest)
        try require(Resources.localManifests(in: project) == [manifest], "Personal library did not take priority")
        let shop = project.appendingPathComponent("MyShops/cartridge.xml")
        try fm.createDirectory(at: shop.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: shop)
        try require(
            Library.discover(in: project, excluding: ["myshops"]).isEmpty,
            "The example or a subscription entered the game library")
    }

    static func checkProfiles(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hub = c.hub
        try require(
            hub.catalog.profiles.count == 2 && hub.catalog.issues.isEmpty,
            "Expected both packaged profiles. \(hub.catalog.issues)")
        let source = Resources.project.appendingPathComponent("Examples/Controllers/Cloud Pad")
        c.perform(.controllers)
        c.importController(source)
        try require(hub.catalog.profiles.count == 2, "Import from the Home manager was still allowed")
        c.dismissPanel()
        c.perform(.settings)
        c.chooseCategory(.controllers, enter: true)
        c.focusSetting(c.choices.firstIndex { $0.id == "importController" }!)
        try await pause(0.3)
        try capture(host.homeView, "import-controller")
        try await tap(1, c)
        try require(host.window?.attachedSheet == nil, "Controller opened a picker")
        c.importController(source)
        try require(hub.catalog.profiles.count == 2, "Pad input installed a profile")
        c.usingPad = false
        c.displayMode(fullscreen: false, changing: true)
        c.importController(source)
        c.displayMode(fullscreen: true)
        c.chooseController()
        c.importController(source)
        try require(
            !c.importType.enabled && host.window?.attachedSheet == nil && hub.catalog.profiles.count == 2,
            "Full screen installed a controller")
        c.displayMode(fullscreen: false)
        c.focusSetting(c.choices.firstIndex { $0.id == "importController" }!)
        c.importController(source)
        guard case .controllerTypes = c.panel, hub.catalog.profiles.count == 3,
            let profile = hub.catalog.profiles.last, profile.id == "example.cloud-pad"
        else { throw CartridgeError("Windowed import failed") }
        try await pause(0.3)
        try capture(host.homeView, "controller-types")
        c.handle(.select)
        guard case .profile(profile.id) = c.panel else { throw CartridgeError("Missing controller details") }
        c.dismissPanel()
        let exists = hub.catalog.personal.appendingPathComponent(profile.name + "/Controller.xml")
        let initial = try Data(contentsOf: exists)
        c.importController(source)
        guard case .controllerProblem = c.panel else { throw CartridgeError("Duplicate installed") }
        try require(try Data(contentsOf: exists) == initial, "Import replaced a previous mapping")
        c.handle(.back)
        c.importController(
            Resources.project.appendingPathComponent("Examples/Controllers/Arcade Stick/Controller.xml"))
        try require(hub.catalog.profiles.count == 4, "File import failed")
        guard let stick = hub.catalog.profile(vendor: "Example Arcade Stick", category: "Stick"),
            let capture = profile.report?.decode(id: 1, bytes: [1, 0, 8, 8, 128, 128, 128, 128, 0, 0])
        else { throw CartridgeError("Couldn't read example mappings") }
        var click = PadState()
        click.buttons[11] = 1
        for (index, type, input) in [(1, stick, click), (2, profile, capture)] {
            hub.simulate(index: index, PadState(), profile: type)
            let previous = hub.frames
            hub.simulate(index: index, input)
            try require(c.gallery.writing && hub.frames == previous, "Capture mapping leaked to game")
            hub.simulate(index: index, PadState())
            try await wait("custom controller capture") { !c.gallery.writing }
            let files = try await c.gallery.store.index()
            try require(
                files.photos.count == index
                    && files.photos.allSatisfy {
                        $0.metadata.origin == PhotoOrigin(screen: "Controller Types", version: Resources.version)
                    }, "Custom mapping missed Capture")
            hub.simulate(index: index, nil)
        }
        let reloaded = ControllerHub(personal: c.personal)
        try require(reloaded.catalog.profiles == hub.catalog.profiles, "Reopening lost controller types")
        try FileManager.default.removeItem(at: exists.deletingLastPathComponent())
        c.choices.first { $0.id == "refreshTypes" }?.action()
        try require(hub.catalog.profiles.count == 3 && !hub.catalog.profiles.contains(profile), "Refresh failed")
        c.dismissPanel()
        try require(c.inSettings && c.choices[c.row].id == "importController", "Import lost its Settings parent")
        c.importController(Resources.project.appendingPathComponent("Examples/Controllers/Arcade Stick/Controller.xml"))
        guard case .controllerProblem = c.panel else { throw CartridgeError("Duplicate import not reported") }
        c.dismissPanel()
        try require(c.inSettings && c.choices[c.row].id == "importController", "Import error lost its parent")
        c.home()
        print("PASS controller packaging, file and folder import, reload, collision, desktop-only controls")
    }
}
#endif
