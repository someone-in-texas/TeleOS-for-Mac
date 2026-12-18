import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import CartridgeKit

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

private func pictures() -> (URL, PhotoStore) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return (folder, PhotoStore(folder: folder))
}

private func pixels() throws -> CGImage {
    let image = try #require(
        CGImageSourceCreateWithURL(root.appendingPathComponent("Resources/Twilight.png") as CFURL, nil))
    return try #require(
        CGImageSourceCreateThumbnailAtIndex(
            image, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 420,
            ] as CFDictionary))
}

private func bytes(_ image: CGImage) throws -> Data {
    let width = image.width
    let height = image.height
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let p = try #require(context.data)
    return Data(bytes: p, count: width * height * 4)
}

private let menu = PhotoOrigin(screen: "Home", version: "1.3.0")
private let date = Date(timeIntervalSince1970: 1_780_700_400.125)

@Test func photoMetadataAndFiltersRoundTrip() async throws {
    let (folder, store) = pictures()
    defer { try? FileManager.default.removeItem(at: folder) }
    let image = try pixels()
    let game = try Cartridge(at: root.appendingPathComponent("Cartridges/CometRun/cartridge.xml"))
    let p = try await store.capture(
        image, origin: .init(game: game),
        consoleVersion: "1.3.0", at: date, zone: TimeZone(secondsFromGMT: -21600)!)
    #expect(p.metadata.origin.source == .game)
    #expect(p.metadata.origin.gameID == game.id && p.metadata.origin.title == game.title)
    #expect(p.metadata.origin.version == game.version && p.metadata.offset == -21600)
    #expect(p.metadata.timestamp.hasSuffix("-06:00"))
    #expect(p.metadata.capturedAt == date)
    let original = try Data(contentsOf: p.file)
    let properties = try #require(CGImageSourceCreateWithURL(p.file as CFURL, nil))
    let root = try #require(CGImageSourceCopyPropertiesAtIndex(properties, 0, nil) as? [CFString: Any])
    let png = try #require(root[kCGImagePropertyPNGDictionary] as? [CFString: Any])
    #expect(png[kCGImagePropertyPNGTitle] as? String == game.title)
    let version = try #require(game.version)
    #expect((png[kCGImagePropertyPNGDescription] as? String)?.contains("v\(version)") == true)
    let exif = try #require(root[kCGImagePropertyExifDictionary] as? [CFString: Any])
    #expect((exif[kCGImagePropertyExifOffsetTimeOriginal] as? String) == "-06:00")
    #expect(
        (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            == p.metadata.timestamp.prefix(19).replacingOccurrences(of: "-", with: ":").replacingOccurrences(
                of: "T", with: " "))
    var views = Set<Data>()
    for effect in PhotoEffect.allCases {
        let preview = try await store.preview(p, effect: effect, maxSize: 220)
        #expect(preview.width == 220)
        let data = try bytes(preview)
        #expect(views.insert(data).inserted)
        #expect(Set(data).count > 12)
    }
    let unchanged = try await store.index()
    #expect(unchanged.photos == [p])
    for effect in PhotoEffect.allCases where effect != .original {
        let copy = try await store.copy(p, effect: effect, now: date.addingTimeInterval(1))
        #expect(copy.id != p.id && copy.file != p.file && copy.metadata.effect == effect)
        #expect(copy.metadata.parentID == p.id && copy.metadata.originalID == p.id)
        #expect(copy.metadata.origin == p.metadata.origin && copy.metadata.capturedAt == p.metadata.capturedAt)
        #expect(copy.metadata.savedAt > p.metadata.savedAt)
        #expect(copy.metadata.width == image.width && copy.metadata.height == image.height)
        #expect(try Data(contentsOf: p.file) == original)
    }
    let reopened = try await PhotoStore(folder: folder).index()
    #expect(reopened.photos.count == PhotoEffect.allCases.count)
    #expect(reopened.skipped == 0)
    #expect(Set(reopened.photos.map(\.id)).count == reopened.photos.count)
}

@Test func personalFolderCanBeCreatedUnderMacOSTemporaryAlias() async throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.standardizedFileURL
    guard tmp.path.hasPrefix("/var/") else { return }
    let container = URL(fileURLWithPath: "/private" + tmp.path, isDirectory: true).appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: container) }
    let library = container.appendingPathComponent("MyPhotos", isDirectory: true)
    let store = PhotoStore(folder: library)
    let saved = try await store.capture(try pixels(), origin: menu, consoleVersion: "1.5.0")
    let reopened = try await PhotoStore(folder: library.standardizedFileURL).index()
    #expect(reopened.skipped == 0 && reopened.photos.map(\.id) == [saved.id])
}

