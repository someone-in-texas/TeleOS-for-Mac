#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    /// A developer can check the real title frame for a local cartridge
    /// without touching the user's save data or personal photo directory.
    static func checkGameCapture(_ host: ConsoleWindow, id: String) async throws {
        let c = host.console
        guard c.testing, let index = c.games.firstIndex(where: { $0.id == id }) else {
            throw CartridgeError("Missing cartridge \(id)")
        }
        c.focusCard(index)
        c.startSelected()
        let live = try await playing(c, id: id)
        try await advance(c)
        try await pause(1.5)
        c.handle(.capture)
        try await wait("saving \(id)", timeout: 15) { !c.gallery.writing }
        let photos = try await c.gallery.store.index().photos
        guard let photo = PhotoOrder.newest.ordered(photos).first,
            photo.metadata.origin == PhotoOrigin(game: live.game)
        else { throw CartridgeError("Missing screenshot of \(id)") }
        if !quick {
            try Data(contentsOf: photo.file).write(to: folder.appendingPathComponent("shot-\(live.game.id).png"))
        }
        let preview = try await c.gallery.store.preview(photo, maxSize: 128)
        try require(hasDetail(preview), "Blank title frame for \(id)")
        c.closeGame()
        try await wait("closing \(id)") { c.session == nil && c.atHome }
        print(
            "PASS title capture", id, photo.metadata.origin.version ?? "", photo.metadata.width,
            photo.metadata.height)
    }

    static func checkGallery(_ host: ConsoleWindow) async throws {
        let c = host.console
        let gallery = c.gallery
        guard let window = host.window,
            let commands = NSApp.mainMenu?.item(withTitle: "Game")?.submenu,
            let shortcut = commands.item(withTitle: "Take Screenshot"),
            let game = c.games.first(where: { $0.id == "teleos.comet-run" })
        else {
            throw CartridgeError("Missing screenshot command or sample game")
        }
        try require(
            c.testing && gallery.store.folder.path.hasPrefix(c.personal.path + "/"), "Not an isolated gallery")
        try require(try await gallery.store.index().photos.isEmpty, "Expected an empty MyPhotos")
        try require(
            shortcut.keyEquivalent == "s" && shortcut.keyEquivalentModifierMask == [.command, .shift],
            "Missing screenshot shortcut")
        if quick { window.setContentSize(NSSize(width: 920, height: 529)) }
        try await tap(13, c)
        try await tap(15, c)
        try require(c.tool == .gallery, "Gallery not in the second position")
        try await tap(1, c)
        try await wait("empty gallery scan") { !gallery.indexing }
        try await pause(0.25)
        try capture(host.homeView, "gallery-empty")
        try await tap(0, c)
        c.home()
        c.focusCard(c.games.firstIndex { $0.id == game.id }!)
        c.displayMode(fullscreen: false, changing: true)
        commands.update()
        try require(!shortcut.isEnabled, "Capture enabled during transition")
        c.handle(.capture)
        try require(!gallery.writing, "Transition screenshot")
        c.displayMode(fullscreen: true)
        commands.update()
        try require(shortcut.isEnabled, "Fullscreen capture disabled")

        var input = SwitchPad.Input()
        guard let simple = input.read([0x3f, 0, 0x20, 8, 0, 128, 0, 128, 0, 128, 0, 128]) else {
            throw CartridgeError("Invalid HORIPAD report")
        }
        var report = [UInt8](repeating: 0, count: 49)
        report[0] = 0x30
        report[4] = 0x20
        report[6...11] = [0, 8, 128, 0, 8, 128]
        guard let full = input.read(report) else { throw CartridgeError("Invalid Pro report") }
        var ids = Set<UUID>()
        @discardableResult
        func shutter(
            _ name: String, screen: String? = nil, player: Int = 0,
            pad: PadState? = nil, keyboard: Bool = false
        ) async throws -> Photo {
            try await pause(0.24)
            let start = Date()
            let originalFrames = c.hub.frames
            if let pad {
                c.hub.simulate(index: player, pad)
                c.hub.simulate(index: player, pad)
                try require(c.hub.frames == originalFrames, "Capture leaked to game")
                c.hub.simulate(index: player, PadState())
            } else if keyboard {
                for held in [false, true] {
                    guard
                        let key = NSEvent.keyEvent(
                            with: .keyDown, location: .zero,
                            modifierFlags: [.command, .shift], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, characters: "S",
                            charactersIgnoringModifiers: "S", isARepeat: held, keyCode: 1)
                    else {
                        throw CartridgeError("Couldn't construct screenshot shortcut")
                    }
                    try require(host.routeKey(key), "Shortcut passed through to the game")
                }
            } else {
                commands.update()
                commands.performActionForItem(at: commands.index(of: shortcut))
            }
            let latency = Date().timeIntervalSince(start)
            try require(gallery.writing, "Capture input missed for \(name)")
            try await wait("writing \(name)", timeout: 15) { !gallery.writing }
            let files = try await gallery.store.index()
            guard files.skipped == 0, files.photos.count == ids.count + 1,
                let photo = files.photos.first(where: { !ids.contains($0.id) })
            else {
                throw CartridgeError("Wrong number of files after \(name)")
            }
            let data = photo.metadata
            let expected =
                screen.map { PhotoOrigin(screen: $0, version: Resources.version) } ?? PhotoOrigin(game: game)
            try require(
                data.origin == expected && data.consoleVersion == Resources.version,
                "Unexpected origin for \(name) \(data.origin)")
            try require(
                data.width >= 800 && data.height >= 450 && data.capturedAt >= start.addingTimeInterval(-0.01)
                    && data.capturedAt <= Date(), "Wrong dimensions or date")
            let preview = try await gallery.store.preview(photo, maxSize: 128)
            try require(hasDetail(preview), "Blank capture of \(name)")
            if !quick {
                try Data(contentsOf: photo.file).write(to: folder.appendingPathComponent("shot-\(name).png"))
            }
            ids.insert(photo.id)
            print(
                "Captured", data.origin.label, data.width, data.height,
                String(format: "%.2fs input, %.2fs total", latency, Date().timeIntervalSince(start)))
            return photo
        }

        let home = try await shutter("home", screen: "Home", pad: simple)
        try require(
            home.metadata.origin.gameID == nil && c.selected?.id == game.id, "Home inherited the selected game")
        c.hub.simulate(index: 1, PadState(), model: .proController)
        c.toast = nil
        c.startSelected()
        let live = try await playing(c, id: game.id)
        try await advance(c)
        let shot = try await shutter("game", player: 1, pad: full)
        let original = try Data(contentsOf: shot.file)
        try require(c.state == .playing && live === c.session && c.stats.active, "Capture interrupted play")
        try require(host.playerHint.player == nil, "Capture showed a player warning")
        try await startQuickRace(c, live.view)
        try await webWait(live.view, "document.querySelector('canvas').dataset.state === 'flight'")
        let flying = try await shutter("flight", keyboard: true)
        try require(flying.metadata.origin == shot.metadata.origin && flying.id != shot.id, "In-flight capture")
        try await webWait(live.view, "document.querySelector('canvas').dataset.state === 'flight'")
        c.home()
        try require(c.suspended, "Game didn't suspend")
        try await shutter("suspended", screen: "Home", pad: full)
        c.present(.settings)
        host.batteryHint.show(0, reduced: true)
        try await shutter("settings", screen: "Settings")
        host.batteryHint.clear()
        c.present(.library)
        c.row = c.libraryGames.firstIndex { $0.id == game.id }!
        try await shutter("library", screen: "All Games", pad: simple)
        c.handle(.select)
        c.row = 2
        c.handle(.select)
        try await wait("Comet Run log") { c.reader?.loading == false }
        try await shutter("reader", screen: "Developer Log", pad: full)
        c.closeLog()
        c.home()
        try require(c.suspended && live === c.session && !c.stats.active, "A menu shot resumed the game")
        c.displayMode(fullscreen: false)
        c.perform(.gallery)
        try await wait("gallery scan") { !gallery.indexing }
        try require(gallery.photos.count == ids.count, "Missing screenshots")
        let first = gallery.selected?.id
        try await pause(0.6)
        try capture(host.homeView, "gallery")
        try await shutter("gallery", screen: "Gallery", pad: simple)
        try require(
            gallery.selected?.id == first && gallery.photos.count == ids.count, "Capture lost gallery focus")
        try await tap(5, c)
        try require(gallery.page == 1 && gallery.selected?.id == home.id, "Next page")
        try await tap(4, c)
        try require(gallery.page == 0, "Previous page")
        for order in PhotoOrder.allCases {
            try require(order == gallery.order && gallery.photos == order.ordered(gallery.photos), "Gallery sort")
            try await tap(3, c)
        }
        gallery.focus(gallery.photos.firstIndex { $0.id == shot.id }!)
        try await tap(1, c)
        try await wait("photo viewer") { gallery.image != nil }
        try require(gallery.mode == .viewer && gallery.selected?.id == shot.id, "Wrong photo in viewer")
        try await pause(0.2)
        try capture(host.homeView, "photo")
        try await tap(1, c)
        try await wait("first filter") { gallery.canSave }
        try require(gallery.effect == .sepia && gallery.mode == .filters, "No filters")
        try await tap(15, c)
        try await tap(15, c)
        try await tap(15, c)
        try await wait("filter preview") { gallery.canSave }
        try require(gallery.effect == .neon, "Wrong filter")
        try await pause(0.6)
        try capture(host.homeView, "photo-filters")
        try await tap(3, c)
        try await wait("before image") { !gallery.rendering }
        try require(gallery.comparing && !gallery.canSave, "Comparison saved the wrong image")
        try await tap(3, c)
        try await wait("after image") { gallery.canSave }
        try await tap(2, c)
        try require(gallery.clean, "Controls didn't hide")
        try await tap(0, c)
        try require(!gallery.clean, "Controls didn't return")
        try await tap(0, c)
        try await wait("discard") { !gallery.rendering }
        try require(try await gallery.store.index().photos.count == ids.count, "Preview wrote a file")
        try await tap(1, c)
        try await wait("filter again") { gallery.canSave }
        try await tap(1, c)
        try await wait("full resolution copy", timeout: 18) { !gallery.writing && !gallery.rendering }
        guard let copy = gallery.selected?.metadata else { throw CartridgeError("Copy missing") }
        try require(
            copy.parentID == shot.id && copy.effect == .neon && copy.width == shot.metadata.width
                && copy.height == shot.metadata.height, "Copy lost provenance or size")
        try require(try Data(contentsOf: shot.file) == original, "Edited the original")
        ids.insert(copy.id)
        try await tap(0, c)
        gallery.sort(1)
        gallery.sort(1)
        try await pause(0.6)
        try capture(host.homeView, "gallery-by-game")
        try await tap(0, c)
        c.home()
        c.perform(.gallery)
        try await wait("reopen") { !gallery.indexing }
        try require(Set(gallery.photos.map(\.id)) == ids, "Gallery did not survive reopening")
        try require(c.suspended && c.session === live, "Gallery disturbed the suspension")
        c.home()
        try await pause(0.35)
        // Two separate players can fire at once. One receipt, two photos,
        // and both still belong to the foreground TeleOS screen.
        let feedback = gallery.feedback
        var receipts = 0
        gallery.feedback = { text, image, ok in
            if ok { receipts += 1 }
            feedback?(text, image, ok)
        }
        for (index, pad) in [simple, full].enumerated() {
            c.hub.simulate(index: index, pad)
            c.hub.simulate(index: index, PadState())
        }
        var drained = false
        gallery.afterWrites { drained = true }
        try require(!drained, "Burst did not wait for writes")
        try await wait("two simultaneous captures", timeout: 18) { drained }
        gallery.feedback = feedback
        let burst = try await gallery.store.index().photos.filter { !ids.contains($0.id) }
        try require(burst.count == 2 && receipts == 1, "Unexpected capture or receipt count")
        try require(burst.allSatisfy { $0.metadata.origin == home.metadata.origin }, "Wrong origin in burst")
        c.resume()
        try require(c.session === live && c.state == .playing, "Gallery disturbed resume")
        try await checkWebGL(c, live)
        c.closeGame()
        try await wait("closing game") { c.session == nil }
        print("PASS native and game capture, gallery sort, previews, compare, discard, save as copy and resume")
    }

    // A normal canvas can work while the contents of an accelerated layer
    // disappear. Verify the actual color of a WebGL frame in the saved PNG.
    private static func checkWebGL(_ c: Console, _ live: GameSession) async throws {
        let available = try await js(
            live.view,
            """
            (() => {
                const overlay = document.createElement('canvas');
                const gl = overlay.getContext('webgl2');
                if (!gl) return false;
                overlay.style.cssText = 'position:fixed;inset:25% auto auto 25%;width:50vw;height:50vh;z-index:2147483647';
                document.body.append(overlay);
                function paint() {
                    gl.clearColor(0, 1, 0, 1);
                    gl.clear(gl.COLOR_BUFFER_BIT);
                    requestAnimationFrame(paint);
                }
                paint();
                return true;
            })()
            """)
        guard available as? Bool == true else {
            print("SKIP WebGL 2 unavailable")
            return
        }
        try await advance(c)
        c.handle(.capture)
        try await wait("WebGL photo", timeout: 15) { !c.gallery.writing }
        let photos = try await c.gallery.store.index().photos
        guard let shot = PhotoOrder.newest.ordered(photos).first, shot.metadata.origin.gameID == live.game.id else {
            throw CartridgeError("Missing WebGL shot")
        }
        let image = try await c.gallery.store.preview(shot, maxSize: 128)
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let center = bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB),
            center.greenComponent > 0.90, center.redComponent < 0.15, center.blueComponent < 0.15
        else {
            throw CartridgeError("Missing WebGL layer in screenshot")
        }
        print("PASS WebGL 2 frame")
    }

    /// A WebKit surface may return a correctly sized but blank bitmap on
    /// some display configurations. Check actual color variation as well.
    private static func hasDetail(_ image: CGImage) -> Bool {
        var bytes = [UInt8](repeating: 0, count: 96 * 54 * 4)
        return bytes.withUnsafeMutableBytes { raw in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: 96, height: 54,
                    bitsPerComponent: 8, bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 54))
            let samples = raw.bindMemory(to: UInt32.self)
            return Set(samples).count > 128
        }
    }
}
#endif
