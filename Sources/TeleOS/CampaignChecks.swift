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
        if args[0] == "cleanup" {
            // This process has never opened a game. Initialize WebKit's main
            // run loop before asking its I/O queue for a completion callback.
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let context = WKWebView(frame: .zero, configuration: config)
            defer { withExtendedLifetime(context) {} }
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            print("PASS removed temporary pilot store")
            return
        }
        guard let comet = host.console.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing bundled campaign")
        }
        let session = try GameSession(
            game: comet, frames: Array(repeating: nil, count: 4), immersive: true,
            store: WKWebsiteDataStore(forIdentifier: id))
        let web = session.view
        let scale = host.window?.backingScaleFactor ?? 1
        let tv = args[0] == "read"
        let size = tv ? CGSize(width: 3840 / scale, height: 2160 / scale) : CGSize(width: 850, height: 480)
        web.frame = CGRect(origin: .zero, size: size)
        host.window?.contentView?.addSubview(web, positioned: .below, relativeTo: host.homeView)
        session.load()
        try await wait("Persistent Comet Run") { session.ready }
        try await webWait(web, "document.body.dataset.page === 'title'")
        _ = try await js(web, "document.getElementById('campaign').click()")
        let names = "['River', 'Ace & Star', 'Pilot 03', 'Ivy', 'Sol', 'Aurora Six']"
        if args[0] == "write" {
            try await webWait(web, "document.querySelectorAll('.slot.empty').length === 6")
            _ = try await js(
                web,
                """
                \(names).forEach((name,i) => {
                  const el = id => document.getElementById(id)
                  el('file'+i).click()
                  el('pilot-name').value = name
                  el('save-name').click()
                  el('launch').click()
                  el('pause').click()
                  el('exit').click()
                  el('back').click()
                })
                """)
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
            try await webWait(web, "document.querySelector('canvas[width=\"3840\"][height=\"2160\"]') !== null")
            print("PASS Comet Run restored to a 3840 × 2160 flight canvas")
        }
        await withCheckedContinuation { continuation in
            session.close { continuation.resume() }
        }
        print("PASS six named files with checkpoints (\(args[0]))")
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
        func click(_ id: String) async throws {
            _ = try await js(web, "document.getElementById('\(id)').click()")
        }
        func page(_ name: String, _ image: String? = nil) async throws {
            try await webWait(web, "document.body.dataset.page === '\(name)'")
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
        let save = "JSON.parse(localStorage.getItem('comet.pilot.1.1'))"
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
        try await webWait(web, "\(save).name==='Abc' && document.querySelectorAll('.tile.locked').length===13")
        try await pad(1)
        try await page("flight")
        try await simulate(76)
        try await page("flight", "play")
        try await checkPause(host, live)
        try await pad(9)
        try await page("paused", "pause")
        try await webWait(web, "\(save).live.t>3 && \(save).live.pilots.length===1")
        try await pad(13, 1)
        try await page("map", "saved")
        try await reload()
        try await pad(1, 1)
        try await page("map")
        try await webWait(web, "document.querySelector('#launch').innerText.includes('Continue')")
        try await pad(1)
        try await page("flight")
        try await webWait(web, "\(save).live.t>3")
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
        try await page("finish", "clear")
        try await webWait(web, "\(save).wins[0]>=1 && \(save).credits>=45 && !\(save).live")
        try await simulate(54)
        try await webWait(web, "!document.querySelector('#menu').inert")
        try await click("shop")
        try await page("hangar", "hangar")
        try await pad(1)
        try await page("confirm", "purchase")
        try await simulate(9)
        try await pad(13, 1)
        try await page("hangar")
        try await webWait(web, "\(save).parts.hull===1")
        try await pad(15, 1, 13)
        try await webWait(web, "\(save).paint===1 && document.querySelector('.picked').id==='part0'")
        try await pad(0, 12, 1)
        try await page("flight")
        try await simulate(100)
        try await webWait(web, "!document.querySelector('#split').hidden && \(save).live.maxHP===6")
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
        try await webWait(
            web, "JSON.parse(localStorage.getItem('comet.pilot.1.2')).credits===0 && \(save).parts.hull===1")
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
        try await webWait(web, "\(save).seconds>=40 && \(save).endless>0")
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
        _ = try await js(
            web,
            """
            const ace=Circuit.pilot('Ace')
            ace.wins=Array(Circuit.tour.length).fill(7)
            ace.credits=720
            localStorage.setItem(Circuit.slotKey(5), JSON.stringify(ace))
            """)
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
        try await webWait(web, "JSON.parse(localStorage.getItem(Circuit.slotKey(5))).name==='Test pilot'")
        try await click("delete")
        try await simulate(9)
        try await click("proceed")
        try await webWait(web, "!localStorage.getItem(Circuit.slotKey(5)) && \(save).parts.hull===1")
        c.closeGame()
        try await wait("close campaign") { c.session == nil }
        print("PASS all seven course environments, stage switching, erase safeguard and isolation")
    }
}
#endif
