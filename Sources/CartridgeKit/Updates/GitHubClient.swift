import Foundation

public struct GitHubUnavailable: LocalizedError, Sendable {
    public var errorDescription: String? {
        "This repository is private or unavailable. You can keep using a local copy."
    }
    public init() {}
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// API credentials stay on api.github.com. Only anonymous, verified public
/// files may use the raw host. No redirects, cookies or credential storage.
public struct GitHubClient: Sendable {
    let token: String?
    let shopTrees = ShopTreeCache()
    private var publicOnly = false

    public func requiringPublicSources() -> Self {
        var client = self
        client.publicOnly = true
        return client
    }

    func scoped(to pin: ShopPin) -> Self {
        pin.shopKey == GameGallery.seed.sourceKey ? requiringPublicSources() : self
    }

    enum Response: Sendable {
        case body(Data, etag: String? = nil)
        case notModified
    }
    private let send: @Sendable (URLRequest, Int) async throws -> Response

    public init(useGitHubCLI: Bool = false) throws {
        token = try useGitHubCLI ? LocalTool.githubLogin() : nil
        send = { try await Self.download($0, limit: $1) }
    }

    #if DEBUG
    /// The isolated console harness can exercise real validation with
    /// in-memory responses. This initializer is absent from release builds.
    package static func simulatedBlobID(_ data: Data) -> String { blobID(data) }
    package init(simulated read: @escaping @Sendable (URLRequest) async throws -> Data) {
        self.init(read: { request, _ in try await read(request) })
    }
    #endif

    init(token: String? = nil, read: @escaping @Sendable (URLRequest, Int) async throws -> Data) {
        self.init(http: { .body(try await read($0, $1)) }, token: token)
    }

    init(http: @escaping @Sendable (URLRequest, Int) async throws -> Response, token: String?) {
        self.token = token
        send = http
    }

    /// First-run setup can fall back to a verified resource while offline.
    /// Do not hold up the player's first launch for a full update timeout.
    static var starter: Self {
        Self(http: { try await Self.download($0, limit: $1, requestTimeout: 4, resourceTimeout: 6) }, token: nil)
    }

    private static func download(
        _ request: URLRequest, limit: Int, requestTimeout: TimeInterval = 20, resourceTimeout: TimeInterval = 60
    ) async throws -> Response {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw CartridgeError("GitHub returned an unexpected response.")
        }
        let etag = http.value(forHTTPHeaderField: "ETag")
        if http.statusCode == 304 {
            guard let sent = request.value(forHTTPHeaderField: "If-None-Match"), etag == nil || etag == sent
            else { throw CartridgeError("GitHub returned an unexpected cache response. Check again.") }
            return .notModified
        }
        try Self.checkStatus(http)
        let tooLarge = CartridgeError("The response exceeds the size limit.")
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var body = Data()
        if response.expectedContentLength > 0 { body.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard body.count < limit else { throw tooLarge }
            body.append(byte)
        }
        try Task.checkCancellation()
        return .body(body, etag: etag)
    }

    static func checkStatus(_ http: HTTPURLResponse) throws {
        switch http.statusCode {
        case 200: break
        case 300..<400:
            throw CartridgeError("GitHub redirected this repository. Review its current address and add it again.")
        case 401: throw CartridgeError("Sign in with gh auth login for github.com and try again.")
        case 403
        where http.value(forHTTPHeaderField: "X-RateLimit-Remaining") != "0"
            && http.value(forHTTPHeaderField: "Retry-After") == nil:
            throw GitHubUnavailable()
        case 403, 429: throw CartridgeError("GitHub’s request limit was reached. Check again later.")
        case 404: throw GitHubUnavailable()
        default: throw CartridgeError("GitHub returned HTTP \(http.statusCode). Try again later.")
        }
    }

