#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    static func checkMissingLog(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let game = NSApp.mainMenu?.item(withTitle: "Game")?.submenu,
            let command = game.item(withTitle: "Developer Log")
        else { throw CartridgeError("Missing log command") }
        let noLog = c.card
        guard let logged = c.games.firstIndex(where: { $0.logURL != nil }) else {
            throw CartridgeError("The checks need a game with a developer log")
        }
        c.focusCard(logged)
        game.update()
        try require(command.isEnabled && c.logGame?.logURL != nil, "Available game log was disabled")
        c.toast = nil
        for (index, name) in [(c.games.count, "add-game"), (noLog, "no-log")] {
            c.usingPad = false
            c.pointerNavigation = true
            c.hoverCard(index, over: true)
            try await wait("Hover selection for \(name)") { c.card == index }
            c.hoverCard(index, over: false)
            game.update()
            try require(!command.isEnabled && c.logGame?.logURL == nil, "Unavailable log enabled for \(name)")
            c.openLog()
            try require(c.tool == nil && c.reader == nil, "Disabled log took focus or opened")
            try await pause(0.25)
            try capture(host.homeView, name)
            c.handle(.down)
            c.handle(.right)
            try require(c.tool == .gallery, "Gallery depended on the selected game")
            try await tap(14, c)
            try require(c.tool == .controllers, "Controller could not navigate back from Gallery")
            c.handle(.up)
        }
        print("PASS disabled Developer Log on hover, Add Game, menu and keyboard/controller navigation")
    }

    static func checkConsoleHistory(_ host: ConsoleWindow) async throws {
        let c = host.console
        c.perform(.settings)
        c.chooseCategory(.help, enter: true)
        guard let index = c.choices.firstIndex(where: { $0.id == "teleOSLog" }) else {
            throw ShopSourceError.invalid
        }
        c.row = index
        c.handle(.select)
        guard case .teleOSLog = c.panel else { throw CartridgeError("Missing TeleOS log") }
        let notes = TeleOSRelease.all
        try require(
            notes.first?.version == Resources.version && notes.first?.build == Resources.build
                && notes.count == Set(notes.map(\.version)).count && notes.allSatisfy { !$0.changes.isEmpty }
                && notes.first?.detail != nil && notes.last?.detail == nil, "Incomplete TeleOS history")
        try await pause(0.32)
        try capture(host.homeView, "teleos-history")
        try await tap(13, c)
        try require(c.releaseIndex == 1, "Controller did not choose an earlier version")
        c.handle(.next)
        try require(c.releaseIndex == 6, "Shoulder did not skip versions")
        c.showRelease(notes.count - 1)
        c.handle(.down)
        try require(c.releaseIndex == notes.count - 1, "Past the first release")
        try await pause(0.28)
        try capture(host.homeView, "teleos-history-first")
        c.handle(.back)
        try require(c.inSettings && c.choices[c.row].id == "teleOSLog", "Wrong settings return")
        c.handle(.select)
        try require(c.releaseIndex == 0, "Did not return to the installed build")
        c.handle(.select)
        try require(c.inSettings && c.choices[c.row].id == "teleOSLog", "Done lost focus")
        print("PASS dedicated TeleOS log, optional details, previous releases, controller navigation and focus")
    }

    static func checkTeleOSLog(_ host: ConsoleWindow) async throws {
        let c = host.console
        let session = c.session
        let prior = c.lastPlayed
        c.displayMode(fullscreen: true)
        c.perform(.settings)
        c.chooseCategory(.help, enter: true)
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            let logIndex = c.choices.firstIndex(where: { $0.id == "teleOSLog" }),
            let link = c.choices.last, link.id == "website", !link.available(toPad: false),
            c.choices[logIndex].detail == "Version \(version)  ·  Build \(build)"
        else { throw CartridgeError("Incorrect build information in Settings") }
        for _ in 0..<logIndex { c.handle(.down) }
        try await pause(0.3)
        try capture(host.homeView, "settings-build")
        try await tap(1, c)
        guard case .teleOSLog = c.panel else { throw CartridgeError("Missing TeleOS log") }
        try await pause(0.25)
        try capture(host.homeView, "teleos-log")
        try await tap(0, c)
        guard case .settings = c.panel, c.choices[c.row].id == "teleOSLog" else {
            throw CartridgeError("B did not restore the TeleOS log row")
        }
        c.handle(.select)
        c.handle(.select)
        guard case .settings = c.panel else { throw CartridgeError("Done did not return to Settings") }
        c.dismissPanel()
        c.displayMode(fullscreen: false)
        try require(
            c.reader == nil && c.suspended && c.session === session && c.lastPlayed == prior,
            "TeleOS log disturbed a suspended cartridge")
        print("PASS TeleOS Developer Log, version \(version), build \(build), Back and Done with a suspended game")
    }

    /// Independent of local games. Test both a raw browser entry and a
    /// temporary developer project with an edited HTML file and its own clock.
    static func checkDeveloperFlow(_ host: ConsoleWindow) async throws {
        let console = host.console
        guard let comet = console.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing bundled example")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let standalone = WKWebView(frame: NSRect(x: 0, y: 0, width: 980, height: 600), configuration: config)
        host.window?.contentView?.addSubview(standalone, positioned: .below, relativeTo: host.homeView)
        let file = try LocalFile.resolve(comet.entry, under: comet.site)
        standalone.loadFileURL(file, allowingReadAccessTo: comet.site)
        try await webWait(
            standalone,
            """
            location.protocol === 'file:' && !('TeleOS' in window) &&
            document.querySelector('canvas')?.dataset.state === 'title' &&
            getComputedStyle(document.body).backgroundImage.includes('canyon.jpg')
            """)
        _ = try await js(
            standalone, "['start','launch','pause'].forEach(id => document.getElementById(id).click())")
        try await webWait(standalone, "document.querySelector('canvas').dataset.state === 'paused'")
        standalone.removeFromSuperview()
        print("PASS standalone file launch without console injection")

        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("teleos-fixture-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let manifest = folder.appendingPathComponent("cartridge.xml")
        let definition =
            """
            <cartridge schema="1" id="qa.clock">
              <title>Test Clock</title><version>1</version>
              <runtime type="web" suspension="cooperative" viewportWidth="1000"/>
              <players min="1" max="2"/>
              <input gamepads="horipad-native" windowedOnly=".upload:enabled"/>
            </cartridge>
            """
        try Data(definition.utf8).write(to: manifest)
        let page = folder.appendingPathComponent("index.html")
        try Data(
            """
            <!doctype html><meta charset="utf-8"><title>Clock</title>
            <script>
              window.lifecycle = [];
              for (const e of ['suspend','resume','close']) {
                window.addEventListener('teleos:' + e, () => lifecycle.push(e))
              }
              window.addEventListener('pagehide', () => lifecycle.push('hide'))
              window.modes = []
              window.addEventListener('teleos:fullscreenchange', () => modes.push(TeleOS.fullscreen))
            </script>
            <body>
              <button class="upload">Upload</button><input type="file">
              <button id="locked" data-teleos-windowed disabled>Locked</button>
              <a href="index.html" download>File</a>
              <button id="normal">Play</button>
            </body>
            """.utf8
        ).write(to: page)
        let log = folder.appendingPathComponent("entries.html")
        func editLog(_ text: String) throws {
            try Data(
                """
                <!doctype html><meta charset="utf-8"><title>Latest</title>
                <main><h1>\(text)</h1><a href="index.html#level2" target="_blank">Play</a></main>
                """.utf8
            ).write(to: log, options: .atomic)
        }
        try editLog("One")
        let count = console.games.count
        console.add(folder)
        try require(console.games.count == count + 1 && console.selected?.id == "qa.clock", "Add Game failed")
        try await checkMissingLog(host)
        // A failed validation must not give a cartridge its first play date.
        try Data("<broken/>".utf8).write(to: manifest, options: .atomic)
        console.startSelected()
        guard case .problem = console.panel else { throw CartridgeError("Expected an invalid launch") }
        console.dismissPanel()
        try require(console.lastPlayed["qa.clock"] == nil, "A failed launch counted as play")
        let withLog = definition.replacingOccurrences(
            of: "</cartridge>", with: #"<developerLog src="entries.html"/></cartridge>"#)
        try Data(withLog.utf8).write(to: manifest, options: .atomic)
        console.reloadLibrary()
        try require(console.selected?.id == "qa.clock", "Refresh lost external game")
        try require(console.logGame?.logURL != nil, "Refresh did not enable new log")
        console.present(.details)
        guard let mark = console.choices.first(where: { $0.title == "Mark as Unread" }) else {
            throw CartridgeError("No unread action")
        }
        let recents = console.lastPlayed
        mark.action()
        console.reloadLibrary()
        try require(console.unread.contains("qa.clock") && recents == console.lastPlayed, "Unread did not persist")
        console.openLog()
        guard let reader = console.reader else { throw CartridgeError("No temporary log") }
        try await webWait(reader.view, "!('TeleOS' in window) && document.querySelector('h1')?.innerText === 'One'")
        try editLog("Two")
        console.handle(.details)
        try await webWait(reader.view, "document.querySelector('h1')?.innerText === 'Two'")
        print("PASS latest local HTML after atomic replacement and reader reload")
        try require(console.unread.contains("qa.clock"), "Reading a log cleared the update dot")
        try require(console.lastPlayed["qa.clock"] == nil, "Reading an unread game log counted as play")
        // A personal profile with the same name as the HORIPAD must
        // still deliver standard axes to a cartridge using legacy input.
        let lookalike = folder.appendingPathComponent("Controller.xml")
        try Data(
            """
            <controller schema="1" id="qa.lookalike" name="\(SwitchPad.horipad.gamepadID)"
                        version="1" driver="gamecontroller" layout="switch">
              <match vendor="Test Controller"/>
            </controller>
            """.utf8
        ).write(to: lookalike)
        console.hub.simulate(index: 1, PadState(), profile: try ControllerProfile(at: lookalike))
        let layouts = """
            (() => {
                const [direct, personal] = navigator.getGamepads()
                return direct?.id === personal?.id && direct.mapping === '' && direct.axes.length === 5 &&
                    personal.mapping === 'standard' && personal.axes.length === 4
            })()
            """
        _ = try await js(reader.view, "document.querySelector('a').click()")
        let live = try await playing(console, id: "qa.clock")
        try require(!console.unread.contains("qa.clock"), "Playing an update did not clear its dot")
        let v = live.view
        try await webWait(v, "location.hash === '#level2' && TeleOS.id === 'qa.clock' && !TeleOS.suspended")
        try await webWait(v, layouts)
        console.displayMode(fullscreen: false, changing: true)
        console.displayMode(fullscreen: true)
        try await webWait(
            v,
            """
            TeleOS.fullscreen && document.querySelector('html[data-teleos-fullscreen]') &&
            document.querySelector('.upload').disabled && document.querySelector('input').disabled &&
            document.querySelector('a').inert && !document.querySelector('#normal').disabled
            """)
        _ = try await js(
            v,
            """
            document.querySelector('input').disabled = false
            document.body.insertAdjacentHTML('beforeend', '<div><button data-teleos-windowed id="later">Save</button></div>')
            """)
        try await webWait(
            v, "document.querySelector('#later').disabled && document.querySelector('input').disabled")
        console.displayMode(fullscreen: true, changing: true)
        console.displayMode(fullscreen: false)
        try await webWait(
            v,
            """
            !TeleOS.fullscreen && !document.querySelector('.upload').disabled && !document.querySelector('a').inert &&
            !document.querySelector('input').disabled && !document.querySelector('#later').disabled &&
            document.querySelector('#locked').disabled && !document.querySelector('[data-teleos-disabled]') &&
            modes.join(',') === 'true,false'
            """)
        print("PASS full-screen control restrictions and restoration of original game state")
        let supportsZoom = live.view.frame.width > 1000 && live.view.frame.height >= 570
        if supportsZoom {
            try require(v.pageZoom > 1, "TV zoom did not enlarge the game")
            console.tvScale = false
            try require(v.pageZoom == 1, "Disabling TV zoom did not reset scale")
            console.tvScale = true
        }
        _ = try await js(v, "TeleOS.home(); true")
        try await wait("cooperative Home") { console.suspended }
        try await webWait(v, "TeleOS.suspended && lifecycle.join(',') === 'suspend'")
        try await webWait(v, layouts)
        let firstPlay = console.games.map(\.id)
        try require(
            firstPlay.last == "qa.clock" && console.selected?.id == "qa.clock"
                && console.lastPlayed["qa.clock"] != nil,
            "Unplayed titles must precede the selected suspended game")
        let restored = Console(defaults: console.defaults, testing: true)
        try require(
            restored.games.map(\.id) == firstPlay && restored.lastPlayed == console.lastPlayed,
            "A new console lost the first play or shelf order")
        console.reducedMotion = true
        try await pause(0.3)
        try capture(host.homeView, "new-games-steady")
        console.reducedMotion = false
        try await checkTeleOSLog(host)
        let revised = withLog.replacingOccurrences(of: "<version>1</version>", with: "<version>2</version>")
        try Data(revised.utf8).write(to: manifest, options: .atomic)
        console.checkForUpdates()
        try require(console.unread.contains("qa.clock"), "New release missing on Home")
        try require(
            console.games.map(\.id) == firstPlay && console.selected?.id == "qa.clock"
                && console.lastPlayed["qa.clock"] != nil,
            "An update returned a played game to the new group")
        print("PASS first play, restored Home order and independent new and updated markers")
        console.resume()
        try require(console.unread.contains("qa.clock"), "Old suspended session cleared a newer release")
        try await webWait(v, "!TeleOS.suspended && lifecycle.join(',') === 'suspend,resume'")
        try await webWait(v, layouts)
        try require(live.game.version == "1" && console.selected?.version == "2", "No version difference")
        console.handle(.capture)
        try await wait("capture after game update") { !console.gallery.writing }
        let photos = try await console.gallery.store.index().photos
        try require(
            photos.count == 1 && photos.first?.metadata.origin == PhotoOrigin(game: live.game),
            "Capture used the shelf version rather than the suspended session")
        print("PASS verified legacy mapping and foreground version after a shelf update")
        console.closeGame()
        try await wait("cooperative game close") { console.session == nil }
        try await webWait(v, "lifecycle.join(',') === 'suspend,resume,close,hide'")
        console.forgetSelected()
        try require(
            console.games.count == count && fm.fileExists(atPath: manifest.path), "Removing a game deleted files")
        print("PASS external library, play link, TV scale, lifecycle events and safe removal")
        guard let position = console.games.firstIndex(where: { $0.id == comet.id }) else {
            throw CartridgeError("Bundled cartridge disappeared")
        }
        console.focusCard(position)
        console.present(.details)
        console.choices.first { $0.title == "Mark as Unread" }?.action()
        try require(console.unread.contains(comet.id), "Could not mark Comet Run unread")
        console.toast = nil
        try await pause(0.35)
        try capture(host.homeView, "update-dot")
        print("PASS unread marker, log, launch, manifest update and old session resume")
    }
}
#endif
