import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing

@testable import CartridgeKit

private func withShopMedia(_ body: (ShopResources, URL) throws -> Void) throws {
    let fm = FileManager.default
    let temp = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    let workspace = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: workspace) }
    let root = workspace.appendingPathComponent("Shop", isDirectory: true)
    try fm.createDirectory(at: root.appendingPathComponent("Media"), withIntermediateDirectories: true)
    try body(ShopResources(root: root), root)
}

@Test func shopFilesStayInsideTheSelectedFolder() throws {
    try withShopMedia { resources, root in
        let fm = FileManager.default
        let data = Data("Shop".utf8)
        let file = root.appendingPathComponent("Media/Review.xml")
        try data.write(to: file)
        #expect(try resources.read("Media/Review.xml", limit: 4) == data)
        #expect(throws: CartridgeError.self) { try resources.read("Media/Review.xml", limit: 3) }
        #expect(try resources.file("Media", directory: true).lastPathComponent == "Media")
        #expect(throws: CartridgeError.self) { try resources.file("Media/Review.xml", directory: true) }

        let outside = root.deletingLastPathComponent().appendingPathComponent("Outside")
        try data.write(to: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("redirect"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("inner"), withDestinationURL: file)
        try fm.createSymbolicLink(
            at: root.appendingPathComponent("jump"), withDestinationURL: root.deletingLastPathComponent())
        try fm.linkItem(at: outside, to: root.appendingPathComponent("copy"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: root)
        #expect(throws: CartridgeError.self) { try ShopResources(root: root.appendingPathComponent("alias")) }
        #expect(throws: CartridgeError.self) { try ShopResources(root: root.appendingPathComponent("alias/Media")) }
        #expect(throws: CartridgeError.self) { try ShopResources(root: file) }
        let remote = try #require(URL(string: "https://example.org/"))
        #expect(throws: CartridgeError.self) { try ShopResources(root: remote) }
        try #require(mkfifo(root.appendingPathComponent("pipe").path, 0o600) == 0)
        for path in [
            "", "Media", "media/Review.xml", "Media/review.xml", "Media//Review.xml", "../Outside",
            "/Media/Review.xml", "Media/./Review.xml", "Media/../Media/Review.xml", "Media/Review.xml/",
            "redirect", "inner", "alias/Media/Review.xml", "jump/Outside", "copy", "pipe",
            "file:///outside/art.png",
            "https://example.org/art", "Media/Review.xml\0extra",
        ] {
            #expect(throws: CartridgeError.self) { try resources.file(path) }
        }
        for name in [".hidden", "a\\b", "a?b", "a#b", "a%2Fb", "a:b", "a\u{202e}b", "a\u{2028}b", " leading"] {
            try data.write(to: root.appendingPathComponent(name))
            #expect(throws: CartridgeError.self) { try resources.file(name) }
        }
    }
}

private func shopImage(_ type: String, width: Int = 4, height: Int = 4, frames: Int = 1) throws -> Data {
    let bytes = NSMutableData()
    let target = try #require(CGImageDestinationCreateWithData(bytes, type as CFString, frames, nil))
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    if frames > 1 {
        let loop = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]]
        CGImageDestinationSetProperties(target, loop as CFDictionary)
    }
    for frame in 0..<frames {
        context.setFillColor(red: 0, green: 1, blue: CGFloat(frame), alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        CGImageDestinationAddImage(target, image, nil)
    }
    try #require(CGImageDestinationFinalize(target))
    return bytes as Data
}

@Test func shopArtworkUsesStaticBoundedImagesAndExactTypes() throws {
    try withShopMedia { resources, root in
        let png = try shopImage("public.png")
        let jpeg = try shopImage("public.jpeg")
        // One green pixel, encoded losslessly as WebP.
        let webp = try #require(Data(base64Encoded: "UklGRhwAAABXRUJQVlA4TA8AAAAvAAAAAAfQ/4j+ByKi/wEA"))
        for (file, bytes) in [("gold.png", png), ("cover.JPG", jpeg), ("title.jpeg", jpeg), ("sky.webp", webp)] {
            try bytes.write(to: root.appendingPathComponent(file))
            #expect(try resources.image(file) == bytes)
            #expect(throws: CartridgeError.self, "\(file)") { try resources.music(file) }
        }
        let invalid: [(String, Data)] = [
            ("tail.png", Data(png.dropLast())), ("tail.jpg", Data(jpeg.dropLast())),
            ("tail.webp", Data(webp.dropLast())), ("markup.png", png + Data("<script/>".utf8)),
            ("page.png", Data("<script/>".utf8)), ("wrong.jpg", png), ("cut.png", Data(png.prefix(32))),
            ("large.png", Data(count: 4 * 1_048_576 + 1)), ("wide.png", try shopImage("public.png", width: 4097)),
            ("many.png", try shopImage("public.png", width: 4096, height: 2026)),
            ("animated.png", try shopImage("public.png", frames: 2)), ("vector.svg", png),
        ]
        for (file, bytes) in invalid {
            try bytes.write(to: root.appendingPathComponent(file))
            #expect(throws: CartridgeError.self, "\(file)") { try resources.image(file) }
        }
        try png.write(to: root.appendingPathComponent("cover.JPG"))
        #expect(throws: CartridgeError.self) { try resources.image("cover.JPG") }
    }
}

private func shopWave(rate: Int = 8000, seconds: Int = 1, channels: Int = 1) -> Data {
    func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
    let stride = channels * 2
    let size = rate * seconds * stride
    var data = Data("RIFF".utf8)
    data += littleEndian(UInt32(size + 36))
    data += Data("WAVEfmt ".utf8)
    data += littleEndian(UInt32(16)) + littleEndian(UInt16(1)) + littleEndian(UInt16(channels))
    data += littleEndian(UInt32(rate)) + littleEndian(UInt32(rate * stride))
    data += littleEndian(UInt16(stride)) + littleEndian(UInt16(16))
    data += Data("data".utf8) + littleEndian(UInt32(size)) + Data(count: size)
    return data
}

@Test func shopMusicUsesBoundedLocalAudioOnly() throws {
    try withShopMedia { resources, root in
        // Silent MPEG-1 Layer III frames at 128 kb/s and 44.1 kHz.
        let frame = Data([0xff, 0xfb, 0x90, 0x00]) + Data(count: 413)
        let mp3 = Array(repeating: frame, count: 10).reduce(Data(), +)
        var overlong = Data()
        for _ in 0..<6891 { overlong += frame }  // About 180.01 s even though a bitrate estimate gives <180.
        let wav = shopWave(seconds: 180)
        for (file, bytes) in [("loop.wav", wav), ("song.mp3", mp3)] {
            try bytes.write(to: root.appendingPathComponent(file))
            #expect(try resources.music(file) == bytes)
            #expect(throws: CartridgeError.self, "\(file)") { try resources.image(file) }
        }
        let invalid: [(String, Data)] = [
            ("long.mp3", overlong), ("stub.mp3", Data(mp3.prefix(20))), ("id3.mp3", Data("ID3!".utf8)),
            ("link.mp3", Data("#EXTM3U\nhttps://example.org/song".utf8)), ("fake.mp3", wav),
            ("fake.wav", mp3), ("cut.wav", Data(wav.prefix(70))), ("long.wav", shopWave(seconds: 181)),
            ("channels.wav", shopWave(channels: 3)), ("fast.wav", shopWave(rate: 192000)),
            ("playlist.m3u8", wav), ("large.mp3", Data(count: 12 * 1_048_576 + 1)),
        ]
        for (file, bytes) in invalid {
            try bytes.write(to: root.appendingPathComponent(file))
            #expect(throws: CartridgeError.self, "\(file)") { try resources.music(file) }
        }
    }
}

@Test func newCatalogArtCanDisplaceOldPreviewsWithoutLosingReviewHistory() throws {
    try withShopMedia { _, root in
        let source = try GitHubSource("https://github.com/example/game")
        func catalog(_ version: Int, theme: String = "") throws -> ShopCatalog {
            let xml = """
                <shop format="1"><id>example.test</id><name>Games</name><publisher>Example</publisher>
                <description>Games</description><version>\(version)</version><updatePolicy>version</updatePolicy>
                \(theme)<collection name="New"><cartridge><repository>\(source.url)</repository>
                </cartridge></collection></shop>
                """
            try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
            return try ShopCatalog(at: root)
        }

        var shop = try ShopSubscription(catalog(1))
        let id = shop.catalog.entries[0].id
        let xml = """
            <cartridge schema="1" id="example.game"><title>Example</title><runtime type="web"/></cartridge>
            """
        let image = try shopImage("public.jpeg", width: 3840, height: 2160)
        let input = ShopResources.Preview(
            blobs: ["cartridge.xml": Data(xml.utf8)], html: ["index.html"],
            extraScreenshots: (1...8).map { ("frame\($0).jpg", image) })
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: input))
        let revision = try GitRevision(source: source, branch: "main", commit: String(repeating: "b", count: 40))
        let release = GitHubRelease(repositoryID: 4, ownerID: 7, revision: revision, info: package.info)
        try shop.attach(package, release: release, to: id)
        try shop.refresh(catalog(2))
        #expect(shop.catalog.entries[0].pictures.count == 8)

        // Two new 4K images leave insufficient room for the eight 4K previews.
        for file in ["sky.jpg", "sun.jpg"] { try image.write(to: root.appendingPathComponent(file)) }
        let theme = "<theme><background>sky.jpg</background><logo>sun.jpg</logo></theme>"
        #expect(try shop.refresh(catalog(3, theme: theme)))
        #expect(shop.catalog.entries[0].package == nil)
        #expect(shop.catalog.entries[0].expectedID == package.info.id && shop.arrivals.isEmpty)
        #expect(throws: CartridgeError.self) { try shop.attach(package, release: release, to: id) }

        try shop.refresh(catalog(4))
        let moved = GitHubRelease(repositoryID: 4, ownerID: 8, revision: revision, info: package.info)
        #expect(throws: CartridgeError.self) { try shop.attach(package, release: moved, to: id) }
        try shop.attach(package, release: release, to: id)
        #expect(shop.catalog.entries[0].pictures.count == 8)
    }
}

@Test func shopMediaBudgetCountsEachPathOnce() throws {
    try withShopMedia { resources, root in
        let wave = shopWave(rate: 48000, seconds: 60, channels: 2)
        for file in ["one.wav", "two.wav", "three.wav"] {
            try wave.write(to: root.appendingPathComponent(file))
        }
        for file in ["one.wav", "two.wav", "one.wav"] { _ = try resources.music(file) }
        #expect(throws: CartridgeError.self) { try resources.music("three.wav") }
    }
}