    private func response(
        _ source: GitHubSource, _ path: String, raw: Bool = false, limit: Int = 512 * 1024,
        validator: String? = nil
    ) async throws -> Response {
        try Task.checkCancellation()
        guard let url = URL(string: "https://api.github.com/repos/" + source.slug + path),
            url.scheme == "https", url.host == "api.github.com", url.port == nil, url.user == nil
        else {
            throw CartridgeError("Only GitHub.com is supported.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("TeleOS-for-Mac", forHTTPHeaderField: "User-Agent")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(
            raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        if raw { request.setValue("identity", forHTTPHeaderField: "Accept-Encoding") }
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let validator { request.setValue(validator, forHTTPHeaderField: "If-None-Match") }
        return try await perform(request, limit: limit)
    }

    private func perform(_ request: URLRequest, limit: Int) async throws -> Response {
        try Task.checkCancellation()
        do {
            let result = try await send(request, limit)
            try Task.checkCancellation()
            if case .body(let data, _) = result, data.count > limit {
                throw CartridgeError("The response exceeds the size limit.")
            }
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch URLError.cancelled {
            throw CancellationError()
        } catch let error as GitHubUnavailable { throw error } catch let error as CartridgeError {
            throw error
        } catch { throw CartridgeError("Unable to contact GitHub. Installed files are still available offline.") }
    }

    /// Build a new anonymous request without copying any API headers.
    func publicFile(_ revision: GitRevision, escaped: String, limit: Int) async throws -> Data {
        let address = "https://raw.githubusercontent.com/\(revision.source.slug)/\(revision.commit)/\(escaped)"
        guard token == nil, let url = URL(string: address), url.host == "raw.githubusercontent.com",
            url.scheme == "https", url.port == nil, url.user == nil, url.query == nil, url.fragment == nil
        else { throw CartridgeError("Only anonymous public GitHub files are supported here.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("TeleOS-for-Mac", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        guard case .body(let data, _) = try await perform(request, limit: limit)
        else { throw CartridgeError("GitHub returned an unexpected cache response. Check again.") }
        return data
    }

    func request(_ source: GitHubSource, _ path: String, raw: Bool = false, limit: Int? = nil) async throws -> Data
    {
        let maxBytes = limit ?? (raw ? 8 * 1024 * 1024 : 512 * 1024)
        guard case .body(let data, _) = try await response(source, path, raw: raw, limit: maxBytes)
        else { throw CartridgeError("GitHub returned an unexpected cache response. Check again.") }
        return data
    }

    func json<T: Decodable>(
        _ type: T.Type, _ source: GitHubSource, _ path: String = "", limit: Int = 512 * 1024
    ) async throws -> T {
        try decode(type, from: await request(source, path, limit: limit))
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw CartridgeError("GitHub returned incomplete repository data. Check again later.")
        }
    }

    private struct Repository: Decodable {
        struct Owner: Decodable { let id: Int64 }
        let id: Int64
        let owner: Owner
        let fullName: String
        let defaultBranch: String
        let disabled: Bool
        let `private`: Bool?
        let visibility: String?
    }
    struct Reference: Decodable {
        struct Object: Decodable {
            let type: String
            let sha: String
        }
        let ref: String
        let object: Object
    }

    struct Branch {
        let repositoryID: Int64
        let ownerID: Int64
        let tip: GitRevision
        let etag: String?
        let isPublic: Bool

        init(repositoryID: Int64, ownerID: Int64, tip: GitRevision, etag: String? = nil, isPublic: Bool = false) {
            self.repositoryID = repositoryID
            self.ownerID = ownerID
            self.tip = tip
            self.etag = etag
            self.isPublic = isPublic
        }
    }

    func checkedBranch(
        _ source: GitHubSource, branch: String?, previous: ShopRevision? = nil, etag: String? = nil
    ) async throws -> Branch {
        let changed = CartridgeError(
            "The shop owner, repository or default branch changed. Review the source again.")
        if let previous, !previous.revision.source.matches(source) { throw changed }
        let repository = try await json(Repository.self, source)
        let canonical = try GitHubSource("https://github.com/" + repository.fullName)
        guard canonical.matches(source), repository.id > 0, repository.owner.id > 0, !repository.disabled else {
            throw CartridgeError("GitHub returned a different or disabled repository. Check the owner and URL.")
        }
        let isPublic = repository.private == false && (repository.visibility ?? "public") == "public"
        if publicOnly && !isPublic {
            throw CartridgeError("This listing is no longer publicly available.")
        }
        let name = branch ?? repository.defaultBranch
        guard GitRevision.validBranch(name) else { throw CartridgeError("This branch can’t be tracked safely.") }
        if let previous {
            guard previous.repositoryID == repository.id, previous.ownerID == repository.owner.id,
                previous.revision.branch == name
            else { throw changed }
        }
        let validator = previous?.validator(etag)
        let result: Response
        do {
            result = try await response(canonical, "/git/ref/heads/" + name, validator: validator)
        } catch is GitHubUnavailable {
            throw CartridgeError("Couldn’t read this branch. Check its name and your GitHub access.")
        }
        let commit: String
        let currentETag: String?
        switch result {
        case .notModified:
            guard let previous, validator != nil else {
                throw CartridgeError("GitHub returned an unexpected cache response. Check again.")
            }
            commit = previous.revision.commit
            currentETag = validator
        case .body(let bytes, let received):
            let reference = try decode(Reference.self, from: bytes)
            guard reference.ref == "refs/heads/" + name, reference.object.type == "commit",
                reference.object.sha.contains(where: { $0 != "0" })
            else { throw CartridgeError("GitHub did not return the selected branch.") }
            commit = reference.object.sha
            currentETag = received.flatMap { value in
                guard value.utf8.count <= 256 else { return nil }
                if let token, value.contains(token) { return nil }
                return value
            }
        }
        return try Branch(
            repositoryID: repository.id, ownerID: repository.owner.id,
            tip: GitRevision(source: canonical, branch: name, commit: commit), etag: currentETag,
            isPublic: isPublic)
    }

    func inspect(_ branch: Branch, kind: PackageKind, tag: PublishedTag? = nil) async throws -> GitHubRelease {
        let revision = try GitRevision(
            source: branch.tip.source, branch: branch.tip.branch, commit: tag?.commit ?? branch.tip.commit)
        let payload: Data
        do {
            payload = try await request(
                revision.source, "/contents/" + kind.manifest + "?ref=" + revision.commit, raw: true)
        } catch is GitHubUnavailable {
            throw CartridgeError(
                "Couldn’t read " + kind.manifest
                    + " at the root of this repository. Check the file name and your GitHub access.")
        }
        let info = try ReleaseInfo(kind: kind, data: payload)
        if let tag, !tag.matches(version: info.version) {
            throw CartridgeError("The version in \(kind.manifest) must match the published tag \(tag.name).")
        }
        if kind != .system {
            // A shop preview verifies this copy against the Git tree before use.
            await shopTrees.remember(branch, for: revision)
            await shopTrees.remember(payload, for: revision, path: kind.manifest)
        }
        return GitHubRelease(
            repositoryID: branch.repositoryID, ownerID: branch.ownerID,
            revision: revision, info: info, tag: tag)
    }

    public func release(source: GitHubSource, branch: String? = nil, kind: PackageKind) async throws
        -> GitHubRelease
    {
        try await inspect(checkedBranch(source, branch: branch), kind: kind)
    }
}
