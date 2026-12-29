#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    static func checkSaves(_ host: ConsoleWindow) async throws {
        let c = host.console, gameID = "teleos.comet-run"
        guard c.testing, !c.interactive, let game = c.games.first(where: { $0.id == gameID }) else { throw SaveError() }
        if CommandLine.arguments.contains("--transfer-only") {
            try await checkDeclaredTransfer(host, folder: c.personal.appendingPathComponent("transfer"))
            return
        }
        c.play(game)
        let live = try await playing(c,id:gameID)
        let web = live.view
        try await webWait(web,"document.body.dataset.page==='title' && !document.body.ariaBusy")
        let pilot = try await web.callAsyncJavaScript("""
            const api = TeleOS.saves
            const token = (await api.list())[1].token
            const ivy = Circuit.pilot('Ivy')
            const first = await api.write({slot:2,token,label:'Ivy',payload:ivy})
            let stale = false
            try { await api.write({slot:2,token,label:'Old',payload:ivy}) }
            catch(e) { stale = e.code === 'STALE' }
            return stale && Object.isFrozen(api) && (await api.read(2)).token === first.token &&
              (await api.read(2)).entry.payload.name === 'Ivy' && !localStorage.getItem(Circuit.slotKey(1))
            """, arguments:[:],in:nil,contentWorld:.page)
        try require(pilot as? Bool == true,"Save bridge or token guard failed")
        c.home()
        try await webWait(web,"TeleOS.suspended")
        c.closeGame()
        try await wait("game closed") { c.session == nil }
        let vault = try c.saveProfile.open()
        func snapshot() throws -> SaveVault.Object { try vault.object(["op":"snapshot","id":gameID]) }
        let before = try snapshot()
        try require(before["activeBytes"] as? Int ?? 0 > 0,"Missing saved pilot")
        print("PASS live WebKit bridge, token, six-file legacy isolation and close from suspension")
        let folder = c.personal.appendingPathComponent("transfer",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        c.saves.testURL = folder
        c.saves.testDecision = true
        func screen(_ title: String, from old: String? = nil) async throws {
            try await wait("Save Data " + title) {
                guard let page = c.savePage else { return false }
                return page.screen != old && page.title.contains(title)
            }
        }
        func choose(_ label: String, target: String, pad: Bool = true) async throws {
            guard let i = c.choices.firstIndex(where: { $0.title.hasPrefix(label) }) else {
                throw CartridgeError("Missing save action " + label)
            }
            let prior = c.savePage?.screen
            c.row = i
            c.handle(.select, fromController:pad)
            try await screen(target,from:prior)
        }
        func back(_ title: String) async throws {
            let prior = c.savePage?.screen
            c.handle(.back, fromController:true)
            try await screen(title,from:prior)
        }
        func settings(_ row: Int, _ title: String) async throws {
            c.home()
            c.perform(.settings)
            c.chooseCategory(.saveData, enter:true)
            c.focusSetting(row)
            c.handle(.select, fromController:true)
            try await screen(title)
        }
        // A first play moves the cover behind unplayed games on the shelf.
        c.selectCover(gameID)
        c.tool = nil
        c.handle(.details,fromController:true)
        try await choose("Save Data",target:"Comet Run")
        c.handle(.next, fromController:true)
        try require(c.row == 5,"Shoulder paging")
        c.handle(.previous, fromController:true)
        try require(c.row == 0,"Shoulder paging return")
        let frame = host.homeView.frame.size
        host.homeView.setFrameSize(CGSize(width:850,height:480))
        try await pause(0.3)
        try require(c.choices.first?.detail?.hasPrefix("Last played ") == true
            && c.choices.first?.value?.contains("MB") == true, "Game size and last played date")
        try capture(host.homeView,"saves-game-small")
        try await choose("File 02",target:"Ivy")
        try await pause(0.2)
        try capture(host.homeView,"saves-file-small")
        try await choose("Delete save",target:"Mouse or keyboard")
        try await back("Ivy")
        try await choose("Export save",target:"Mouse or keyboard")
        try await back("Ivy")
        try await back("Comet Run")
        try require(c.choices[c.row].title.hasPrefix("File 02"),"File focus")
        c.handle(.back,fromController:true)
        try require(c.panel?.captureLabel == "Game Details" && c.choices[c.row].id == "saveData","Details focus")
        let after = try snapshot()
        try require(before["generation"] as? String == after["generation"] as? String,"Browsing changed data")
        try await settings(0,"All Saves")
        try await pause(0.2)
        try capture(host.homeView,"saves-all-small")
        try await choose("Comet Run",target:"Comet Run")
        try await back("All Saves")
        c.handle(.back,fromController:true)
        try require(c.inSettings && c.settingsCategory == .saveData && c.choices[c.row].id=="saves-all","Settings focus")
        print("PASS Settings and Game Details, exact Back, controller browsing, transfer and erase denied")
        try await settings(3,"Back Up All Saves")
        try await choose("Create backup",target:"Mouse or keyboard")
        try await back("Back Up All Saves")
        try await choose("Create backup",target:"saved",pad:false)
        let fm = FileManager.default
        func output(_ ext: String) throws -> URL {
            guard let file = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
                .first(where: { $0.pathExtension == ext }) else { throw SaveError() }
            return file
        }
        let backup = try output("teleos-backup")
        c.saves.testURL = backup.appendingPathComponent("index.json")
        try await settings(1,"Import Saves")
        try await choose("Open backup",target:"Review games",pad:false)
        try await choose("Comet Run",target:"Comet Run")
        try require(c.choices.contains { $0.detail?.contains("Already here") == true },"Reimport was not idempotent")
        try await settings(0,"All Saves")
        try await choose("Comet Run",target:"Comet Run")
        try await choose("File 02",target:"Ivy")
        c.saves.testDecision = false
        try await choose("Delete save",target:"Ivy",pad:false)
        try require(try snapshot()["activeBytes"] as? Int == before["activeBytes"] as? Int,"Cancel changed data")
        c.saves.testDecision = true
        try await choose("Delete save",target:"Comet Run",pad:false)
        try await choose("Save History",target:"Save History")
        try await choose("Ivy",target:"Ivy")
        try await choose("Restore to File 02",target:"Save History",pad:false)
        print("PASS SQLite backup, verified index, replay, cancelled and confirmed deletion, recover to File 02")
        let context = CGContext(data:nil,width:128,height:96,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.systemIndigo.cgColor)
        context.fill(CGRect(x:0,y:0,width:128,height:96))
        _ = try await c.gallery.store.capture(context.makeImage()!,origin:.init(game:game),consoleVersion:"1")
        c.saves.testURL = folder
        try await settings(5,"Storage Management")
        try await pause(0.24)
        try capture(host.homeView,"saves-storage-small")
        try await choose("Gallery",target:"Gallery")
        try await choose("Export gallery",target:"Gallery exported",pad:false)
        let gallery = try output("teleos-gallery")
        try await back("Gallery")
        try await choose("Comet Run",target:"Comet Run")
        guard let date = c.savePage?.rows.first?.label, c.saves.thumbnail(at:0) != nil else {
            throw CartridgeError("Missing dated screenshot")
        }
        try await choose(date,target:"Comet Run")
        try require(c.savePage?.detail.contains("bytes") == true,"Missing exact PNG size")
        try await choose("Delete screenshot",target:"Screenshot deleted",pad:false)
        try await back("Gallery")
        c.saves.testURL = gallery.appendingPathComponent("index.json")
        try await choose("Import gallery",target:"Gallery imported",pad:false)
        try await back("Gallery")
        try await choose("Import gallery",target:"No new screenshots",pad:false)
        let index = try await c.gallery.store.index()
        try require(index.photos.count==1 && index.skipped==0,"Gallery import changed the count")
        try await back("Gallery")
        let photoFolder = folder.appendingPathComponent("album",isDirectory:true)
        try fm.createDirectory(at:photoFolder,withIntermediateDirectories:true)
        let consoleShot = try await c.gallery.store.capture(context.makeImage()!,
            origin:.init(screen:"Home",version:"1"),consoleVersion:"1")
        let originalConsole = try Data(contentsOf:consoleShot.file)
        for n in 1...12 {
            _ = try await c.gallery.store.capture(context.makeImage()!,origin:.init(game:game),
                consoleVersion:"1",at:Date(timeIntervalSince1970:1_750_000_000+Double(n)))
        }
        c.saves.testURL = photoFolder
        try await settings(6,"Gallery")
        try require(c.choices.filter { $0.title == "Comet Run" }.count == 1 &&
            c.choices.contains { $0.title == "TeleOS" } &&
            c.choices.first { $0.id == gameID }?.detail == "13 screenshots","Gallery must group by origin")
        try await choose("Sort by",target:"Gallery")
        try await choose("Comet Run",target:"Comet Run")
        try require(c.savePage?.rows.compactMap(\.photo).count == 12,"First thumbnail page must be bounded")
        try await pause(0.3)
        try capture(host.homeView,"saves-album-small")
        try await choose("Next page",target:"Comet Run")
        try require(c.savePage?.rows.compactMap(\.photo).count == 1 && c.saves.thumbnail(at:c.row) != nil,
                    "Last page lost focus")
        try await choose("Export screenshots",target:"Mouse or keyboard")
        try await back("Comet Run")
        try await choose("Export screenshots",target:"Gallery exported",pad:false)
        guard let group = try fm.contentsOfDirectory(at:photoFolder,includingPropertiesForKeys:nil)
            .first(where: { $0.pathExtension == "teleos-gallery" }) else { throw SaveError() }
        let exported = try await PhotoStore(folder:group).index()
        try require(exported.photos.count == 13 && exported.photos.allSatisfy { $0.metadata.origin.gameID == gameID },
                    "Group export included the wrong screenshots")
        try await back("Comet Run")
        try await choose("Delete all",target:"Mouse or keyboard")
        try await back("Comet Run")
        c.saves.testDecision = false
        try await choose("Delete all",target:"Comet Run",pad:false)
        let untouched = try await c.gallery.store.index()
        try require(untouched.photos.count == 14,"Cancel removed a screenshot")
        c.saves.testDecision = true
        try await choose("Delete all",target:"Screenshots deleted",pad:false)
        let remaining = try await c.gallery.store.index()
        let currentConsole = try Data(contentsOf:consoleShot.file)
        try require(remaining.photos.map(\.id) == [consoleShot.id] && currentConsole == originalConsole,
                    "Group deletion changed an unrelated capture")
        try await back("Gallery")
        c.saves.testURL = group.appendingPathComponent("index.json")
        try await choose("Import gallery",target:"Gallery imported",pad:false)
        let restored = try await c.gallery.store.index()
        try require(Set(restored.photos.map(\.id)) == Set(untouched.photos.map(\.id)), "Group import changed IDs")
        try await back("Gallery")
        print("PASS two screenshot groups, page limits, thumbnail focus, controller protection, cancel, deletion and restore")
        let scale = host.window?.backingScaleFactor ?? 1
        host.homeView.setFrameSize(CGSize(width:3840/scale,height:2160/scale))
        try await pause(0.4)
        try capture(host.homeView,"saves-gallery-tv")
        host.homeView.setFrameSize(frame)
        print("PASS game size and gallery size, lossless gallery export/import, protected delete, duplicate skipped")
        // Exercise a real, externally produced revision through Settings.
        // Use only the published, fixed synthetic vector from the contract.
        let incoming = folder.appendingPathComponent("flight.teleos-save")
        let file = Resources.project.appendingPathComponent("Tests/Saves/fixtures/ivy-02.json")
        let raw = try Data(contentsOf:file)
        try require(raw.count == 3837,"Unexpected flight fixture size")
        try raw.write(to:incoming, options:.withoutOverwriting)
        c.saves.testURL = incoming
        try await settings(1,"Import Saves")
        try await choose("Choose save",target:"Review games",pad:false)
        try await choose("Comet Run",target:"Comet Run")
        try await choose("Ivy",target:"Ivy")
        try await choose("Add save · File 05",target:"Comet Run",pad:false)
        try await choose("Review changes",target:"Confirm changes")
        try require(c.choices[c.row].title == "Cancel","Import must start on Cancel")
        try await choose("Import 1",target:"Mouse or keyboard")
        try await back("Confirm changes")
        try await choose("Import 1",target:"Import saved",pad:false)
        try require(try Data(contentsOf:incoming) == raw,"An import changed the selected original")
        c.home()
        c.play(game)
        let again = try await playing(c,id:gameID)
        let result = try await again.view.callAsyncJavaScript("""
            const expected = JSON.parse(text).entries[0]
            const { entry } = await TeleOS.saves.read(5)
            const sorted = o => JSON.stringify(o, (_,v) => !v || typeof v !== 'object' || Array.isArray(v)
              ? v : Object.fromEntries(Object.keys(v).sort().map(k => [k,v[k]])))
            if (sorted(entry.payload) !== sorted(expected.payload) || entry.saveId !== expected.saveId ||
                entry.revisionId !== expected.revisionId || entry.payload.live.pilots[0].score !== 12900) return false
            document.getElementById('campaign').click()
            document.getElementById('file4').click()
            const launch = document.getElementById('launch')
            if (!launch.textContent.includes('Continue flight')) return false
            launch.click()
            return document.body.dataset.page === 'flight'
            """, arguments:["text":String(decoding:raw,as:UTF8.self)],in:nil,contentWorld:.page)
        try require(result as? Bool == true,"The imported checkpoint did not resume")
        c.home()
        c.resume()
        c.home()
        try await webWait(again.view,"TeleOS.suspended")
        c.closeGame()
        try await wait("closed after rapid resume") { c.session == nil }
        try require(try snapshot()["warning"] as? Bool == false,"Rapid resume lost a checkpoint")
        print("PASS immutable 40-second Ivy package, cancel-first import, exact payload, Continue flight and rapid Home")
        try await checkDeclaredTransfer(host, folder: folder)
        try await checkSharedCapacity(host, folder: folder)
    }

    // Exercise the real main-frame decoder, WebKit store and native review
    // path with an unrelated cartridge and an isolated profile.
    private static func checkDeclaredTransfer(_ host: ConsoleWindow, folder: URL) async throws {
        let root = folder.appendingPathComponent("scores")
        let site = root.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let manifest = root.appendingPathComponent("cartridge.xml")
        let rows = (1...8).map { slot in
            #"{"slot":\#(slot),"keys":["run.\#(slot)","copy.\#(slot)"],"maxBytes":256,"versions":{"version":1}}"#
        }.joined(separator: ",")
        let xml = """
            <cartridge schema="1" id="checks.old-scores"><title>Stored scores</title>
              <runtime type="web" root="site" entry="index.html" network="offline"/>
              <portableSaves api="1" model="independent" slots="8" schema="1" validator="score.json"/>
            </cartridge>
            """
        let migration = #"{"version":1,"slots":[\#(rows)]}"#
        try Data(migration.utf8).write(to: site.appendingPathComponent("teleos-save-migration.json"),
            options: .withoutOverwriting)
        let rules = """
            {"type":"object","properties":{"score":{"type":"integer","minimum":0}},"required":["score"],"additionalProperties":false}
            """
        try Data(xml.utf8).write(to: manifest, options: .withoutOverwriting)
        try Data(rules.utf8).write(to: site.appendingPathComponent("score.json"), options: .withoutOverwriting)
        try Data("<!doctype html><title>Scores</title>".utf8).write(to: site.appendingPathComponent("index.html"),
            options: .withoutOverwriting)
        let game = try Cartridge(at: manifest)
        let store = WKWebsiteDataStore.nonPersistent()
        let vault = try host.console.saveProfile.open()
        for attempt in 1...3 {
            let session = try GameSession(game: game, frames: Array(repeating: nil, count: 4),
                immersive: false, store: store, profile: host.console.saveProfile)
            var prompts: [SaveVault.Object] = []
            session.saves?.canConfirm = { true }
            session.saves?.decisionForChecks = { page in
                prompts.append(page)
                return attempt != 1 || prompts.count != 2
            }
            session.view.frame = CGRect(x: 0, y: 0, width: 850, height: 480)
            host.window?.contentView?.addSubview(session.view, positioned: .below, relativeTo: host.homeView)
            session.load()
            try await wait("score game") { session.ready }
            let result = try await session.view.callAsyncJavaScript("""
                if (first) {
                  for (let i=1; i<=8; i++) localStorage.setItem('copy.'+i,JSON.stringify({version:1,score:i}))
                  localStorage.setItem('run.1','broken')
                }
                window.addEventListener('teleos:saves-legacy-v1',({detail}) => {
                  const {slot,copies,states,propose} = detail
                  if (!Object.isFrozen(copies) || copies[0] !== null ||
                      states[0] !== (slot===1 ? 'damaged' : 'empty')) return
                  const row = {index:1,label:'Run '+slot,payload:{score:JSON.parse(copies[1]).score}}
                  propose(row)
                  row.payload.score = 200
                })
                try {
                  const rows = await TeleOS.saves.list()
                  const {entry} = await TeleOS.saves.read(8)
                  return rows.every(r=>r.status==='ready') && entry.payload.score===8 &&
                    localStorage.getItem('run.1')==='broken' && JSON.parse(localStorage.getItem('copy.8')).score===8
                    ? 'ready' : 'wrong copy'
                } catch (e) { return e.code }
                """, arguments: ["first": attempt == 1], in: nil, contentWorld: .page)
            try require(result as? String == (attempt == 1 ? "LEGACY" : "ready"),
                "Unexpected declared transfer result \(String(describing: result))")
            await withCheckedContinuation { continuation in session.close { continuation.resume() } }
            if attempt == 1 {
                try require(try vault.call(["op":"snapshot","id":game.id]) is NSNull,
                    "Intermediate consent wrote a catalog")
            }
            if attempt == 3 {
                try require(prompts.isEmpty, "An accepted transfer prompted again")
            } else {
                try require(prompts.count == 2, "Expected two short review pages")
                for (i, page) in prompts.enumerated() {
                    let alert = GameSaveLink.reviewAlert(page)
                    alert.layout()
                    try require(alert.buttons.map(\.title) == ["Cancel", i == 0 ? "Next" : "Continue"],
                        "Wrong buttons on page \(i+1): \(alert.buttons.map(\.title))")
                    try require(alert.window.defaultButtonCell === alert.buttons[0].cell,
                        "Cancel must be the default on page \(i+1)")
                    try require(alert.window.initialFirstResponder === alert.buttons[0],
                        "Cancel must have focus on page \(i+1)")
                    try require(alert.informativeText.contains("copy."),
                        "Missing source on page \(i+1): \(alert.informativeText)")
                }
            }
        }
        print("PASS WebKit declared transfer, protected backup, cancel on page two, commit and reopen")
    }

    private static func checkSharedCapacity(_ host: ConsoleWindow, folder: URL) async throws {
        let root = folder.appendingPathComponent("book")
        let site = root.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let manifest = root.appendingPathComponent("cartridge.xml")
        let xml = """
            <cartridge schema="1" id="checks.one-book"><title>Whole book</title>
              <runtime type="web" root="site" entry="index.html" network="offline"/>
              <portableSaves api="1" model="shared" slots="1" schema="1" validator="book.json"/>
            </cartridge>
            """
        let rules = """
            {"type":"object","properties":{"parts":{"type":"array","minItems":8,"maxItems":8,"items":{"type":"string","maxLength":1048576}}},"required":["parts"],"additionalProperties":false}
            """
        try Data(xml.utf8).write(to: manifest, options: .withoutOverwriting)
        try Data(rules.utf8).write(to: site.appendingPathComponent("book.json"), options: .withoutOverwriting)
        let startup = """
            <!doctype html><title>Book probe</title>
            <script>
              window.opening = 'waiting'
              TeleOS.saves.list().then(rows => { opening = rows[0].status }, e => { opening = e.code })
            </script>
            """
        try Data(startup.utf8)
            .write(to: site.appendingPathComponent("index.html"), options: .withoutOverwriting)
        let game = try Cartridge(at: manifest)
        let vault = try host.console.saveProfile.open()
        func backgroundLaunch() async throws -> GameSession {
            let session = try GameSession(game: game, frames: Array(repeating: nil, count: 4),
                immersive: false, store: .nonPersistent(), profile: host.console.saveProfile)
            session.view.frame = CGRect(x: 0, y: 0, width: 850, height: 480)
            host.window?.contentView?.addSubview(session.view, positioned: .below, relativeTo: host.homeView)
            session.didLoad = { [weak session] in session?.suspend() }
            session.load()
            try await wait("shared book") { session.ready && session.suspended }
            try await webWait(session.view, "TeleOS.suspended")
            try require(try await js(session.view, "opening") as? String == "waiting", "Inactive launch settled before play")
            try require(try vault.call(["op":"snapshot","id":game.id]) is NSNull, "Inactive launch touched the book")
            return session
        }
        let cancelled = try await backgroundLaunch()
        await withCheckedContinuation { continuation in cancelled.close { continuation.resume() } }
        try require(try vault.call(["op":"snapshot","id":game.id]) is NSNull, "Closing an inactive launch touched the book")
        let session = try await backgroundLaunch()
        session.resume(frames: Array(repeating: nil, count: 4))
        try await webWait(session.view, "!TeleOS.suspended && opening==='empty'")
        print("PASS first save request waits through an inactive launch, close is safe and resume completes")
        let check = try await session.view.callAsyncJavaScript("""
            const api = TeleOS.saves
            const [row] = await api.list()
            if (api.model !== 'shared' || api.capacity !== 1 || row.status !== 'empty') return false
            const MiB = 1024 * 1024
            const parts = Array(8).fill('')
            const tail = MiB - JSON.stringify({parts}).length
            for (let i=0; i<7; i++) parts[i] = String(i).repeat(MiB)
            parts[7] = '7'.repeat(tail)
            const request = {slot:1,token:row.token,label:'One book',payload:{parts}}
            const ack = await api.write(request)
            request.token = ack.token
            parts[7] += 'x'
            try { await api.write(request); return false } catch (e) {
              if (!['INVALID','QUOTA'].includes(e.code)) return false
            }
            const {token,entry} = await api.read(1)
            return token === ack.token && entry.saveId === ack.saveId &&
              entry.payload.parts.every((v,i)=>v === parts[i].slice(0,i === 7 ? tail : MiB))
            """, arguments:[:], in:nil, contentWorld:.page)
        try require(check as? Bool == true, "Shared book size or oversized write guard failed")
        await withCheckedContinuation { continuation in session.close { continuation.resume() } }
        print("PASS WebKit 8 MiB shared book, one byte over rejected without replacing the original")
    }
}
#endif
