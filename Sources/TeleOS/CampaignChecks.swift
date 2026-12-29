#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    /// Separate processes prove the pilot files are on disk after quitting.
    /// Only the Checks bundle can access this disposable, namespaced store.
    static func pilotFiles(_ host: ConsoleWindow, _ args: [String]) async throws {
        guard Bundle.main.bundleIdentifier == "com.someoneintexas.TeleOS.Checks",
            args.count == 2, let token = UUID(uuidString: args[1])
        else { throw CartridgeError("Use scripts/check.sh for the pilot file test") }
        let id = GameSession.storeID(for: "checks.pilots." + token.uuidString)
        let directory = Resources.project.appendingPathComponent(".build/pilot-" + token.uuidString)
        if args[0] == "cleanup" {
            // This process has never opened a game. Initialize WebKit's main
            // run loop before asking its I/O queue for a completion callback.
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let context = WKWebView(frame: .zero, configuration: config)
            defer { withExtendedLifetime(context) {} }
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            print("PASS removed temporary pilot store")
            return
        }
        guard let comet = host.console.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing bundled campaign")
        }
        let mode = args[0]
        let automatic = mode == "clean" || mode == "reopen"
        let adoption = ["cancel", "adopt", "repeat", "changed", "erase", "verify"].contains(mode)
        guard automatic || adoption || mode == "read" || mode == "write" else { throw SaveError("INVALID") }
        let profile = SaveProfile(root: automatic ? directory.appendingPathComponent("clean") :
            adoption ? directory.appendingPathComponent("cutover") : directory)
        let session = try GameSession(
            game: comet, frames: Array(repeating: nil, count: 4), immersive: !adoption,
            store: WKWebsiteDataStore(forIdentifier: id), profile: profile)
        var prompts: [SaveVault.Object] = []
        if adoption {
            session.saves?.canConfirm = { true }
            session.saves?.decisionForChecks = { prompt in
                prompts.append(prompt)
                return mode != "cancel"
            }
        }
        let web = session.view
        let scale = host.window?.backingScaleFactor ?? 1
        let tv = args[0] == "read"
        let size = automatic ? CGSize(width: 1440, height: 810) :
            tv ? CGSize(width: 3840 / scale, height: 2160 / scale) : CGSize(width: 850, height: 480)
        if automatic {
            if CommandLine.arguments.contains("--offscreen") { installTestClock(web.configuration) }
            host.console.displayMode(fullscreen: true)
            host.console.state = .loading
            host.window?.setContentSize(NSSize(width: size.width, height: size.height + 28))
            session.didLoad = { [weak web] in
                // Hold the first launch on the loading screen until the
                // import has completed. Reopen in the usual order.
                guard mode != "clean" else { return }
                host.console.state = .playing
                host.window?.makeFirstResponder(web)
            }
        }
        host.attach(session)
        web.frame = CGRect(origin: .zero, size: size)
        var receipts: [Int] = []
        var focusChanged = false
        let present = session.saves?.imported
        session.saves?.imported = { count in
            let responder = host.window?.firstResponder
            receipts.append(count)
            present?(count)
            if host.window?.firstResponder !== responder { focusChanged = true }
        }
        session.load()
        try await wait("Persistent Comet Run") { session.ready }
        try await webWait(web, "document.body.dataset.page === 'title' && !document.body.ariaBusy")
        try require(receipts == (mode == "clean" ? [1] : []) && !focusChanged, "Unexpected import notice or focus change")
        if automatic {
            if mode == "clean" {
                try require(host.captureNotice.isHidden, "The notice expired on the loading screen")
                host.console.state = .playing
                host.window?.makeFirstResponder(web)
            }
            try await checkCleanPilots(host, session, first: mode == "clean")
            await withCheckedContinuation { continuation in session.close { continuation.resume() } }
            print("PASS pilot migration (\(mode)), immersive play, correct receipt count and original preserved")
            return
        }
        if adoption {
            try await checkLegacyPilots(mode, web, profile)
            await withCheckedContinuation { continuation in session.close { continuation.resume() } }
            let expected = ["cancel", "adopt", "changed"].contains(mode) ? ["adopt"] : (mode == "erase" ? ["erase"] : [])
            try require(prompts.compactMap { $0["ask"] as? String } == expected, "Unexpected pilot confirmation")
            if let prompt = prompts.first, expected == ["adopt"] {
                let alert = GameSaveLink.reviewAlert(prompt)
                alert.layout()
                try require(alert.buttons.map(\.title) == ["Cancel", "Continue"] &&
                    alert.window.defaultButtonCell === alert.buttons[0].cell &&
                    alert.window.initialFirstResponder === alert.buttons[0], "Review must start on Cancel")
            }
            print("PASS pilot migration (\(mode)), protected originals and reservations")
            return
        }
        _ = try await js(web, "document.getElementById('campaign').click()")
        let names = "['River', 'Ace & Star', 'Pilot 03', 'Ivy', 'Sol', 'Aurora Six']"
        if args[0] == "write" {
            try await webWait(web, "document.querySelectorAll('.slot.empty').length === 6")
            for i in 0..<6 {
                _ = try await js(web, """
                    document.getElementById('file\(i)').click()
                    document.getElementById('pilot-name').value=\(names)[\(i)]
                    document.getElementById('save-name').click()
                    """)
                try await webWait(web, "document.body.dataset.page==='map' && !document.body.ariaBusy")
                _ = try await js(web, """
                    document.getElementById('launch').click()
                    document.getElementById('pause').click()
                    document.getElementById('exit').click()
                    """)
                try await webWait(web, "document.body.dataset.page==='map' && !document.body.ariaBusy")
                _ = try await js(web, "document.getElementById('back').click()")
            }
        }
        try await webWait(
            web,
            """
            \(names).every((name,i) => {
              const slot = document.getElementById('file'+i)
              return slot.querySelector('strong').textContent === name &&
                slot.querySelector('small').textContent.includes('Resume')
            })
            """)
        try await webWait(
            web,
            """
            Array.from(document.querySelectorAll('#menu button')).every(button => {
              const rect = button.getBoundingClientRect()
              return rect.width && rect.left >= 0 && rect.top >= 0 &&
                rect.right <= innerWidth && rect.bottom <= innerHeight
            })
            """)
        if tv {
            _ = try await js(web, "document.getElementById('file5').click()")
            try await webWait(web, "document.querySelector('#launch').innerText.includes('Continue')")
            _ = try await js(web, "document.getElementById('launch').click()")
            try await webWait(web, "document.body.dataset.page === 'flight'")
            try await webWait(web, """
                (() => {
                  const scene = document.querySelector('canvas')
                  const hud = document.getElementById('hud')
                  return innerWidth * devicePixelRatio === 3840 && innerHeight * devicePixelRatio === 2160 &&
                    scene.clientWidth === innerWidth && scene.clientHeight === innerHeight &&
                    [1280,1600,1920].includes(scene.width) && scene.height * 16 === scene.width * 9 &&
                    !hud.hidden && hud.getBoundingClientRect().width > 0
                })()
                """)
            print("PASS 4K output with adaptive flight resolution and full-size HUD")
            // This synthetic origin is also used by a fresh managed profile.
            // Leave one clean pilot and unrelated local data on disk for it.
            _ = try await js(web, """
                localStorage.setItem(Circuit.slotKey(0), JSON.stringify(Circuit.pilot('River')))
                localStorage.setItem('record', '1234')
                localStorage.setItem('comet.race.test', 'local')
                """)
            try await settleLegacyFixture(web, name:"River")
        }
        await withCheckedContinuation { continuation in
            session.close { continuation.resume() }
        }
        print("PASS six named files with checkpoints (\(args[0]))")
    }

    private static func checkCleanPilots(_ host: ConsoleWindow, _ session: GameSession, first: Bool) async throws {
        let web = session.view, notice = host.captureNotice
        let valid = try await web.callAsyncJavaScript("""
            const rows = await TeleOS.saves.list()
            return rows.map(r=>r.status).join() === 'ready,empty,empty,empty,empty,empty' &&
              (await TeleOS.saves.read(1)).entry.payload.name === 'River' &&
              localStorage.getItem(Circuit.slotKey(0)) === JSON.stringify(Circuit.pilot('River')) &&
              localStorage.getItem('record') === '1234' && localStorage.getItem('comet.race.test') === 'local'
            """, arguments:[:], in:nil, contentWorld:.page)
        try require(valid as? Bool == true && session.immersive && !host.console.allowsDesktop,
                    "Clean import needed the desktop, lost a pilot or changed the original")
        if first {
            try require(!notice.isHidden && notice.accessibilityLabel() == "1 save imported. Original kept" &&
                notice.hitTest(NSPoint(x: notice.frame.midX, y: notice.frame.midY)) == nil &&
                host.window?.attachedSheet == nil && NSApp.modalWindow == nil, "Import receipt text or focus")
            try await pause(0.3)
            try capture(notice, "saves-import-notice")
            if !quick, #available(macOS 14.4, *),
               let frame = try? await host.currentWindowImage(host.homeView.bounds) {
                let game = web.convertToBacking(web.bounds)
                let area = CGRect(x: 0, y: CGFloat(frame.height) - game.height, width: game.width, height: game.height)
                if let image = frame.cropping(to: area) {
                    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("saves-import.png"))
                }
            }
            var pad = PadState()
            pad.buttons[1] = 1
            session.input([GamepadFrame(index: 0, id: "Test Gamepad", state: pad, switchLayout: true)])
            _ = try await js(web, "window.advanceTestDisplay?.(2)")
            try await webWait(web, "document.getElementById('file0').textContent.includes('River')")
            session.input([nil])
            try require(!notice.isHidden, "Controller input did not reach the game while the notice was visible")
            try await wait("automatic receipt dismissal") { notice.isHidden }
            try require(!session.suspended && host.console.state == .playing, "Import interrupted play")
        } else {
            try require(notice.isHidden, "Repeated the first import on reopening")
            // A fresh managed profile must ask about this mixed set.
            _ = try await js(web, """
                localStorage.setItem(Circuit.slotKey(1), 'broken')
                localStorage.setItem(Circuit.slotKey(2), JSON.stringify({...Circuit.pilot('Future'),circuit:9}))
                """)
            try await settleLegacyFixture(web, name:"River")
        }
    }

    private static func checkLegacyPilots(_ mode: String, _ web: WKWebView, _ profile: SaveProfile) async throws {
        let vault = try profile.open()
        let query: SaveVault.Object = ["op":"snapshot", "id":"teleos.comet-run"]
        let original = ["changed","erase","verify"].contains(mode) ? "Autumn" : "River"
        let keys = """
            localStorage.getItem(Circuit.slotKey(0)) === JSON.stringify(Circuit.pilot('\(original)')) &&
            localStorage.getItem(Circuit.slotKey(1)) === 'broken' &&
            localStorage.getItem(Circuit.slotKey(2)) === JSON.stringify({...Circuit.pilot('Future'),circuit:9}) &&
            [3,4,5].every(i=>localStorage.getItem(Circuit.slotKey(i))===null) &&
            localStorage.getItem('record') === '1234' && localStorage.getItem('comet.race.test') === 'local'
            """
        try require(try await js(web, keys) as? Bool == true, "A legacy key changed")
        if mode == "cancel" {
            try require(try vault.call(query) is NSNull, "Cancellation created a catalog entry")
            _ = try await js(web, "document.getElementById('campaign').click()")
            try await webWait(web, "document.getElementById('file0').textContent.includes('River')")
            return
        }
        let valid = try await web.callAsyncJavaScript("""
            const rows = await TeleOS.saves.list()
            const late = mode === 'verify'
            if (rows.map(r=>r.status).join() !== (late?'empty':'ready')+',damaged,unsupported,empty,empty,empty') return false
            const first = await TeleOS.saves.read(1)
            if (late) return first.entry === null
            if (first.entry.payload.name !== 'River') return false
            if (mode === 'erase') {
              const empty = await TeleOS.saves.erase({slot:1,token:first.token})
              return empty.status === 'empty'
            }
            return true
            """, arguments:["mode":mode], in:nil, contentWorld:.page)
        try require(valid as? Bool == true, "Unexpected managed pilot or reserved slot")
        let data = try vault.object(query)
        let history = data["history"] as? [SaveVault.Object] ?? []
        let pins = history.filter { $0["pinned"] as? Bool == true }
        let recovered = pins.first?["record"] as? SaveVault.Object
        try require(pins.count == (original == "Autumn" ? 1 : 0) &&
                    (pins.isEmpty || recovered?["label"] as? String == "Autumn"), "Legacy recovery copy mismatch")
        try require(history.count == pins.count + (["erase","verify"].contains(mode) ? 1 : 0),
                    "Unexpected duplicate or missing history")
        try require(try await js(web, keys) as? Bool == true, "A managed write changed the old keys")
        if mode == "repeat" {
            _ = try await js(web, "localStorage.setItem(Circuit.slotKey(0),JSON.stringify(Circuit.pilot('Autumn')))")
            try await settleLegacyFixture(web, name:"Autumn")
        }
    }

    // This check simulates old browser data, then terminates its entire
    // process. WebKit can acknowledge setItem before the persistent store
    // has written it. Let the store service the change before tearing down
    // the fixture. The next process still checks every original byte.
    private static func settleLegacyFixture(_ web: WKWebView, name: String) async throws {
        try await webWait(web, "localStorage.getItem(Circuit.slotKey(0)) === JSON.stringify(Circuit.pilot('\(name)'))")
        _ = await web.configuration.websiteDataStore.dataRecords(ofTypes: [WKWebsiteDataTypeLocalStorage])
        try await pause(1)
    }

    /// Exercise the bundled cartridge in its own temporary WebKit store. Only
    /// the final artwork tour uses a prepared pilot, kept in the sixth file.
    static func checkCampaign(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let comet = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing campaign")
        }
        c.hub.simulate(index: 1, PadState())
        c.play(comet)
        let live = try await playing(c, id: comet.id)
        let web = live.view
        live.saves?.decisionForChecks = { $0["ask"] as? String == "erase" }
        func saved(_ test: String) async throws {
            try await webWait(web, "!document.body.ariaBusy")
            let result = try await web.callAsyncJavaScript(
                "const read=async slot=>(await TeleOS.saves.read(slot)).entry?.payload;return Boolean(\(test))",
                arguments: [:], in: nil, contentWorld: .page)
            try require(result as? Bool == true, "Managed pilot assertion failed")
        }
        func click(_ id: String) async throws {
            try await webWait(web, "!document.body.ariaBusy")
            _ = try await js(web, "document.getElementById('\(id)').click()")
            try await webWait(web, "!document.body.ariaBusy")
        }
        func page(_ name: String, _ image: String? = nil) async throws {
            try await webWait(web, "document.body.dataset.page === '\(name)' && !document.body.ariaBusy")
            if let image, !quick {
                try await advance(c)
                try await snapshot(web, "tour-" + image)
            }
        }
        func pad(_ keys: Int...) async throws {
            for key in keys { try await tap(key, c) }
        }
        func key(_ code: String) async throws {
            _ = try await js(web, "window.dispatchEvent(new KeyboardEvent('keydown',{code:'\(code)'}))")
        }
        func simulate(_ frames: Int) async throws {
            for start in stride(from: 0, to: frames, by: 48) {
                _ = try await js(web, "advanceTestDisplay(\(min(48, frames-start)))")
            }
        }
        func reload() async throws {
            _ = try await js(web, "document.body.dataset.page='waiting';location.reload()")
            try await page("title")
        }
        let save = "(await read(1))"
        try await page("title", "title")
        try await webWait(web, "TeleOS.playerCount===1 && navigator.getGamepads().filter(Boolean).length===1")
        try await tap(0, c, player: 1)
        try require(host.playerHint.player == 1, "Extra pad was allowed into a solo mode")
        try await click("help")
        try await page("guide", "guide")
        try await pad(0)
        try await key("ArrowUp")
        try await click("campaign")
        try await page("files", "files")
        try await webWait(web, "document.querySelectorAll('.slot.empty').length===6")
        try await pad(1)
        try await page("name", "name")
        // A, B and C on the virtual keyboard, then + to save.
        try await pad(1, 15, 1, 15, 1, 9)
        try await page("map", "map")
        try await saved("\(save).name==='Abc' && document.querySelectorAll('.tile.locked').length===13")
        try await pad(1)
        try await page("flight")
        try await simulate(76)
        try await page("flight", "play")
        try await checkPause(host, live)
        try await pad(9)
        try await page("paused", "pause")
        try await saved("\(save).live.t>3 && \(save).live.pilots.length===1")
        try await pad(13, 1)
        try await page("map", "saved")
        try await reload()
        try await pad(1, 1)
        try await page("map")
        try await webWait(web, "document.querySelector('#launch').innerText.includes('Continue')")
        try await pad(1)
        try await page("flight")
        try await saved("\(save).live.t>3")
        print("PASS named controller file, P1 only, pause, checkpoint, reload and continue")
        // Let a pointer pilot follow the next visible pickup. Observe the
        // simulation without changing its clock, controls, collisions or rewards.
        _ = try await js(
            web,
            """
            const advanceFlight=Circuit.tick
            Circuit.tick=(r,...args)=>{
              advanceFlight(r,...args)
              const target=r.rows.find(x=>x.z<1 && !x.collected)?.objects[0]
              if(target) document.querySelector('canvas').dispatchEvent(new PointerEvent('pointermove',{
                clientX:innerWidth*(.5+.417*target.lane)}))
            }
            true
            """)
        try await simulate(1810)
        try await page("finish")
        try await saved("\(save).wins[0]>=1 && \(save).credits>=45 && !\(save).live")
        try await simulate(54)
        try await checkPodium(web, image: "tour-clear")
        try await click("shop")
        try await page("hangar", "hangar")
        try await pad(1)
        try await page("confirm", "purchase")
        try await simulate(9)
        try await pad(13, 1)
        try await page("hangar")
        try await saved("\(save).parts.hull===1")
        try await pad(15, 1, 13)
        try await saved("\(save).paint===1 && document.querySelector('.picked').id==='part0'")
        try await pad(0, 12, 1)
        try await page("flight")
        try await simulate(100)
        try await saved("!document.querySelector('#split').hidden && \(save).live.maxHP===6")
        try await page("flight", "ghost")
        try await pad(9)
        try await click("ghost")
        try await pad(9)
        try await webWait(web, "document.querySelector('#split').hidden")
        try await pad(9)
        try await click("exit")
        try await pad(0)
        try await page("files", "used")
        try await pad(15, 1)
        try await page("name")
        _ = try await js(web, "document.getElementById('pilot-name').value='Scout'")
        try await key("Enter")
        try await page("map")
        try await saved("(await read(2)).credits===0 && \(save).parts.hull===1")
        try await pad(0, 0)
        try await page("title")
        try await click("endless")
        try await click("file0")
        try await page("brief", "endless")
        try await click("launch")
        try await simulate(840)
        try await page("flight", "endless-play")
        try await pad(9)
        try await click("exit")
        try await page("finish")
        try await saved("\(save).seconds>=40 && \(save).endless>0")
        try await simulate(54)
        try await click("exit")
        try await click("daily")
        try await click("file1")
        try await page("brief", "daily")
        try await click("launch")
        try await simulate(76)
        try await page("flight")
        try await pad(9)
        try await click("exit")
        try await page("title")
        print("PASS campaign, Hangar, ghost toggle, separate pilots, Endless and Daily Run")
        _ = try await web.callAsyncJavaScript(
            """
            const ace=Circuit.pilot('Ace')
            ace.wins=Array(Circuit.tour.length).fill(7)
            ace.credits=720
            await TeleOS.saves.write({slot:6,token:(await TeleOS.saves.list())[5].token,label:'Ace',payload:ace})
            """, arguments: [:], in: nil, contentWorld: .page)
        try await reload()
        try await click("campaign")
        try await click("file5")
        try await page("map", "cup")
        for n in [2, 3, 5, 6, 8, 11] {
            try await click("level\(n)")
            try await click("launch")
            if n != 2 {
                try await page("confirm")
                try await pad(1)
                try await page("map")
                try await click("launch")
                try await simulate(9)
                try await click("proceed")
            }
            try await simulate(n == 6 ? 67 : n == 8 ? 75 : 93)
            try await page("flight", "course-\(n+1)")
            try await click("pause")
            try await click("exit")
        }
        try await pad(0)
        try await click("manage")
        try await click("file5")
        try await click("rename")
        _ = try await js(web, "document.getElementById('pilot-name').value='Test pilot'")
        try await key("Enter")
        try await click("manage")
        try await click("file5")
        try await click("delete")
        try await pad(1)
        try await page("manage")
        try await saved("(await read(6)).name==='Test pilot'")
        try await click("delete")
        try await simulate(9)
        try await click("proceed")
        try await saved("!await read(6) && \(save).parts.hull===1")
        try await webWait(web, "Array.from({length:6},(_,i)=>localStorage.getItem(Circuit.slotKey(i))).every(x=>x===null)")
        c.closeGame()
        try await wait("close campaign") { c.session == nil }
        print("PASS all seven course environments, stage switching, erase safeguard and isolation")
    }
}
#endif
