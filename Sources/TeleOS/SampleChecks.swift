#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    /// Exercise the full desktop/TV and reader contracts on a fresh checkout.
    /// No personal cartridge, save file, local movie or credentials are needed.
    static func sampleGame(_ c: Console) throws -> Cartridge {
        guard c.testing else { throw CartridgeError("An isolated library is required") }
        let root=c.personal.appendingPathComponent("Sky Lab",isDirectory:true)
        let site=root.appendingPathComponent("web",isDirectory:true)
        let fm=FileManager.default
        try fm.createDirectory(at:site,withIntermediateDirectories:true)
        func write(_ path:String,_ contents:String)throws{
            try Data(contents.utf8).write(to:root.appendingPathComponent(path))
        }
        try write("cartridge.xml","""
            <cartridge schema="1" id="qa.skylab">
              <title>Sky Lab</title><version>1.0</version>
              <players min="1" max="1"/>
              <runtime type="web" root="web" entry="index.html" suspension="managed"/>
              <input gamepads="horipad-native" controllerPanel="#pads" windowedOnly=".file"/>
              <developerLog src="log.html"><source html="notes.html" assets="media">
                <import path="src/index.ts" bundle="index-*.js"/>
              </source></developerLog>
            </cartridge>
            """)
        try write("web/index.html","""
            <!doctype html><meta charset="utf-8"><title>Sky Lab</title>
            <style>
            body{background:#121531;color:#f5efff;font:600 24px system-ui;padding:7vw}
            button{font:inherit;background:#495bea;color:white;padding:14px 28px;border:none;border-radius:16px}
            button:disabled{opacity:.3;pointer-events:none}div{margin-top:30px}
            </style><h1>Sky Lab</h1><button data-action="play">Launch</button>
            <button data-action="files" onclick="document.querySelector('section').hidden=false">Files</button>
            <div id="pads"></div>
            <div id="overlay"><section class="overlay" hidden>
              <button class="file" data-action="import:slot">Import a save</button>
            </section></div>
            <script>
            const frame=()=>{
              const pad=navigator.getGamepads()[0]
              if(pad?.buttons.some(b=>b.pressed)){
                document.documentElement.dataset.controller=pad.switchLayout?'switch':'standard'
              }
              requestAnimationFrame(frame)
            }
            requestAnimationFrame(frame)
            </script>
            """)
        let media=root.appendingPathComponent("media")
        try fm.createDirectory(at:media,withIntermediateDirectories:true)
        try fm.copyItem(at:Resources.project.appendingPathComponent("Tests/Fixtures/bars.mp4"),to:media.appendingPathComponent("clip.mp4"))
        try fm.copyItem(at:Resources.root.appendingPathComponent("Mark.png"),to:media.appendingPathComponent("mark.png"))
        try write("web/log.html","<p>Built log</p>")
        try write("notes.html","""
            <!doctype html><meta charset="utf-8"><title>Sky Lab notes</title>
            <body style="background:#1c1c3e;color:white;font:500 24px system-ui;margin:6vw">
            <h1>Sky Lab · Flight notes</h1>
            <details id="entries"><summary>Browse entries</summary><input type="search">
            <a href="#orbit">02 Orbit</a><a href="#lift">01 Liftoff</a></details>
            <article id="orbit"><h2>Orbit</h2><img src="mark.png" width="96">
            <video muted preload="none" controls src="clip.mp4"></video></article>
            <article id="lift"><h2>Liftoff</h2></article>
            <script type="module" src="/src/index.ts"></script>
            """)
        try write("web/index-1a2b.js","""
            document.querySelector('input').oninput=event=>{
                for(const a of document.querySelectorAll('a')) a.hidden=!a.innerText.includes(event.target.value)
            }
            document.body.dataset.index='ready'
            """)
        return try Cartridge(at:root.appendingPathComponent("cartridge.xml"))
    }
    static func checkSampleSession(_ host:ConsoleWindow,_ game:Cartridge)async throws {
        let c=host.console
        c.play(game)
        let live=try await playing(c,id:game.id)
        let v=live.view
        try await webWait(v,"!!document.querySelector('[data-teleos-controller]')")
        _=try await js(v,"document.querySelector('[data-teleos-controller]').click()")
        try await wait("native controller panel"){c.suspended && c.panel != nil}
        c.dismissPanel()
        c.resume()
        try await tap(1,c)
        try await webWait(v,"document.documentElement.dataset.controller==='switch'")
        try await checkPause(host,live)
        c.home()
        try await pause(0.28)
        try capture(host.homeView,"suspended")
        try await checkLog(host)
        try require(c.session===live && c.suspended,"Log discarded a suspended game")
    }
}
#endif
