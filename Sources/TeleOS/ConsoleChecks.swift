#if DEBUG
import AppKit
import CartridgeKit
import WebKit

/// Real NSWindow and WKWebView checks with isolated defaults, disposable
/// WebKit stores, simulated controllers and no browser session or HTTP server.
@MainActor
enum ConsoleChecks {
    static let folder = Resources.project.appendingPathComponent(".build/previews")
    static let quick = CommandLine.arguments.contains("--quick")
    static let logOnly = CommandLine.arguments.contains("--log-only")
    static let sampleOnly = CommandLine.arguments.contains("--sample-only")
    // On a headless build machine WebKit never vends display frames. Supply a
    // test display clock and page visibility only in this ephemeral test view.
    static func installTestClock(_ config: WKWebViewConfiguration) {
        print("Using simulated foreground and offscreen clock")
        config.preferences.inactiveSchedulingPolicy = .none
        config.userContentController.addUserScript(
            WKUserScript(
                source: """
                    (() => {
                        Object.defineProperty(document, 'hidden', {value: false});
                        Object.defineProperty(document, 'visibilityState', {value: 'visible'});
                        const real = performance.now.bind(performance);
                        let jump = 0;
                        const now = () => real() + jump;
                        Object.defineProperty(performance, 'now', {value: now, configurable: true});
                        const later = setTimeout.bind(window);
                        const clear = clearTimeout.bind(window);
                        const frames = new Map();
                        window.cancelAnimationFrame = id => { clear(id); frames.delete(id) };
                        window.requestAnimationFrame = fn => {
                            const id = later(() => { frames.delete(id); fn(now()) }, 16);
                            frames.set(id, fn);
                            return id
                        };
                        window.advanceTestDisplay = count => {
                            for (let i = 0; i < count; i++) {
                                jump += 50;
                                for (const [id, tick] of [...frames]) {
                                    clear(id)
                                    frames.delete(id)
                                    tick(now())
                                }
                            }
                        }
                    })()
                    """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
    static func run(_ app: Application) async {
        let host = app.host!
        let console = app.console
        setbuf(stdout, nil)
        let work = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Verify the local TeleOS runtime")
        defer { ProcessInfo.processInfo.endActivity(work) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let flag = CommandLine.arguments.firstIndex(of: "--pilot-files") {
                try await pilotFiles(host, Array(CommandLine.arguments.dropFirst(flag + 1)))
                NSApp.terminate(nil)
                return
            }
            try await pause(0.7)
            print(
                "Window", host.window!.isVisible, host.window!.isKeyWindow, host.window!.frame,
                "active space", host.window!.isOnActiveSpace, "active", NSApp.isActive)
            try capture(host.homeView, "home")
            if CommandLine.arguments.contains("--preview") {
                if CommandLine.arguments.contains("--settings") { console.present(.settings) }
                if console.inSettings && CommandLine.arguments.contains("--saves") {
                    console.chooseCategory(.saveData, enter:false)
                }
                if console.inSettings && CommandLine.arguments.contains("--offscreen")
                    && CommandLine.arguments.contains("--power")
                {
                    try require(console.hub.powerOutputs == nil && console.quitRequested != nil,
                        "Preview must have a quit handler and no hardware outputs during checks")
                    console.handle(.back)
                    console.requestPowerOff()
                    try require(console.poweringOff, "Desktop Power did not start shutdown")
                    print("Confirmed Power Off in Settings preview")
                    try await pause(5)
                    throw CartridgeError("Settings preview did not quit")
                }
                if CommandLine.arguments.contains("--battery") { try await previewBattery(host) }
                return
            }
            if CommandLine.arguments.contains("--sizes") {
                try await sizes(host)
                print("PASS display layouts")
                NSApp.terminate(nil)
                return
            }
            console.hub.active = true
            console.hub.simulate(index: 0, PadState(), model: .horipad)
            console.toast = nil
            if CommandLine.arguments.contains("--saves") {
                try await checkSaves(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--settings") {
                try await checkSettings(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--console-log") {
                try await checkConsoleHistory(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--source-moves") {
                console.openShops()
                await console.shops.firstLoad?.value
                try await checkSourceMoves(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--shop-live") {
                try await checkLiveShop(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--shops") {
                try await checkShops(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--shortcuts") {
                try await checkShortcuts(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--updates") {
                try await checkUpdates(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--navigation") {
                try await checkNavigation(host)
                NSApp.terminate(nil)
                return
            }
            if let flag = CommandLine.arguments.firstIndex(of: "--capture-game") {
                let ids = CommandLine.arguments.dropFirst(flag + 1)
                guard !ids.isEmpty else { throw CartridgeError("Pass at least one cartridge ID") }
                for id in ids { try await checkGameCapture(host, id: id) }
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--gallery") {
                try await checkGallery(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--library") {
                try await checkProfiles(host)
                try await checkLibrary(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--campaign") {
                try await checkCampaign(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--flight") {
                try await checkStartingGrid(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--power") {
                try await checkPower(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--solo") {
                try await checkSolo(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--players") {
                try await checkOrder(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--battery") {
                try await checkBattery(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--rumble") {
                try await checkRumble(host)
                NSApp.terminate(nil)
                return
            }
            let fullscreen = CommandLine.arguments.contains("--fullscreen")
            if fullscreen || CommandLine.arguments.contains("--modes") {
                try await checkModes(host, native: fullscreen)
                if !fullscreen { try await checkPadTester(host) }
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--developer") {
                try await checkDeveloperFlow(host)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--stats") {
                try await stats(host)
                print("PASS Calendar and game filters")
                NSApp.terminate(nil)
                return
            }
            if !quick && !sampleOnly && !logOnly { try await panels(host) }
            if !sampleOnly {
                let game = try sampleGame(console)
                console.add(game.manifest)
                try await checkLog(host)
                if !logOnly { try await checkSampleSession(host, game) }
            }
            if !logOnly { try await checkComet(host) }
            print("PASS TeleOS smoke")
            NSApp.terminate(nil)
        } catch {
            print("FAIL", error.localizedDescription)
            app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            exit(2)
        }
    }

    static func sizes(_ host: ConsoleWindow) async throws {
        guard let window = host.window else { throw CartridgeError("No native window") }
        let original = window.frame
        defer { window.setFrame(original, display: true) }
        func lights(_ layer: CALayer?) -> Set<String> {
            guard let layer else { return [] }
            var keys = Set(layer.animationKeys() ?? [])
            for child in layer.sublayers ?? [] { keys.formUnion(lights(child)) }
            return keys
        }
        let effects: Set<String> = ["twinkle", "ring", "light", "cloud"]
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try await wait("Home lighting") { effects.isSubset(of: lights(host.homeView.layer)) }
        }
        host.console.reducedMotion = true
        try await wait("Reduce Motion") { effects.isDisjoint(with: lights(host.homeView.layer)) }
        host.console.reducedMotion = false
        host.console.hostPower = .external(percent: 100, charging: false)
        let scale = window.backingScaleFactor
        for (name, size) in [
            ("small", CGSize(width: 850, height: 510)),
            ("tall", CGSize(width: 900, height: 980)),
            ("wide", CGSize(width: 1580, height: 590)),
            ("tv", CGSize(width: 3840 / scale, height: 2160 / scale)),
        ] {
            window.setFrame(NSRect(origin: .zero, size: size), display: true)
            // A titled window is constrained to the desktop's visible height.
            // Size its hosting surface independently for a larger TV display.
            if name == "tv" {
                host.homeView.autoresizingMask = []
                host.homeView.setFrameSize(size)
            }
            try await pause(0.26)
            try capture(host.homeView, name)
            if name == "tv" {
                try require(
                    host.homeView.convertToBacking(host.homeView.bounds).size == CGSize(width: 3840, height: 2160),
                    "TV capture is not UHD")
            }
            if name == "small" || name == "tv" {
                for (panel, screen) in [
                    (Panel.settings, "settings"), (.keyboardMouse, "keyboard"),
                    (.help, "help"), (.teleOSLog, "release-notes"),
                ] {
                    host.console.present(panel)
                    try await pause(0.3)
                    try capture(host.homeView, "\(name)-\(screen)")
                    host.console.home()
                }
            }
            if name == "small" {
                host.console.present(.controllers)
                try await pause(0.3)
                try await wait("No lighting behind panels") {
                    effects.isDisjoint(with: lights(host.homeView.layer))
                }
                try capture(host.homeView, "small-controllers")
                host.console.dismissPanel()
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    try await wait("Restored Home lighting") { effects.isSubset(of: lights(host.homeView.layer)) }
                }
            }
        }
    }

    static func panels(_ host: ConsoleWindow) async throws {
        let c = host.console
        for (action, name) in [(Panel.controllers, "controllers"), (.details, "details"), (.settings, "settings")] {
            c.present(action)
            try await pause(0.35)
            try capture(host.homeView, name)
            c.dismissPanel()
        }
        try await pause(0.3)
    }

    static func stats(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let first = c.games.first else { throw CartridgeError("No cartridges to record") }
        let last = c.games.last!
        c.handle(.down)
        while c.tool != .stats && c.tool != .fullScreen { c.handle(.right) }
        c.handle(.select)
        guard case .stats = c.panel else { throw CartridgeError("Play Stats missing") }
        try require(c.stats.history.titles.isEmpty, "Checks must use an isolated play history")
        try await pause(0.33)
        try capture(host.homeView, "stats-empty")
        for action in [ConsoleAction.select, .down, .select] { c.handle(action, fromController: true) }
        try require(c.stats.focus == .periods && c.stats.filter == nil, "Empty totals selected a game")
        c.handle(.back, fromController: true)
        c.handle(.back)
        var history = PlayHistory()
        let calendar = c.stats.calendar
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 16))!
        for i in [0, 1, 3, 4, 5, 9, 11, 13, 14, 18, 19, 23] {
            let date = calendar.date(byAdding: .day, value: -i, to: today)!
            history.record(
                id: first.id, title: first.title, seconds: Double(2520 + (i * 223) % 5100), endingAt: date)
            if i % 3 == 0 {
                history.record(
                    id: last.id, title: last.title, seconds: 1320, endingAt: date.addingTimeInterval(3600))
            }
        }
        for n in 1...12 {
            history.record(id: "example.stats-\(n)", title: "Test Game \(n)", seconds: Double(n * 30), endingAt: today)
        }
        c.stats.setFixture(history)
        c.perform(.stats)
        c.stats.select(calendar.date(byAdding: .day, value: -1, to: today)!)
        try require(history.summary(for: .day, on: c.stats.day).ranked == [first.id], "Unexpected daily games")
        try await pause(0.3)
        try capture(host.homeView, "stats-one-game")
        c.stats.select(calendar.date(byAdding: .day, value: -2, to: today)!)
        try require(history.summary(for: .day, on: c.stats.day).ranked.isEmpty, "Games on an empty day")
        try await pause(0.3)
        try capture(host.homeView, "stats-no-games")
        c.stats.select(today)
        try await pause(0.35)
        try capture(host.homeView, "stats-day")
        try await tap(1, c)
        try require(c.stats.focus == .periods && c.stats.period == .day, "Totals did not preserve the day")
        try await tap(15, c)
        try require(c.stats.period == .month && c.stats.day == today, "Stats period moved the date")
        try capture(host.homeView, "stats-month")
        try await tap(15, c)
        try require(c.stats.period == .lifetime, "All-time view not reachable")
        for _ in 0..<15 { c.handle(.down, fromController: true) }
        try require(c.stats.focus == .game("example.stats-1") && c.stats.day == today, "Long list navigation")
        try await pause(0.3)
        try capture(host.homeView, "stats-ranked")
        try await tap(1, c)
        try require(c.stats.filter == "example.stats-1", "Selected game not filtered")
        try await tap(1, c)
        try require(c.stats.filter == nil, "Filter not cleared")
        try await tap(15, c)
        try require(c.stats.period == .day && c.stats.focus == .periods, "Period did not reset list focus")
        try await tap(0, c)
        try require(c.stats.focus == .calendar && c.panel != nil, "Back did not return to calendar")
        try await tap(4, c)
        try require(calendar.component(.month, from: c.stats.day) == 11, "Month navigation")
        try await tap(5, c)
        try await tap(3, c)
        try require(c.stats.filter == first.id, "Game filter")
        try await tap(14, c)
        try require(calendar.component(.day, from: c.stats.day) == 15 && c.stats.period == .day, "Calendar focus")
        try await tap(2, c)
        try require(calendar.isDateInToday(c.stats.day), "Today did not reset the calendar")
        try await tap(0, c)
        try require(c.panel == nil, "Back from Play Stats")
    }

    static func checkLog(_ host: ConsoleWindow) async throws {
        let c = host.console
        let prior = c.lastPlayed
        try await tap(3, c)
        try await tap(13, c)
        if c.suspended && c.selected?.id == c.session?.game.id {
            try require(c.choices[c.row].title == "Close Game…", "Missing Close Game below Resume Game")
            try await tap(13, c)
        }
        try require(c.choices[c.row].title == "Developer Log", "Developer Log missing from game details")
        try await tap(1, c)
        guard let reader = c.reader, let logURL = reader.game.logURL else { throw CartridgeError("Reader missing") }
        try await wait("log load") { !reader.loading }
        let v = reader.view
        print("Log", v.url as Any, v.bounds, reader.error ?? "loaded")
        try require(v.url == logURL && reader.error == nil, "Wrong developer log page")
        try await webWait(
            v,
            "document.body.dataset.index==='ready' && document.querySelector('article img')?.naturalWidth > 0"
        )
        let articleCount = try await js(v, "document.querySelectorAll('article').length") as? Int
        let folder = reader.game.manifest.deletingLastPathComponent()
        let file = try LocalFile.resolve("notes.html", under: folder)
        try require(reader.readsSource, "Expected the source version of the log")
        let source = try await js(v, "document.querySelector('script[type=module]').getAttribute('src')") as? String
        try require(source == "/src/index.ts", "Log did not load the source HTML")
        let count = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "<article").count - 1
        try require(articleCount == count && count > 0, "Wrong article count")
        print(
            "Developer Log directly from source", count,
            try await js(v, "document.querySelector('article h2').textContent") ?? "")
        try await pause(0.5)
        try await snapshot(v, "sample-log")
        try capture(host.homeView, "reader")
        if !c.suspended {
            _ = try await js(
                v,
                """
                window.clip = document.querySelector('article video')
                clip.muted = true
                clip.preload = 'auto'
                clip.load()
                """)
            try await webWait(v, "clip.readyState >= 1 || !!clip.error")
            print(
                "Log media",
                try await js(
                    v, "JSON.stringify([clip.currentSrc,clip.readyState,clip.duration,clip.error?.message])") ?? "")
            _ = try await js(v, "clip.currentTime = 1.5")
            try await webWait(v, "!clip.seeking && clip.currentTime >= 1.4 && clip.videoWidth > 0")
            print("PASS local movie metadata and seeking")
        }
        _ = try await js(v, "document.querySelector('#entries summary').click()")
        try await webWait(v, "document.getElementById('entries').open")
        _ = try await js(
            v,
            "document.querySelector('#entries input').value='01'; document.querySelector('#entries input').dispatchEvent(new Event('input'))"
        )
        try await webWait(v, "document.querySelectorAll('#entries a:not([hidden])').length === 1")
        _ = try await js(v, "document.querySelector('#entries a:not([hidden])').click()")
        try await webWait(v, "location.hash==='#lift'")
        reader.reload()
        try await wait("reload log") { !reader.loading }
        try await webWait(v, "location.hash==='' && document.querySelector('article h2') !== null")
        c.hub.simulate(index: 0, PadState(home: true))
        c.hub.simulate(index: 0, PadState())
        try require(c.reader == nil && c.lastPlayed == prior, "Reading a log changed play history")
    }

    static func checkComet(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let index = c.games.firstIndex(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing sample game")
        }
        c.focusCard(index)
        let otherNew = c.games.filter { c.lastPlayed[$0.id] == nil && $0.id != "teleos.comet-run" }
        let expected = otherNew.map(\.id) + ["teleos.comet-run"]
        c.openLog()
        guard let log = c.reader else { throw CartridgeError("Missing flight log") }
        try await wait("flight log layout") { !log.loading && log.view.bounds.width > 0 }
        try await webWait(log.view, "!!document.querySelector('article')")
        try await snapshot(log.view, "comet-log")
        c.handle(.right)
        try await webWait(log.view, "document.activeElement?.tagName === 'A'")
        c.handle(.select)
        try await wait("play from the flight log") { c.reader == nil }
        if c.suspended {
            try require(c.panel != nil, "Switching games should require confirmation")
            c.handle(.select)
            try require(c.suspended, "Cancel lost the ongoing game")
            c.focusCard(index)
            c.handle(.select)
            c.handle(.down)
            c.handle(.select)
        }
        let live = try await playing(c, id: "teleos.comet-run")
        try require(
            c.lastPlayed[live.game.id] != nil && c.selected?.id == live.game.id
                && c.games.prefix(expected.count).map(\.id) == expected,
            "Launch must keep unplayed games ahead of the selected recent game")
        let v = live.view
        try await webWait(v, "document.querySelector('canvas')?.dataset.state === 'title'")
        try await snapshot(v, "comet-title")
        for i in 1...3 { c.hub.simulate(index: i, PadState()) }
        try await startQuickRace(c, v)
        try await webWait(v, "navigator.getGamepads().filter(Boolean).length===4")
        for i in 1...3 { try await tap(0, c, player: i) }
        try await webWait(v, "document.querySelectorAll('.score').length===4")
        try await pause(1.9)
        try await snapshot(v, "comet-flight")
        try await checkPause(host, live)
        c.hub.simulate(index: 1, nil)
        try await webWait(v, "navigator.getGamepads()[1] === null")
        c.hub.simulate(index: 1, PadState())
        try await webWait(v, "!!navigator.getGamepads()[1]")
        try await tap(9, c)
        try await webWait(v, "document.querySelector('canvas').dataset.state === 'paused'")
        if CommandLine.arguments.contains("--race") {
            try await tap(9, c)
            try await webWait(v, "document.querySelector('canvas').dataset.state === 'flight'")
            if CommandLine.arguments.contains("--offscreen") {
                for _ in 0..<42 {
                    _ = try await js(v, "advanceTestDisplay(30)")
                }
            }
            try await webWait(v, "document.querySelector('canvas').dataset.state === 'finish'", timeout: 85)
            try await webWait(v, "Number(localStorage.getItem('record')) > 0")
            try await snapshot(v, "comet-finish")
            print("PASS 60-second race and local high score")
            try await webWait(v, "!document.querySelector('#menu').inert")
            try await tap(1, c)
            try await webWait(v, "document.querySelector('canvas').dataset.state === 'flight'")
        }
        c.home()
        c.requestClose()
        c.handle(.down)
        c.handle(.select)
        try await wait("game closed") { c.session == nil && c.atHome }
        c.reloadLibrary()
        try require(
            c.selected?.id == live.game.id && c.games.prefix(expected.count).map(\.id) == expected,
            "Play history or selection lost after refresh")
    }

    static func playing(_ c: Console, id: String) async throws -> GameSession {
        try await wait("load " + id, timeout: 20) { c.state == .playing && c.session?.game.id == id }
        guard let live = c.session else { throw CartridgeError("No active game") }
        if id == "teleos.comet-run" {
            try await webWait(live.view, "document.body && !document.body.hasAttribute('aria-busy')")
        }
        return live
    }

    static func checkPause(_ host: ConsoleWindow, _ live: GameSession) async throws {
        let c = host.console
        let v = live.view
        _ = try await js(
            v,
            """
            window.counts = {timers:0,frames:0};
            window.clockTest = setInterval(()=>counts.timers++,20);
            function countedFrame(){ counts.frames++;window.drawTest=requestAnimationFrame(countedFrame) }
            countedFrame()
            """)
        try await webWait(v, "counts.frames>1 && counts.timers>1")
        c.hub.simulate(index: 0, PadState(home: true))
        try await wait("Home button") { c.suspended }
        try require(!c.stats.active, "Play clock still running on Home")
        let logged = c.stats.history
        try require(logged.titles[live.game.id] == live.game.title, "Missing play history")
        c.hub.simulate(index: 0, PadState())
        try await webWait(v, "TeleOS.suspended")
        let code = "JSON.stringify([counts.timers,counts.frames,performance.now()])"
        let before = try await js(v, code) as? String
        try await pause(0.55)
        let after = try await js(v, code) as? String
        try require(before != nil && before == after, "Animation or timers moved on Home")
        try require(logged == c.stats.history, "Suspended time counted as play")
        try require(PlayStats(defaults: c.defaults).history == logged, "Play time was not persisted")
        c.handle(.select)
        try require(
            c.state == .playing && live === c.session && c.stats.active, "Resume did not restore the game and clock"
        )
        try await pause(0.15)
        let resumed = try await js(v, code) as? String
        try require(resumed != after, "Timers did not resume")
        _ = try await js(v, "clearInterval(clockTest);cancelAnimationFrame(drawTest)")
        print("PASS Home, frozen animation and timer clocks, same-view resume", live.game.id)
    }

    static func tap(_ n: Int, _ c: Console, player: Int = 0) async throws {
        var pad = PadState()
        pad.buttons[n] = 1
        c.hub.simulate(index: player, pad)
        try await advance(c)
        c.hub.simulate(index: player, PadState())
        try await advance(c)
    }

    static func advance(_ c: Console) async throws {
        if let live = c.session, c.state == .playing {
            _ = try await js(
                live.view,
                """
                window.rendered = false
                requestAnimationFrame(() => requestAnimationFrame(() => { window.rendered = true }))
                window.advanceTestDisplay?.(2)
                """)
            try await webWait(live.view, "window.rendered")
        }
        try await pause(0.08)
    }

    static func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw CartridgeError(message) }
    }

    static func wait(_ message: String, timeout: Double = 8, until: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !until() {
            if Date() > deadline { throw CartridgeError("Timed out waiting for " + message) }
            try await pause(0.05)
        }
    }

    static func js(_ web: WKWebView, _ code: String) async throws -> Any? {
        try await web.evaluateJavaScript(code)
    }

    static func webWait(_ web: WKWebView, _ code: String, timeout: Double = 8) async throws {
        let end = Date().addingTimeInterval(timeout)
        while (try? await js(web, "Boolean(" + code + ")")) as? Bool != true {
            if Date() > end {
                let state = try? await js(
                    web, "JSON.stringify([location.href,document.hidden,document.body?.innerText.slice(0,250)])")
                throw CartridgeError("Missing \(code) in \(state ?? "unknown document")")
            }
            try await pause(0.07)
        }
    }

    static func snapshot(_ view: WKWebView, _ name: String) async throws {
        if quick { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 720
        let image = try await view.takeSnapshot(configuration: config)
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let bytes = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
        else {
            throw CartridgeError("Could not capture " + name)
        }
        try bytes.write(to: folder.appendingPathComponent(name + ".png"))
    }

    static func capture(_ view: NSView, _ name: String) throws {
        if quick { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CartridgeError("No bitmap")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let bytes = rep.representation(using: .png, properties: [:])!
        try bytes.write(to: folder.appendingPathComponent(name + ".png"))
        print(name, rep.pixelsWide, rep.pixelsHigh, bytes.count)
    }
}
#endif
