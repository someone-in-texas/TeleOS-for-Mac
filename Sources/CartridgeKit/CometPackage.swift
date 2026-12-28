import Foundation

/// A single immutable starter package, independent of the Gallery and of
/// the console's own update train. The package contains only runtime files.
public struct CometRelease: Decodable, Equatable, Sendable {
    public static let id = "teleos.comet-run"
    public static let source = try! GitHubSource("https://github.com/someone-in-texas/Comet-Run-for-TeleOS")
    public static let bundled = CometRelease(
        version: "5.0.0", minimumTeleOSVersion: "0.0.0",
        commit: "9599a1be98695ce49ab1794d09375ae8f342e2c8", bytes: 22_261_760,
        sha256: "a75493fe2b3848d2a40560f12c16c973c0da8e001c7f35bd5a8e3f943d1b5453")

    public let version: String
    let minimumTeleOSVersion: String
    let commit: String
    let bytes: Int
    let sha256: String

    static let invalid = CartridgeError("Check the Comet Run package and its reviewed source.")

    private struct Index: Decodable {
        let format: Int
        let id: String
        let releases: [CometRelease]
    }

    static func newest(_ data: Data, host: String) throws -> Self? {
        let index = try JSONDecoder().decode(Index.self, from: data)
        guard index.format == 1, index.id == id, (1...128).contains(index.releases.count)
        else { throw invalid }
        var versions = Set<String>()
        var best: Self?
        var previous = try PackageVersion(bundled.version)
        let console = try PackageVersion(host)
        for release in index.releases {
            let number = try PackageVersion(release.version)
            let minimum = try PackageVersion(release.minimumTeleOSVersion)
            guard !number.isPrerelease, number.normalized == release.version,
                !minimum.isPrerelease, minimum.normalized == release.minimumTeleOSVersion,
                release.commit.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil,
                release.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
                (10240...64 * 1024 * 1024).contains(release.bytes),
                versions.insert(number.normalized).inserted
            else { throw invalid }
            if minimum <= console && number > previous {
                best = release
                previous = number
            }
        }
        return best
    }

    /// The source, owner, branch, path and release host are host policy.
    /// Neither shop data nor the index can provide a URL or a credential.
    static func latest(
        host: String, client: GitHubClient,
        asset: @Sendable (URL, Int) async throws -> Data
    ) async throws -> CometPackage? {
        guard client.token == nil else { throw invalid }
        let publicClient = client.requiringPublicSources()
        let origin = try await publicClient.checkedBranch(source, branch: nil)
        guard origin.isPublic, origin.ownerID == 225_304_264, origin.repositoryID == 1_514_345_102,
            origin.tip.branch == "main" else { throw invalid }
        let data = try await publicClient.publicFile(origin.tip, escaped: "installer.json", limit: 65536)
        guard let release = try newest(data, host: host) else { return nil }
        guard let url = URL(string: source.url + "/releases/download/v" + release.version + "/CometRun.tar")
        else { throw invalid }
        return try await CometPackage(asset(url, release.bytes), release: release)
    }
}

/// Never follow API redirects. Only the fixed, anonymous release download
/// may cross to GitHub's dedicated asset host.
private final class CometAsset: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard response.url?.host == "github.com", let url = request.url,
            url.host == "release-assets.githubusercontent.com", url.scheme == "https",
            url.port == nil, url.user == nil, url.password == nil
        else { completionHandler(nil); return }
        completionHandler(URLRequest(url: url))
    }

    static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url, delegate: CometAsset())
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit
        else { throw CometRelease.invalid }
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in bytes {
            guard data.count < limit else { throw CometRelease.invalid }
            data.append(byte)
        }
        return data
    }
}

public struct CometPackage: Sendable {
    public let release: CometRelease
    let files: [String: Data]

    public init(resources: URL) throws {
        let url = try LocalFile.resolve("CometRun.tar", under: resources)
        try self.init(LocalFile.read(url, limit: CometRelease.bundled.bytes), release: .bundled)
    }

