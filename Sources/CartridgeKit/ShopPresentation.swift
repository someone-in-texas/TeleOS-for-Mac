import Foundation

/// Optional editorial choices belong to one shop. They never change the
/// developer manifest, the software Home installs or the access review.
public struct ShopPresentation: Sendable, Equatable {
    public enum CoverMode: String, Sendable { case fallback, override }
    public enum Source: String, Sendable { case shop, repository }

    public struct Cover: Sendable, Equatable {
        public let src: String
        public let mode: CoverMode
    }

    public struct Screenshots: Sendable, Equatable {
        public let source: Source
        public let frames: [PackageListing.Screenshot]
    }

    public private(set) var summary: String?
    public private(set) var genre: String?
    public private(set) var cover: Cover?
    public private(set) var screenshots: Screenshots?

    /// Shop files are part of the accepted snapshot. Repository media
    /// remains lazy, pinned and subject to the normal preview cache.
    public private(set) var artwork: Data?
    public private(set) var images: [Data] = []

    init(_ node: XMLElement) throws {
        summary = try node.shopText("description", limit: 480)
        genre = try node.shopText("genre", limit: 40)
        if let image = try node.single("cover") {
            try image.check(["src", "mode"])
            guard let mode = CoverMode(rawValue: image.attribute(forName: "mode")?.stringValue ?? "fallback") else {
                throw CartridgeError("Choose fallback or override for the cover mode.")
            }
            cover = Cover(src: try Self.path(image), mode: mode)
        }
        if let set = try node.single("screenshots") {
            try set.check(["source"], children: ["screenshot"])
            let frames = try Self.frames(set, tag: "screenshot")
            guard !frames.isEmpty,
                let source = Source(rawValue: set.attribute(forName: "source")?.stringValue ?? "shop")
            else { throw CartridgeError("Choose shop or repository and provide one to eight screenshots.") }
            screenshots = Screenshots(source: source, frames: frames)
        }
    }

    private static func path(_ image: XMLElement) throws -> String {
        let path = image.attribute(forName: "src")?.stringValue ?? ""
        try ShopResources.validate(path)
        _ = try ShopResources.imageType(path)
        return path
    }

    static func frames(_ node: XMLElement, tag: String) throws -> [PackageListing.Screenshot] {
        let frames = try node.elements(forName: tag).map { image in
            try image.check(["src", "caption"])
            let caption = try ShopXML.display(image.field("caption", limit: 160), field: "caption", limit: 160)
            return PackageListing.Screenshot(src: try path(image), caption: caption)
        }
        guard frames.count <= 8, Set(frames.map { $0.src.lowercased() }).count == frames.count else {
            throw CartridgeError("Use up to eight distinct screenshot paths.")
        }
        return frames
    }

    mutating func merge(_ other: Self) throws {
        func combined<T: Equatable>(_ first: T?, _ next: T?) throws -> T? {
            guard first == nil || next == nil || first == next else {
                throw CartridgeError("Conflicting presentation for repeated entries.")
            }
            return first ?? next
        }
        summary = try combined(summary, other.summary)
        genre = try combined(genre, other.genre)
        cover = try combined(cover, other.cover)
        screenshots = try combined(screenshots, other.screenshots)
    }

    mutating func read(in files: ShopResources) throws {
        artwork = try cover.map { try files.image($0.src) }
        if let screenshots, screenshots.source == .shop {
            images = try screenshots.frames.map { try files.image($0.src) }
        }
    }

    /// Recheck the bytes selected for a local install without decoding
    /// them a second time or touching unrelated listings.
    func matches(_ files: ShopResources) throws -> Bool {
        if let cover, let artwork, try files.read(cover.src, limit: artwork.count) != artwork { return false }
        if let screenshots, screenshots.source == .shop {
            guard screenshots.frames.count == images.count else { return false }
            for (frame, bytes) in zip(screenshots.frames, images) {
                if try files.read(frame.src, limit: bytes.count) != bytes { return false }
            }
        }
        return true
    }

    public func resolvedCover(_ developer: @autoclosure () -> Data?) -> Data? {
        if cover?.mode == .override, let artwork { return artwork }
        return developer() ?? artwork
    }
}
