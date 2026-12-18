#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkNavigation(_ host: ConsoleWindow) async throws {
        let c = host.console
        let gallery = c.gallery
        guard let window = host.window, c.testing else { throw CartridgeError("Need test window") }
        window.setContentSize(CGSize(width: 960, height: 540))
        c.hub.simulate(index: 1, PadState(), model: .proController)
        c.usingPad = true
        c.toast = nil
        let canvas = CGContext(
            data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func photo(_ n: Int) async throws -> Photo {
            canvas.setFillColor(gray: CGFloat(n % 10) / 30, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            return try await gallery.store.capture(
                canvas.makeImage()!,
                origin: PhotoOrigin(screen: "Card \(n)", version: Resources.version),
                consoleVersion: Resources.version, at: Date(timeIntervalSince1970: Double(n) * 3600))
        }

        // Recreate the reported sequence. Save a Neon copy, leave the grid,
        // take a new shot and return with the old selection shifted one slot.
        let first = try await photo(1)
        var beeps = 0
        gallery.shutter = { beeps += 1 }
        c.perform(.gallery)
        try await wait("first card") { !gallery.indexing && gallery.selected?.id == first.id }
        c.handle(.select)
        try await wait("first photo") { gallery.image != nil }
        gallery.preview(.neon)
        try await wait("Neon") { gallery.canSave }
        c.handle(.select)
        try await wait("Neon copy") { gallery.photos.count == 2 && !gallery.writing && !gallery.rendering }
        c.handle(.back)
        try await pause(0.25)
        let copy = gallery.selected?.id
        c.handle(.back)
        try await pause(0.3)
        let third = try await photo(3)
        c.perform(.gallery)
        try await wait("third card") { gallery.photos.count == 3 && !gallery.indexing }
        try require(gallery.selected?.id == copy && gallery.cursor == 1, "Did not follow the selected copy")
        try await checkFocus(host, name: "return")
        try await tap(15, c)
        try require(gallery.selected?.id == first.id, "Could not reach oldest photo")
        try await checkFocus(host, name: "oldest")
        try await tap(14, c)
        try await tap(14, c)
        try require(gallery.selected?.id == third.id, "Could not reach newest photo")
        try await checkFocus(host, name: "newest")
        try require(beeps == 0, "Filter preview or copy fired the shutter")
        guard
            let wheel = CGEvent(
                scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                wheel1: -1, wheel2: 0, wheel3: 0
            ).flatMap({ NSEvent(cgEvent: $0) })
        else { throw CartridgeError("Missing scroll wheel") }
        host.scrollSelection(wheel, gallery: true)
        try require(gallery.cursor == 1, "Scroll wheel did not reach next card")
        for i in 4...11 { _ = try await photo(i) }
        gallery.refresh()
        try await wait("older page") { !gallery.indexing && gallery.page == 1 }
        try require(gallery.selected?.id == copy, "Insertion lost selected photo")
        host.scrollSelection(wheel, gallery: true)
        try require(gallery.selected?.id == first.id, "Wheel did not reach the last card")
        c.handle(.previous)
        try require(gallery.page == 0, "Return to first page")
        c.handle(.next)
        try require(gallery.selected?.id == first.id, "Lost selection across pages")
        print("PASS Gallery cursor and painted selection after copy, close, capture and reopen")

        try await tap(14, c)
        let selected = gallery.selected?.id
        try await tap(15, c, player: 1)
        try require(gallery.selected?.id == selected && host.playerHint.player == 1, "Guest stole selection")
        c.handle(.capture)
        try await wait("shutter") { !gallery.writing }
        try require(beeps == 1, "Missing successful shutter")
        gallery.capture(origin: first.metadata.origin, at: Date()) { throw CartridgeError("Test failure") }
        try await wait("simulated failed capture") { !gallery.writing }
        try require(beeps == 1, "Shutter fired on failure")
        c.desktopInput()
        c.handle(.right)
        let mouseSelection = gallery.selected?.id
        try await tap(14, c)
        try require(
            mouseSelection != selected && gallery.selected?.id == mouseSelection && !c.usingPad,
            "Player 1 overrode the keyboard or mouse")
        c.handle(.back)
        c.navigationPriority = NavigationPriority()
        c.home()
        try await tap(13, c)
        let tool = c.tool
        try await tap(15, c, player: 1)
        try require(c.tool == tool && host.playerHint.player == 1, "Guest stole Home selection")
        c.hub.simulate(index: 0, nil)
        try await tap(15, c, player: 1)
        try require(c.tool != tool, "Empty first seat locked Home")
        var priority = NavigationPriority()
        try require(priority.accepts(0, at: 0, hasFirst: true, choosingSeat: false), "Player 1 denied")
        try require(!priority.accepts(1, at: 1.99, hasFirst: true, choosingSeat: false), "No protection")
        try require(
            priority.accepts(1, at: 2.01, hasFirst: true, choosingSeat: false), "Guest never regained control")
        print("PASS controller priority, desktop controls, empty first seat, wheel, paging and shutter")
    }

    // Use dark, solid test cards and sample the actual turquoise top/bottom
    // outlines. Checking the model alone cannot detect stale SwiftUI tiles.
    private static func checkFocus(_ host: ConsoleWindow, name: String) async throws {
        try await pause(0.32)
        let gallery = host.console.gallery
        guard #available(macOS 14.4, *), let pixels = try? await host.windowImage(host.homeView.bounds) else {
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        var columns = [Int]()
        for column in 0..<3 {
            let x = Int(CGFloat(162 + column * 420) * CGFloat(pixels.width) / 1440)
            let colored = (pixels.height / 10..<pixels.height * 9 / 10).filter { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent < 0.66 && color.greenComponent > 0.84 && color.blueComponent > 0.86
            }
            if colored.count >= 2 { columns.append(column) }
        }
        print("Gallery", name, "cursor", gallery.cursor, "highlighted", columns)
        if !quick {
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: folder.appendingPathComponent("selection-\(name).png"))
        }
        try require(columns == [gallery.cursor % 3], "Stale selection border at \(name)")
    }
}
#endif
