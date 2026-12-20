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

/// The app only reads github.com. No web views, archive redirects, host
/// preferences, cookies or background credentials participate in checking.
public struct GitHubClient: Sendable {
    let token: String?
    private let read: @Sendable (URLRequest, Int) async throws -> Data

    public init(useGitHubCLI: Bool = false) throws {
        self.init(
            token: try useGitHubCLI ? LocalTool.githubLogin() : nil,
            read: { request, limit in
                try await Self.download(request, limit: limit)
            })
    }

    init(token: String? = nil, read: @escaping @Sendable (URLRequest, Int) async throws -> Data) {
        self.token = token
        self.read = read
    }

    private static func download(_ request: URLRequest, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw CartridgeError("GitHub returned an unexpected response.")
        }
        try Self.checkStatus(http)
        let tooLarge = CartridgeError("The response exceeds the size limit.")
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var body = Data()
        for try await byte in bytes {
            guard body.count < limit else { throw tooLarge }
            body.append(byte)
        }
        try Task.checkCancellation()
        return body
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

    private func request(_ source: GitHubSource, _ path: String = "", raw: Bool = false) async throws -> Data {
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
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        do { return try await read(request, raw ? 8 * 1024 * 1024 : 512 * 1024) } catch is CancellationError {
            throw CancellationError()
        } catch let error as GitHubUnavailable { throw error } catch let error as CartridgeError {
            throw error
        } catch { throw CartridgeError("Unable to contact GitHub. Installed files are still available offline.") }
    }

    func json<T: Decodable>(_ type: T.Type, _ source: GitHubSource, _ path: String = "") async throws -> T {
        let data = try await request(source, path)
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
    }

    func checkedBranch(_ source: GitHubSource, branch: String?) async throws -> Branch {
        let repository = try await json(Repository.self, source)
        let canonical = try GitHubSource("https://github.com/" + repository.fullName)
        guard canonical.matches(source), repository.id > 0, repository.owner.id > 0, !repository.disabled else {
            throw CartridgeError("GitHub returned a different or disabled repository. Check the owner and URL.")
        }
        let name = branch ?? repository.defaultBranch
        guard GitRevision.validBranch(name) else { throw CartridgeError("This branch can’t be tracked safely.") }
        let reference: Reference
        do {
            reference = try await json(Reference.self, canonical, "/git/ref/heads/" + name)
        } catch is GitHubUnavailable {
            throw CartridgeError("Couldn’t read this branch. Check its name and your GitHub access.")
        }
        guard reference.ref == "refs/heads/" + name, reference.object.type == "commit" else {
            throw CartridgeError("GitHub did not return the selected branch.")
        }
        return try Branch(
            repositoryID: repository.id, ownerID: repository.owner.id,
            tip: GitRevision(source: canonical, branch: name, commit: reference.object.sha))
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
