import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// All disk access, decoding and filters run off the UI actor. Each image
/// carries its own catalog record, so a copy or a restart needs no database.
public actor PhotoStore {
    public nonisolated let folder: URL
    private let fm = FileManager.default
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private let thumbnails = NSCache<NSString, CGImage>()
    private static let marker = "TeleOS Photo 1\n"

    public init(folder: URL) {
        self.folder = folder.standardizedFileURL
        thumbnails.totalCostLimit = 36 * 1024 * 1024
    }

    public struct Index: Sendable {
        public internal(set) var photos = [Photo]()
        public internal(set) var skipped = 0
    }

    public func index() throws -> Index {
        var index = Index()
        guard fm.fileExists(atPath: folder.path) else { return index }
        let files = try fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles])
        var seen = Set<UUID>()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            guard file.pathExtension.lowercased() == "png" else { continue }
            if let item = try? autoreleasepool(invoking: { try self.open(file).0 }),
                seen.insert(item.id).inserted
            {
                index.photos.append(item)
            } else {
                index.skipped += 1
            }
        }
        return index
    }

    public func capture(
        _ image: CGImage, origin: PhotoOrigin, consoleVersion: String, at date: Date = Date(),
        zone: TimeZone = .autoupdatingCurrent
    ) throws -> Photo {
        let metadata = PhotoMetadata(
            origin: origin, consoleVersion: consoleVersion, width: image.width,
            height: image.height, date: date, zone: zone)
        return try write(image, metadata: metadata)
    }

    public func preview(_ photo: Photo, effect: PhotoEffect = .original, maxSize: Int, revision: String = "") throws -> CGImage {
        try Task.checkCancellation()
        let size = min(4096, max(32, maxSize))
        let key = "\(photo.id)-\(size)-\(effect.rawValue)-\(revision)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let source = try self.source(for: photo)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CartridgeError("This screenshot could not be decoded.")
        }
        try Task.checkCancellation()
        let result = try render(image, effect: effect)
        if size <= 768 {
            thumbnails.setObject(result, forKey: key, cost: result.bytesPerRow * result.height)
        }
        return result
    }

    public func copy(_ photo: Photo, effect: PhotoEffect, now: Date = Date()) throws -> Photo {
        guard effect != .original else { throw CartridgeError("Choose a filter to save a copy.") }
        let source = try self.source(for: photo)
        guard
            let image = CGImageSourceCreateImageAtIndex(
                source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else {
            throw CartridgeError("The original screenshot is unavailable.")
        }
        let filtered = try render(image, effect: effect)
        return try write(filtered, metadata: PhotoMetadata(copyOf: photo.metadata, effect: effect, now: now))
    }

    private func source(for photo: Photo) throws -> CGImageSource {
        let (current, source) = try open(photo.file)
        guard current.metadata == photo.metadata else {
            throw CartridgeError("Screenshot changed. Refresh Gallery.")
        }
        return source
    }

    private static func allowed(_ width: Int, _ height: Int) -> Bool {
        (1...16384).contains(width) && (1...16384).contains(height) && width * height <= 48_000_000
    }

    // ImageIO may expose a PNG Comment as an EXIF UserComment after an
    // XMP round trip, depending on the OS and the string's character set.
    private static func recordComment(_ props: [CFString: Any]) -> String? {
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        return exif?[kCGImagePropertyExifUserComment] as? String ?? png?[kCGImagePropertyPNGComment] as? String
    }

    private func open(_ file: URL) throws -> (Photo, CGImageSource) {
        let reject = CartridgeError("This file isn’t a valid TeleOS screenshot.")
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        // The personal directory may not exist at initialization. Once
        // created, macOS can shorten its /private/var alias to /var.
        // Compare the same live directory spelling on both sides.
        guard file.isFileURL,
            file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
            info.isRegularFile == true, info.isSymbolicLink != true, let count = info.fileSize,
            (1...220_000_000).contains(count),
            let source = CGImageSourceCreateWithURL(
                file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.png.identifier, CGImageSourceGetCount(source) == 1,
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int,
            Self.allowed(width, height),
            let comment = Self.recordComment(props),
            comment.utf8.count <= 16384, comment.hasPrefix(Self.marker)
        else { throw reject }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let data = Data(comment.dropFirst(Self.marker.count).utf8)
        guard let metadata = try? decoder.decode(PhotoMetadata.self, from: data), metadata.valid,
            metadata.width == width, metadata.height == height
        else { throw reject }
        return (Photo(metadata: metadata, file: file.standardizedFileURL), source)
    }

    private func write(_ image: CGImage, metadata: PhotoMetadata) throws -> Photo {
        guard metadata.valid, Self.allowed(image.width, image.height),
            metadata.width == image.width, metadata.height == image.height
        else {
            throw CartridgeError("The screenshot dimensions or details are invalid.")
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = metadata.timestamp.prefix(19).replacingOccurrences(of: ":", with: "-")
        let destination = folder.appendingPathComponent("\(stem) \(metadata.id.uuidString).png")
        let staging = folder.appendingPathComponent(".\(UUID().uuidString).png")
        defer { try? fm.removeItem(at: staging) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(metadata)
        let comment = Self.marker + String(decoding: data, as: UTF8.self)
        let version = metadata.origin.version.map { " v" + $0 } ?? ""
        let fields: [CFString: Any] = [
            kCGImagePropertyPNGTitle: metadata.origin.label,
            kCGImagePropertyPNGCreationTime: metadata.timestamp,
            kCGImagePropertyPNGSoftware: "TeleOS " + metadata.consoleVersion,
            kCGImagePropertyPNGDescription: metadata.origin.label + version + " · " + metadata.timestamp
                + " · " + metadata.effect.rawValue,
            kCGImagePropertyPNGComment: comment,
        ]
        guard
            let writer = CGImageDestinationCreateWithURL(
                staging as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CartridgeError("Couldn’t write to MyPhotos.") }
        let timestamp = metadata.timestamp
        let exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: timestamp.prefix(19).replacingOccurrences(of: "-", with: ":")
                .replacingOccurrences(of: "T", with: " "),
            kCGImagePropertyExifOffsetTimeOriginal: timestamp.hasSuffix("Z")
                ? "+00:00" : String(timestamp.suffix(6)),
        ]
        CGImageDestinationAddImage(
            writer, image,
            [
                kCGImagePropertyPNGDictionary: fields, kCGImagePropertyExifDictionary: exif,
            ] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw CartridgeError("Couldn’t save the screenshot.") }
        let (verified, _) = try open(staging)
        guard verified.id == metadata.id, verified.metadata.origin == metadata.origin else {
            throw CartridgeError("The screenshot details couldn’t be saved.")
        }
        try fm.moveItem(at: staging, to: destination)
        return Photo(metadata: verified.metadata, file: destination.standardizedFileURL)
    }

    private func render(_ image: CGImage, effect: PhotoEffect) throws -> CGImage {
        if effect == .original { return image }
        let input = CIImage(cgImage: image)
        let extent = input.extent
        let scale = max(0.3, max(extent.width, extent.height) / 1440)
        let output: CIImage
        func tint(_ source: CIImage, from: CIColor, to: CIColor) -> CIImage {
            source.applyingFilter("CIFalseColor", parameters: ["inputColor0": from, "inputColor1": to])
        }
        func edges(_ intensity: Double) -> CIImage {
            input.clampedToExtent().applyingFilter("CIEdges", parameters: ["inputIntensity": intensity])
                .cropped(to: extent)
        }
        switch effect {
        case .original: return image
        case .sepia:
            output = input.applyingFilter("CISepiaTone", parameters: ["inputIntensity": 0.92])
        case .mono:
            output = input.applyingFilter(
                "CIColorControls",
                parameters: [
                    "inputSaturation": 0, "inputContrast": 1.12,
                ])
        case .wire:
            output = tint(
                edges(5.5), from: CIColor(red: 0.004, green: 0.01, blue: 0.04),
                to: CIColor(red: 0.23, green: 1, blue: 0.88))
        case .neon:
            let lights = edges(3.2).applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.9])
                .clampedToExtent().applyingFilter(
                    "CIBloom", parameters: ["inputRadius": 10 * scale, "inputIntensity": 1.5])
            let base = input.applyingFilter(
                "CIColorControls",
                parameters: [
                    "inputSaturation": 1.55, "inputBrightness": -0.13,
                ])
            output = lights.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: base])
        case .pixel:
            output = input.clampedToExtent().applyingFilter(
                "CIPixellate",
                parameters: [
                    "inputScale": max(3, round(12 * scale)),
                    "inputCenter": CIVector(x: extent.midX, y: extent.midY),
                ])
        case .dusk:
            output = tint(
                input, from: CIColor(red: 0.055, green: 0.018, blue: 0.20),
                to: CIColor(red: 1, green: 0.65, blue: 0.50))
        case .print:
            output = tint(
                input.applyingFilter(
                    "CIDotScreen",
                    parameters: [
                        "inputWidth": max(3, 7 * scale), "inputAngle": 0.53, "inputSharpness": 0.83,
                    ]),
                from: CIColor(red: 0.02, green: 0.024, blue: 0.08),
                to: CIColor(red: 1, green: 0.89, blue: 0.68))
        case .instant:
            output = input.applyingFilter("CIPhotoEffectInstant")
        }
        guard
            let result = context.createCGImage(
                output.cropped(to: extent), from: extent, format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        else {
            throw CartridgeError("Couldn’t apply this filter.")
        }
        return result
    }
}
