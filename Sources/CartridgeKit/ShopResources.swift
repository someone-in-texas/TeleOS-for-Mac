import AudioToolbox
import Darwin
import Foundation
import ImageIO

/// Read a single shop or package without following links. Keep validated
/// bytes so a later change to a file can't change the displayed snapshot.
final class ShopResources {
    let root: URL
    struct Budget: Sendable {
        var media = 32 * 1_048_576
        var pixels = 80_000_000
        var manifests = 16 * 1_048_576

        /// Cached packages count against the same limits as newly read files.
        mutating func charge(_ cost: Self) throws {
            guard cost.manifests <= manifests else {
                throw CartridgeError("Use at most 16 MiB of package manifests per catalog.")
            }
            try charge(bytes: cost.media, pixels: cost.pixels)
            manifests -= cost.manifests
        }

        func usage(since start: Self) -> Self {
            Self(media: start.media - media, pixels: start.pixels - pixels, manifests: start.manifests - manifests)
        }

        mutating func charge(bytes: Int, pixels: Int) throws {
            guard bytes <= media, pixels <= self.pixels else {
                throw CartridgeError("Use up to 32 MiB of media and 80 million pixels per catalog.")
            }
            media -= bytes
            self.pixels -= pixels
        }
    }
    private var seen: [String: (stat, Data)] = [:]
    var budget: Budget
    /// A remote preview has only checked blobs and proof that the entry and
    /// log are regular files in that same tree. Never open a local fallback.
    struct Preview {
        var blobs: [String: Data]
        let html: Set<String>
        var extraScreenshots: [(path: String, data: Data)] = []
        var branchCover: Data?
    }
    private let preview: Preview?
    var isPreview: Bool { preview != nil }
    private var validated = Set<String>()

    init(preview: Preview) {
        self.preview = preview
        budget = Budget()
        root = URL(fileURLWithPath: "/", isDirectory: true)
    }

    init(root: URL, budget: Budget = Budget()) throws {
        preview = nil
        self.budget = budget
        guard root.isFileURL, (root.host ?? "").isEmpty, root.user == nil, root.password == nil, root.port == nil,
            root.query == nil, root.fragment == nil,
            root.path.hasPrefix("/"), !root.path.utf8.contains(0)
        else { throw CartridgeError("Choose a local shop folder.") }
        // Foundation uses both spellings for the macOS temporary directories.
        // Expand only these system aliases. Never follow a user-supplied link.
        let path = root.path
        let alias = path == "/tmp" || path.hasPrefix("/tmp/") || path == "/var" || path.hasPrefix("/var/")
        self.root = URL(fileURLWithPath: alias ? "/private" + path : path, isDirectory: true)
        try Self.check(self.root, directory: true)
    }

    static func validate(_ relative: String) throws {
        let forbidden = CharacterSet(charactersIn: "\\:%?#").union(.controlCharacters).union(.newlines)
        guard (1...1024).contains(relative.utf8.count) else {
            throw CartridgeError("Use a nonempty relative path of at most 1024 bytes.")
        }
        let parts = relative.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 64,
            relative.rangeOfCharacter(from: forbidden) == nil,
            !relative.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
            parts.allSatisfy({ part in
                let component = String(part)
                return (1...255).contains(component.utf8.count) && part.first != "." && part.first != "~"
                    && component == component.trimmingCharacters(in: .whitespacesAndNewlines)
            })
        else {
            throw CartridgeError("Use a relative path without hidden folders, traversal or URLs.")
        }
    }

