import Foundation
import UniformTypeIdentifiers

/// Static, read-only resource responses. No local web server or open port.
public struct Asset: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let data: Data

    public static func load(_ request: URLRequest, game: Cartridge, log: LogFiles? = nil) throws -> Asset {
        guard let url = request.url, game.owns(url),
            request.httpMethod == "GET" || request.httpMethod == "HEAD",
            let path = url.path(percentEncoded: true).removingPercentEncoding,
            path.hasPrefix("/")
        else { throw URLError(.noPermissionsToReadFile) }
        let relative = path == "/" ? game.entry : String(path.dropFirst())
        if let alias = log?.redirect(relative) {
            return request.httpMethod == "HEAD"
                ? Asset(status: alias.status, headers: alias.headers, data: Data()) : alias
        }
        let file = try log?.file(relative, in: game) ?? LocalFile.resolve(relative, under: game.site)
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let ext = file.pathExtension.lowercased()
        let mime = types[ext] ?? UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        var headers = [
            "Content-Type": mime,
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "*",
            "X-Content-Type-Options": "nosniff",
        ]
        if ext == "html" || ext == "htm" {
            let remote = game.allowHTTPS ? " https: wss:" : ""
            headers["Content-Security-Policy"] =
                "default-src 'self' teleos: data: blob:\(remote) 'unsafe-inline' 'wasm-unsafe-eval'; "
                + "object-src 'none'; frame-src 'none'; base-uri 'self'; form-action 'none'"
        }
        var range = 0..<size
        var status = 200
        if let value = request.value(forHTTPHeaderField: "Range") {
            guard let selected = byteRange(value, size: size) else {
                headers["Content-Range"] = "bytes */\(size)"
                headers["Content-Length"] = "0"
                return Asset(status: 416, headers: headers, data: Data())
            }
            status = 206
            range = selected
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)"
        }
        headers["Content-Length"] = String(range.count)
        if request.httpMethod == "HEAD" || range.isEmpty {
            return Asset(status: status, headers: headers, data: Data())
        }
        // Map large movies instead of copying the entire file for each seek.
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard bytes.count == size else { throw URLError(.cannotDecodeContentData) }
        return Asset(status: status, headers: headers, data: bytes[range])
    }

    static func byteRange(_ header: String, size: Int) -> Range<Int>? {
        guard size > 0, header.hasPrefix("bytes=") else { return nil }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = Int(parts[1]), suffix > 0 else { return nil }
            return max(0, size - suffix)..<size
        }
        guard let start = Int(parts[0]), (0..<size).contains(start) else { return nil }
        if parts[1].isEmpty { return start..<size }
        guard let end = Int(parts[1]), end >= start else { return nil }
        return start..<(min(size - 1, end) + 1)
    }

    private static let types = [
        "js": "text/javascript", "mjs": "text/javascript", "css": "text/css",
        "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8",
        "wasm": "application/wasm", "json": "application/json", "svg": "image/svg+xml",
        "glb": "model/gltf-binary", "gltf": "model/gltf+json", "webp": "image/webp",
        "woff2": "font/woff2", "woff": "font/woff", "vtt": "text/vtt",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "ogg": "audio/ogg",
        "mp4": "video/mp4", "webm": "video/webm",
    ]
}

extension Cartridge {
    public func owns(_ url: URL) -> Bool {
        url.scheme == Self.scheme && url.host == id && url.port == nil && url.user == nil && url.password == nil
    }
}