    public static func latest(host: String) async -> Self? {
        try? await CometRelease.latest(host: host, client: .starter, asset: { url, size in
            try await CometAsset.fetch(url, limit: size)
        })
    }

    init(_ data: Data, release: CometRelease) throws {
        let invalid = CometRelease.invalid
        guard data.count == release.bytes, ReleaseInfo.hash(data) == release.sha256 else { throw invalid }
        let files = try Self.unpack(data)
        guard let xml = files["cartridge.xml"], let cover = files["cover.jpg"],
            ReleaseInfo.hash(cover) == "de0443931e9126b073e0ad1c100bcb62114eddf5a0e357aca64af40a43f17d3e"
        else { throw invalid }
        let info = try ReleaseInfo(kind: .game, data: xml)
        guard info.id == CometRelease.id, info.version == release.version, !info.allowsHTTPS,
            info.repository?.matches(CometRelease.source) == true, info.updatePolicy == .version,
            (info.minimumTeleOSVersion ?? "0.0.0") == release.minimumTeleOSVersion
        else { throw invalid }
        self.release = release
        self.files = files
    }

    // Read only the canonical, sorted regular-file subset written by the
    // game packager. Never delegate links, modes or paths to a tar process.
    static func unpack(_ data: Data) throws -> [String: Data] {
        let invalid = CometRelease.invalid
        guard data.count % 10240 == 0 && data.count <= 64 * 1024 * 1024 else { throw invalid }
        let roots: Set<String> = ["cartridge.xml", "cover.jpg", "LICENSE", "NOTICE"]
        let types: Set<String> = ["html", "js", "css", "webp", "jpg", "json", "mp3"]
        var paths = [String: Data]()
        var start = 0, previous = ""
        while start + 512 <= data.count && data[start] != 0 {
            let header = data[start..<(start + 512)]
            func text(_ lower: Int, _ upper: Int) -> String {
                String(decoding: header[(start + lower)..<(start + upper)].prefix { $0 != 0 }, as: UTF8.self)
            }
            let name = text(0, 100)
            let ext = (name as NSString).pathExtension
            let runtime = name.range(of: #"^site/([a-z][a-z0-9-]*/)*[a-z][a-z0-9-]*\.[a-z0-9]+$"#,
                                     options: .regularExpression) != nil && types.contains(ext)
            let sum = header.prefix(148).reduce(8 * 32) { $0 + Int($1) }
                + header.dropFirst(156).reduce(0) { $0 + Int($1) }
            guard name > previous, name.utf8.count < 100, name.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }),
                roots.contains(name) || runtime, paths.count < 512,
                text(100, 108) == "0000644", text(156, 157) == "0",
                header[(start + 157)..<(start + 257)].allSatisfy({ $0 == 0 }),
                text(257, 263) == "ustar", header.suffix(167).allSatisfy({ $0 == 0 }),
                Int(text(148, 156), radix: 8) == sum,
                let length = Int(text(124, 136), radix: 8), length > 0, length <= data.count - start - 512
            else { throw invalid }
            previous = name
            start += 512
            paths[name] = data.subdata(in: start..<(start + length))
            start += ((length + 511) / 512) * 512
        }
        guard roots.union(["site/index.html", "site/validators/pilot-v1.json"]).isSubset(of: paths.keys),
            start + 1024 <= data.count, data[start...].allSatisfy({ $0 == 0 }) else { throw invalid }
        return paths
    }

    @discardableResult
    func write(to folder: URL) throws -> Cartridge {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for (path, contents) in files {
            let file = folder.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, options: .withoutOverwriting)
        }
        let game = try Cartridge(at: folder.appendingPathComponent("cartridge.xml"))
        guard game.site.path == folder.appendingPathComponent("site").path, game.entry == "index.html",
            game.id == CometRelease.id, game.managed, game.portableSaves?.slots == 6,
            game.portableSaves?.model == "independent" else { throw CometRelease.invalid }
        return game
    }
}
