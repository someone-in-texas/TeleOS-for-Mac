#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    /// Wait for the podium, then capture the unlocked controls. The
    /// deterministic display clock advances independently of CSS animations.
    static func checkPodium(_ web: WKWebView, image: String) async throws {
        try await webWait(
            web,
            """
            !document.querySelector('#menu').inert &&
              !!document.querySelector('.podium .leaders .craft') &&
              !!document.querySelector('.podium h2')?.textContent
            """)
        if quick { return }
        if CommandLine.arguments.contains("--offscreen") {
            _ = try await js(
                web,
                """
                document.querySelector('.results').getAnimations({subtree:true})
                  .filter(a=>a.effect.getTiming().iterations===1).forEach(a=>a.finish())
                """)
        }
        try await snapshot(web, image)
    }

    /// Play a full night race in the bundled game using the same input bridge
    /// as a real controller. Advance display frames without editing game state.
    static func checkStartingGrid(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing Comet Run")
        }
        for i in 1...3 { c.hub.simulate(index: i, PadState()) }
        c.play(game)
        let web = try await playing(c, id: game.id).view
        let fast = CommandLine.arguments.contains("--offscreen")
        func check(_ expression: String) async throws {
            try await webWait(web, expression)
        }
        func press(_ codes: Int...) async throws {
            for code in codes { try await tap(code, c) }
        }
        func page(_ name: String) async throws {
            try await check("document.body.dataset.page === '\(name)'")
        }
        func preview(_ name: String) async throws {
            guard !quick else { return }
            if fast {
                _ = try await js(
                    web,
                    """
                    document.getAnimations().filter(a=>a.effect.getTiming().iterations===1)
                        .forEach(a=>a.finish())
                    """)
            }
            try await snapshot(web, "comet-" + name)
        }
        func until(_ second: Int) async throws {
            if fast {
                for _ in 0..<50 {
                    let passed =
                        try await js(
                            web,
                            """
                            (() => {
                                for (let i=0; i<32; i++) {
                                    if (+document.querySelector('#timer').textContent <= \(second) ||
                                        document.body.dataset.page !== 'flight') return true
                                    advanceTestDisplay(1)
                                }
                                return false
                            })()
                            """) as? Bool
                    if passed == true { return }
                }
                throw CartridgeError("Timer did not reach \(second)")
            }
            try await webWait(web, "Number(document.querySelector('#timer').textContent)<=\(second)", timeout: 70)
        }
        try await page("title")
        // Music streams through media elements. Short effects use Web Audio.
        // Observe playback in this test page without replacing either decoder.
        _ = try await js(
            web,
            """
            window.flightStreams=[]
            const playStream=HTMLMediaElement.prototype.play
            HTMLMediaElement.prototype.play=function(...args){
                this.muted=true
                flightStreams.push(this)
                return playStream.apply(this,args)
            }
            window.flightsHeard=[]
            const beginSound=AudioBufferSourceNode.prototype.start
            AudioBufferSourceNode.prototype.start=function(...args){
                beginSound.apply(this,args)
                flightsHeard.push({loop:this.loop,duration:this.buffer.duration})
            }
            document.getElementById('radio').click()
            """)
        try await page("radio")
        try await check("document.querySelectorAll('.presets .station').length===6")
        try await check("document.querySelectorAll('.songs .station').length===14")
        try await check(
            "flightStreams.some(p=>p.src.endsWith('/meridian.mp3') && !p.paused && p.duration>150 && p.currentTime>0)")
        try await preview("radio")
        _ = try await js(web, "document.getElementById('tune-midnight').click()")
        try await check(
            """
            localStorage.getItem('comet.station')==='midnight' &&
              flightStreams.some(p=>p.src.endsWith('/midnight.mp3') &&
                p.loop && !p.paused && p.duration>38 && p.currentTime>0)
            """)
        _ = try await js(
            web, "document.getElementById('tune-auto').click();document.getElementById('back').click()")
        try await press(12, 12, 12, 12)
        try await chooseQuickRace(c, web)
        try await press(14)
        try await check("document.body.dataset.sky==='midnight'")
        try await press(13, 13, 13, 1)
        try await page("grid")
        try await check("TeleOS.playerCount===4 && document.getElementById('takeoff').disabled")
        try await tap(0, c, player: 1)
        try await tap(1, c, player: 1)
        try await check("document.querySelectorAll('.joined').length===1")
        for i in 1...3 { try await tap(0, c, player: i) }
        try await check(
            "document.querySelectorAll('.joined').length===4 && document.querySelector('.picked').id==='takeoff'")
        c.hub.simulate(index: 3, nil)
        try await check("document.querySelectorAll('.joined').length===3")
        c.hub.simulate(index: 3, PadState())
        try await tap(0, c, player: 3)
        try await check("document.querySelectorAll('.joined').length===4")
        try await preview("grid")
        try await press(1)
        try await page("flight")
        try await check(
            "document.querySelectorAll('.score').length===4 && !document.querySelector('#countdown').hidden && document.querySelector('#timer').textContent==='60'"
        )
        try await preview("start")
        try await until(58)
        try await check("document.querySelector('#countdown').hidden")
        try await press(1)
        try await check("flightsHeard.some(p=>!p.loop && p.duration<4)")
        try await preview("boost")
        print("PASS local music and effects, four starters, grid leave and reconnect, night launch")
        for n in [3, 2, 1] {
            try await until(n)
            try await check("document.querySelector('#countdown').textContent==='Finish\(n)'")
            if n == 3 { try await preview("countdown") }
        }
        var held = PadState()
        held.buttons[1] = 1
        c.hub.simulate(index: 0, held)
        try await advance(c)
        if fast { try await until(0) }
        try await page("finish")
        let ready = try await js(
            web,
            """
            Array.from(document.querySelectorAll('.podium .craft')).some(
              ship => ship.querySelector('img')?.naturalWidth > 0)
            """)
        try require(ready as? Bool == true, "Missing the winning ship at the start of the debrief")
        try await check(
            "document.getElementById('menu').inert && document.getElementById('results').textContent.includes('P4')"
        )
        _ = try await js(
            web,
            """
            document.getElementById('again').click()
            dispatchEvent(new KeyboardEvent('keydown',{code:'Enter'}))
            dispatchEvent(new KeyboardEvent('keydown',{code:'Escape'}))
            """)
        try await page("finish")
        try await preview("debrief")
        if fast { _ = try await js(web, "advanceTestDisplay(62)") }
        try await checkPodium(web, image: "comet-podium")
        try await tap(0, c, player: 1)
        try await page("finish")
        c.hub.simulate(index: 0, PadState())
        try await advance(c)
        try await press(1)
        try await page("flight")
        try await check(
            "document.querySelectorAll('.score').length===4 && document.querySelector('#countdown').textContent.includes('Launch')"
        )
        c.closeGame()
        try await wait("close night race") { c.session == nil }
        print("PASS finish countdown, blocked input, fresh P1 press, same four pilots on rematch")
    }
}
#endif
