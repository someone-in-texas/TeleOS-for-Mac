#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkShopPresentation(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard let window = host.window, let gallery = store.current, gallery.official, !store.canUseNetwork,
            let sample = store.shops.first(where: \.sample), c.testing
        else { throw CartridgeError("Use the offline starter shops") }
        let frame = window.frame
        let level = c.music
        let motion = c.reducedMotion
        defer {
            c.music = level
            c.reducedMotion = motion
            window.setFrame(frame, display: true)
            c.usingPad = false
            c.navigationPriority = NavigationPriority()
            store.visited[sample.id] = nil
            store.choose(0)
            store.selector()
        }
        func glowing(_ layer: CALayer?) -> Bool {
            guard let layer else { return false }
            return layer.animation(forKey: "glow") != nil && layer.animation(forKey: "drift") != nil
                || layer.sublayers?.contains(where: glowing) == true
        }
        func shot(_ name: String) async throws {
            store.message = nil
            try await pause(0.28)
            try capture(host.homeView, "shops-" + name)
        }
        c.reducedMotion = false
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try await wait("Gallery aurora") { glowing(host.homeView.layer) }
        }
        c.reducedMotion = true
        try await wait("shop reduced motion") { !glowing(host.homeView.layer) }
        c.music = 3
        try require(store.music != nil && !store.padEnabled, "Shipped music or permission changed")
        c.navigationPriority = NavigationPriority()
        try await tap(2, c)
        try require(store.music == nil, "Controller mute failed")
        let reopened = ShopStore(personal: c.personal, defaults: c.defaults, testing: true)
        try require(reopened.mutedShops == [gallery.id], "Per-shop mute was lost")
        try await shot("quiet")
        store.choose(store.shops.firstIndex(where: \.sample)!)
        try require(store.music != nil && store.music != gallery.catalog?.theme?.music, "Wrong music on switch")
        store.choose(0)
        try await tap(2, c)
        c.music = 0
        store.toggleMusic()
        try require(c.music == 0 && store.mutedShops.isEmpty, "Shop overrode global mute")
        c.music = level
        let long = "Beyond the Observatory and the Lanterns of the Northern Night Sky"
        let root = c.personal.appendingPathComponent("Tall theme")
        let file = root.appendingPathComponent(ShopCatalog.manifest)
        let fm = FileManager.default
        try fm.copyItem(at: Resources.shops.appendingPathComponent("Orbit Arcade"), to: root)
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 900, bitsPerSample: 8,
                samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0), let bytes = bitmap.bitmapData
        else { throw CartridgeError("Missing test bitmap") }
        memset(bytes, 255, bitmap.bytesPerRow * bitmap.pixelsHigh)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CartridgeError("Couldn't make portrait test image")
        }
        try data.write(to: root.appendingPathComponent("tall.png"))
        let xml = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "<name>Orbit Arcade</name>", with: "<name>\(long)</name>")
            .replacingOccurrences(of: "assets/sky.webp", with: "tall.png")
            .replacingOccurrences(of: "assets/orbit.png", with: "tall.png")
            .replacingOccurrences(of: "#FFF9E8", with: "#010101")
            .replacingOccurrences(of: "#FFC767", with: "#011010")
            .replacingOccurrences(of: "<music>assets/moonglow.mp3</music>", with: "")
        try Data(xml.utf8).write(to: file)
        let extreme = try Storefront(ShopSubscription(ShopCatalog(at: root)))
        let normal = ShopPalette(extreme.catalog?.theme, highContrast: false)
        let high = ShopPalette(extreme.catalog?.theme, highContrast: true)
        try require(
            normal.accent.luminance >= 0.62 && normal.text.luminance >= 0.82 && high.accent.luminance >= 0.8,
            "Unreadable colors")
        store.shops.append(extreme)
        store.choose(store.shops.count - 1)
        try require(store.music == nil, "Missing music fell through to Home")
        window.setFrame(NSRect(x: 0, y: 0, width: 864, height: 515), display: true)
        try await shot("light-theme")
        store.browse(extreme.id)
        window.setFrame(NSRect(x: 0, y: 0, width: 1590, height: 598), display: true)
        try await shot("wide-theme")
        window.setFrame(NSRect(x: 0, y: 0, width: 900, height: 980), display: true)
        store.showItem(store.focus.item)
        try await shot("tall-theme")
        window.setFrame(frame, display: true)
        store.selector()
        try Data(xml.replacingOccurrences(of: "tall.png", with: "absent.png").utf8).write(to: file)
        store.refresh(extreme.id, manual: true)
        await store.refreshJobs[extreme.id]?.value
        try require(
            store.current?.error != nil && store.catalog?.theme?.background == data, "Bad theme replaced saved art")
        store.shops.removeAll { $0.id == extreme.id }
        store.browse(sample.id)
        try await tap(3, c)
        try await tap(1, c)
        try require(store.selected.map(store.saved) == true, "Detail lost saved heart")
        try await tap(3, c)
        try require(store.wishlist.items.isEmpty, "Detail couldn't unsave")
        try await tap(3, c)
        store.back()
        store.chooseRow(2)
        try await tap(3, c)
        store.selector()
        try await tap(3, c)
        try require(store.page == .wishlist && store.wishes.count == 2, "Couldn't open wishlist")
        try await tap(13, c)
        try await shot("wishes")
        try await tap(1, c)
        try require(store.page == .detail && store.selected?.kind == .controller, "Wrong listing opened")
        try await tap(0, c)
        try require(store.page == .wishlist && store.cursor == 1, "Wishlist position lost")
        let saved = ShopStore(personal: c.personal, defaults: c.defaults, testing: true)
        try require(saved.wishlist == store.wishlist && saved.wishlist.items.count == 2, "Wishlist didn't persist")
        try await tap(3, c)
        try await tap(3, c)
        try require(store.wishes.isEmpty && store.cursor == 0, "Empty wishlist is unusable")
        try await shot("empty-wishes")
        try await tap(0, c)
        try require(!host.canCapture, "Captured a private shop")
        c.dismissPanel()
        try require(!host.canCapture, "Outgoing shop pixels could enter Gallery")
        try await wait("Home image safe") { host.canCapture }
        c.openShops()
        print(
            "PASS motion, shop mute, fallback, malformed media, contrast, portrait, wide, saved offline favorites, cursor and capture privacy"
        )
    }
}
#endif