    /// O_NOFOLLOW_ANY checks every component during open. F_GETPATH also
    /// catches case-only mistakes on case-insensitive volumes before shipping.
    private static func check(
        _ url: URL, directory: Bool, inspect: (FileHandle, stat) throws -> Void = { _, _ in }
    ) throws {
        let invalid = CartridgeError(
            "Check the shop path, exact spelling and folder. Use regular files without links.")
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw invalid }
        defer { close(fd) }
        var info = stat()
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
            directory || info.st_nlink == 1,
            fcntl(fd, F_GETPATH, &path) == 0,
            String(bytes: path.prefix(while: { $0 != 0 }), encoding: .utf8) == url.path
        else { throw invalid }
        try inspect(FileHandle(fileDescriptor: fd, closeOnDealloc: false), info)
    }

    /// Name a failed reference only after ruling out URLs and control characters.
    @discardableResult
    func file(
        _ relative: String, directory: Bool = false, inspect: (FileHandle, stat) throws -> Void = { _, _ in }
    ) throws -> URL {
        guard preview == nil else { throw CartridgeError("A preview cannot open local files.") }
        try Self.validate(relative)
        let url = root.appendingPathComponent(relative, isDirectory: directory)
        do { try Self.check(url, directory: directory, inspect: inspect) } catch {
            throw CartridgeError("“\(relative)” — \(error.localizedDescription)")
        }
        return url
    }

    func webAsset(root folder: String, name: String? = nil) throws -> URL {
        if folder == ".", name == nil { return root }
        let path = [folder == "." ? nil : folder, name].compactMap { $0 }.joined(separator: "/")
        guard let preview else { return try file(path, directory: name == nil) }
        try Self.validate(path)
        guard name == nil || preview.html.contains(path) else {
            throw CartridgeError("The runtime entry or developer log is missing from this revision.")
        }
        return root.appendingPathComponent(path, isDirectory: name == nil)
    }

    private static func read(_ handle: FileHandle, size: Int64, limit: Int) throws -> Data {
        guard size > 0, size <= limit, size < Int.max,
            let bytes = try? handle.read(upToCount: Int(size) + 1), bytes.count == size
        else { throw CartridgeError("Use a nonempty, readable shop file up to \(limit) bytes.") }
        return bytes
    }

    func read(_ relative: String, limit: Int) throws -> Data {
        if let preview {
            try Self.validate(relative)
            guard let bytes = preview.blobs[relative], !bytes.isEmpty, bytes.count <= limit else {
                throw CartridgeError("Check the preview file and its size.")
            }
            return bytes
        }
        var data = Data()
        try file(relative) { handle, info in
            data = try Self.read(handle, size: info.st_size, limit: limit)
        }
        return data
    }

    private func media(
        _ relative: String, limit: Int, validate: (Data) throws -> Int
    ) throws -> Data {
        var bytes = Data()
        try file(relative) { handle, info in
            if let (prior, data) = seen[relative] {
                guard prior.st_dev == info.st_dev, prior.st_ino == info.st_ino, prior.st_size == info.st_size,
                    prior.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                    prior.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec
                else { throw CartridgeError("The shop changed during validation. Check it again.") }
                bytes = data
                return
            }
            guard info.st_size <= budget.media else { throw CartridgeError("Use up to 32 MiB of shop media.") }
            let data = try Self.read(handle, size: info.st_size, limit: limit)
            let pixels = try autoreleasepool { try validate(data) }
            try budget.charge(bytes: data.count, pixels: pixels)
            seen[relative] = (info, data)
            bytes = data
        }
        return bytes
    }

    private static func riff(_ data: Data, type: String) -> Bool {
        data.count >= 12 && data.starts(with: "RIFF".utf8) && data[8..<12].elementsEqual(type.utf8)
            && data[4..<8].reversed().reduce(0, { 256 * $0 + Int($1) }) == data.count - 8
    }

    // ImageIO tolerates partial streams and trailers. Check the container
    // boundaries before asking it to decode exactly one frame.
    private static func completeImage(_ data: Data, type: String) -> Bool {
        switch type {
        case "public.png":
            return data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
                && data.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
        case "public.jpeg":
            return data.starts(with: [0xff, 0xd8, 0xff]) && data.suffix(2).elementsEqual([0xff, 0xd9])
        case "org.webmproject.webp": return riff(data, type: "WEBP")
        default: return false
        }
    }

    static func imageType(_ relative: String) throws -> String {
        let types = [
            "png": "public.png", "jpg": "public.jpeg", "jpeg": "public.jpeg", "webp": "org.webmproject.webp",
        ]
        guard let type = types[(relative as NSString).pathExtension.lowercased()] else {
            throw CartridgeError("Use a PNG, JPEG or WebP file for this image.")
        }
        return type
    }

    func image(_ relative: String) throws -> Data {
        let type = try Self.imageType(relative)
        if preview != nil {
            let data = try read(relative, limit: 4 * 1_048_576)
            if !validated.contains(relative) {
                try budget.charge(bytes: data.count, pixels: Self.validateImage(data, expected: type))
                validated.insert(relative)
            }
            return data
        }
        return try media(relative, limit: 4 * 1_048_576) { data in
            try Self.validateImage(data, expected: type)
        }
    }

    func extraScreenshots() throws -> [Data] {
        try (preview?.extraScreenshots ?? []).map { image in
            try Self.validate(image.path)
            let pixels = try Self.validateImage(image.data, expected: Self.imageType(image.path))
            try budget.charge(bytes: image.data.count, pixels: pixels)
            return image.data
        }
    }

    func accountForBranchCover(beside icon: Data?) throws -> Budget {
        let initial = budget
        if let cover = preview?.branchCover, cover != icon {
            try budget.charge(bytes: cover.count, pixels: Self.validateImage(cover))
        }
        return budget.usage(since: initial)
    }

    /// Cartridge covers can also be embedded in the package XML.
    static func validateImage(_ data: Data, expected: String? = nil) throws -> Int {
        let invalid = CartridgeError(
            "Use a still PNG, JPEG or WebP up to 4096 pixels per side and 8,294,400 pixels total.")
        guard data.count <= 4 * 1_048_576,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = CGImageSourceGetType(source) as String?, expected == nil || type == expected,
            Self.completeImage(data, type: type), CGImageSourceGetCount(source) == 1,
            CGImageSourceGetStatus(source) == .statusComplete,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = properties[kCGImagePropertyPixelWidth] as? Int,
            let h = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...4096).contains(w), (1...4096).contains(h), w * h <= 8_294_400,
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            image.width == w, image.height == h, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw invalid }
        return w * h
    }

    // Count actual packets, including variable-bit-rate MP3s. A duration
    // estimate from the file header can understate a long track. Parsing the
    // bounded bytes requires neither a playback session nor a network URL.
    private static func validAudio(_ data: Data, wave: Bool) -> Bool {
        var count = 0
        return withUnsafeMutablePointer(to: &count) { packets in
            let type = wave ? kAudioFileWAVEType : kAudioFileMP3Type
            var parser: AudioFileStreamID?
            let status = AudioFileStreamOpen(
                packets, { _, _, _, _ in },
                { context, _, number, _, _ in
                    context.assumingMemoryBound(to: Int.self).pointee += Int(number)
                }, type, &parser)
            guard status == noErr, let parser else { return false }
            defer { AudioFileStreamClose(parser) }
            let parsed = data.withUnsafeBytes {
                AudioFileStreamParseBytes(parser, UInt32($0.count), $0.baseAddress, [])
            }
            guard parsed == noErr, AudioFileStreamParseBytes(parser, 0, nil, []) == noErr, packets.pointee > 0
            else { return false }
            var container: AudioFileTypeID = 0
            var bytes = UInt32(MemoryLayout.size(ofValue: container))
            guard
                AudioFileStreamGetProperty(parser, kAudioFileStreamProperty_FileFormat, &bytes, &container)
                    == noErr,
                container == type
            else { return false }
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout.size(ofValue: format))
            return AudioFileStreamGetProperty(parser, kAudioFileStreamProperty_DataFormat, &size, &format) == noErr
                && format.mFormatID == (wave ? kAudioFormatLinearPCM : kAudioFormatMPEGLayer3)
                && (1...2).contains(format.mChannelsPerFrame) && (8000...96000).contains(format.mSampleRate)
                && format.mFramesPerPacket > 0
                && Double(packets.pointee) * Double(format.mFramesPerPacket) <= 180 * format.mSampleRate
        }
    }

    func music(_ relative: String) throws -> Data {
        let ext = (relative as NSString).pathExtension.lowercased()
        let invalid = CartridgeError("Use MP3 or PCM WAV music up to 180 seconds, mono or stereo at 8–96 kHz.")
        guard ext == "wav" || ext == "mp3" else { throw invalid }
        return try media(relative, limit: 12 * 1_048_576) { data in
            if ext == "wav" {
                guard data.count >= 44, Self.riff(data, type: "WAVE") else { throw invalid }
            } else {
                guard data.count >= 4, data.starts(with: "ID3".utf8) || (data[0] == 0xff && data[1] & 0xe6 == 0xe2)
                else { throw invalid }
            }
            guard Self.validAudio(data, wave: ext == "wav") else { throw invalid }
            return 0
        }
    }
}