@Test func homeShotsAndTimeOrder() async throws {
    let (folder, store) = pictures()
    defer { try? FileManager.default.removeItem(at: folder) }
    let image = try pixels()
    let first = try await store.capture(image, origin: menu, consoleVersion: "1.3.0", at: date, zone: .gmt)
    let second = try await store.capture(image, origin: menu, consoleVersion: "1.3.0", at: date, zone: .gmt)
    #expect(first.file != second.file)
    #expect(first.metadata.origin.gameID == nil && first.metadata.origin.source == .console)
    #expect(first.metadata.origin.label == "TeleOS  ·  Home")
    let copy = try await store.copy(first, effect: .wire, now: date.addingTimeInterval(86400))
    let latest = try await store.capture(
        image, origin: .init(screen: "Gallery · Étoiles 🎮", version: "1.3.0"),
        consoleVersion: "1.3.0", at: date.addingTimeInterval(3600), zone: .gmt)
    let contents = try await store.index()
    #expect(PhotoOrder.newest.ordered(contents.photos).first == latest)
    #expect(PhotoOrder.oldest.ordered(contents.photos).last == latest)
    #expect(PhotoOrder.saved.ordered(contents.photos).first == copy)
    for order in PhotoOrder.allCases {
        #expect(order.ordered(contents.photos) == order.ordered(contents.photos.reversed()))
    }
    let final = try await store.copy(copy, effect: .sepia)
    #expect(final.metadata.originalID == first.id && final.metadata.parentID == copy.id)
}

@Test func galleryOrdersUseCaptureLocalTimeAndKeepCopiesWithSource() throws {
    let game = try Cartridge(at: root.appendingPathComponent("Cartridges/CometRun/cartridge.xml"))
    let midday = Date(timeIntervalSince1970: 20_000 * 86400 + 12 * 3600)
    func sample(_ source: PhotoOrigin, _ hours: Int, _ offset: Int) -> Photo {
        let metadata = PhotoMetadata(
            origin: source, consoleVersion: "1.3.0", width: 1, height: 1,
            date: midday.addingTimeInterval(Double(hours) * 3600), zone: TimeZone(secondsFromGMT: offset * 3600)!)
        return Photo(metadata: metadata, file: root)
    }
    let morning = sample(menu, 24, -8)  // 04:00 on day two
    let night = sample(.init(game: game), 0, 11)  // 23:00 on day one
    let noon = sample(menu, 48, 0)
    let copy = Photo(
        metadata: .init(
            copyOf: night.metadata, effect: .mono,
            now: midday.addingTimeInterval(72 * 3600)), file: root)
    let input = [night, noon, copy, morning]
    #expect(PhotoOrder.clock.ordered(input) == [morning, noon, copy, night])
    #expect(PhotoOrder.game.ordered(input) == [copy, night, noon, morning])
    #expect(PhotoOrder.newest.ordered(input) == [noon, morning, copy, night])
    #expect(PhotoOrder.oldest.ordered(input) == [night, copy, morning, noon])
    #expect(PhotoOrder.saved.ordered(input) == [copy, noon, morning, night])
    #expect(PhotoOrder.filter.ordered(input) == [copy, noon, morning, night])
}

@Test func albumToleratesMissingMalformedAndReplacedImages() async throws {
    let (folder, store) = pictures()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: folder) }
    let initial = try await store.index()
    #expect(initial.photos.isEmpty && !fm.fileExists(atPath: folder.path))
    let p = try await store.capture(pixels(), origin: menu, consoleVersion: "1.3.0")
    try Data("invalid".utf8).write(to: folder.appendingPathComponent("other.png"))
    try fm.copyItem(at: p.file, to: folder.appendingPathComponent("duplicate.png"))
    try fm.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: p.file)
    let result = try await store.index()
    #expect(result.photos.count == 1 && result.skipped == 3)
    let q = try await store.capture(pixels(), origin: menu, consoleVersion: "1.3.0")
    let other = try Data(contentsOf: q.file)
    try other.write(to: p.file, options: .atomic)
    await #expect(throws: (any Error).self) { try await store.copy(p, effect: .sepia) }
    #expect(try Data(contentsOf: p.file) == other)
    try fm.removeItem(at: q.file)
    await #expect(throws: (any Error).self) { try await store.preview(q, maxSize: 200) }
    await #expect(throws: (any Error).self) { try await store.copy(q, effect: .original) }
}
