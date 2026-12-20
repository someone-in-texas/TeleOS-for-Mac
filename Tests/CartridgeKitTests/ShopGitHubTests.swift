import Foundation
import Testing

@testable import CartridgeKit

struct ShopGitHubTests {
    private let tip = String(repeating: "a", count: 40)
    private let pin = String(repeating: "b", count: 40)
    private let tree = String(repeating: "c", count: 40)
    private let zero = String(repeating: "0", count: 40)
    private let branch = "/git/ref/heads/main"
    private let page = "/releases?per_page=30&page=1"
    private let etag = "W/\"fixture-1\""
    private var compare: String { "/compare/\(tip)...\(pin)?per_page=1" }
    private var commitPath: String { "/git/commits/" + pin }
    private var treePath: String { "/git/trees/\(tree)?recursive=1" }

    private actor Requests {
        var paths = [String]()
        func add(_ path: String) { paths.append(path) }
        func count(_ path: String) -> Int { paths.filter { $0 == path }.count }
    }

    private func repository(
        _ source: GitHubSource, owner: Int = 52, id: Int = 209, branch: String = "main", extras: String = ""
    ) -> String {
        """
        {"id":\(id),"owner":{"id":\(owner)},"full_name":"\(source.slug)",
         "default_branch":"\(branch)","disabled":false\(extras)}
        """
    }

    private func ref(_ name: String, _ sha: String) -> String {
        """
        {"ref":"refs/\(name)","object":{"type":"commit","sha":"\(sha)"}}
        """
    }

    private func comparison(_ status: String = "behind", ancestor: String? = nil) -> String {
        """
        {"status":"\(status)","ahead_by":0,"behind_by":1,"base_commit":{"sha":"\(tip)"},
        "merge_base_commit":{"sha":"\(ancestor ?? pin)"}}
        """
    }

    private func listed(_ name: String) -> String {
        """
        {"tag_name":"\(name)","draft":false,"prerelease":false,"published_at":"2026-01-02T00:00:00Z"}
        """
    }

    private func blob(_ path: String, _ text: String, mode: String = "100644") -> String {
        """
        {"type":"blob","path":"\(path)","mode":"\(mode)","size":\(text.utf8.count),
        "sha":"\(GitHubClient.blobID(Data(text.utf8)))"}
        """
    }

    private func folder(_ path: String) -> String {
        """
        {"type":"tree","path":"\(path)","mode":"040000","sha":"\(tree)"}
        """
    }

    private func index(_ nodes: [String], truncated: Bool = false) -> String {
        """
        {"sha":"\(tree)","truncated":\(truncated),"tree":[\(nodes.joined(separator: ","))]}
        """
    }

    /// No URLSession or saved login. Reject any unexpected request, including
    /// an attempt to fetch an entry, a log or a different package revision.
    private func api(
        _ f: UpdateFixture, _ changes: [String: String] = [:], token: String? = nil,
        validator: String? = nil, responseTag: String? = nil, requests: Requests = Requests()
    ) -> GitHubClient {
        let responses = [
            "": repository(f.source), branch: ref("heads/main", tip), compare: comparison(),
            commitPath: "{\"sha\":\"\(pin)\",\"tree\":{\"sha\":\"\(tree)\"}}",
        ].merging(changes) { _, new in new }
        return GitHubClient(
            http: { request, limit in
                let url = try #require(request.url?.absoluteString)
                let endpoint = "https://api.github.com/repos/" + f.source.slug
                let raw = "https://raw.githubusercontent.com/" + f.source.slug
                let path: String
                if url.hasPrefix(raw + "/") {
                    path = "raw" + url.dropFirst(raw.count)
                    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                    #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == nil)
                    #expect(token == nil)
                } else {
                    #expect(url.hasPrefix(endpoint))
                    #expect(request.value(forHTTPHeaderField: "Authorization") == token.map { "Bearer " + $0 })
                    path = String(url.dropFirst(endpoint.count))
                    if path.hasPrefix("/contents/") {
                        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github.raw+json")
                    }
                }
                #expect(request.value(forHTTPHeaderField: "If-None-Match") == (path == branch ? validator : nil))
                await requests.add(path)
                let value = try #require(responses[path], "Unexpected GitHub path \(path)")
                if value == "304" { return .notModified }
                return .body(Data(value.utf8), etag: path == branch ? responseTag : nil)
            }, token: token)
    }

    @Test func conditionalRefreshRequiresExactAcceptedRevision() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let first = try await api(f, responseTag: etag).shopRevision(source: f.source)
        let stored = try #require(first.etag)
        let unchanged = api(f, [branch: "304"], validator: etag)
        let result = try await unchanged.shopRevision(source: f.source, previous: first.revision, etag: stored)
        #expect(result.revision.revision == first.revision.revision)
        #expect(result.etag == stored)
        let old = try ShopRevision(
            ownerID: 52, repositoryID: 209, revision: GitRevision(source: f.source, branch: "main", commit: pin))
        let advanced = try await api(f).shopRevision(source: f.source, previous: old, etag: stored)
        #expect(advanced.revision.revision.commit == tip)
        #expect(advanced.etag == nil)
        for invalid in [stored, "*", etag + "\r\nAuthorization: injected"] {
            await #expect(throws: CartridgeError.self) {
                try await api(f, [branch: "304"]).shopRevision(source: f.source, etag: invalid)
            }
        }
        let untrusted = try await api(f, responseTag: "\"a\"\r\nX-Header: 1").shopRevision(source: f.source)
        #expect(untrusted.etag == nil)
        let echoed = try await api(f, token: "test-only", responseTag: "\"test-only\"").shopRevision(
            source: f.source)
        #expect(echoed.etag == nil)
    }

    @Test func changedShopOwnerSourceBranchOrHistoryRequiresReview() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try await api(f, [branch: ref("heads/main", pin)], responseTag: etag).shopRevision(
            source: f.source)
        for remote in [
            repository(f.source, owner: 53), repository(f.source, id: 300), repository(f.source, branch: "beta"),
        ] {
            await #expect(throws: CartridgeError.self) {
                try await api(f, ["": remote]).shopRevision(
                    source: f.source, previous: old.revision, etag: old.etag)
            }
        }
        for value in [comparison("diverged"), comparison("ahead"), comparison(ancestor: tree)] {
            await #expect(throws: CartridgeError.self) {
                try await api(f, [compare: value], validator: etag).shopRevision(
                    source: f.source, previous: old.revision, etag: old.etag)
            }
        }
        let other = try GitHubSource("https://github.com/example/other")
        await #expect(throws: CartridgeError.self) {
            try await api(f).shopRevision(source: other, previous: old.revision)
        }
    }

    @Test func releasesRecheckPriorTagAndRequireForwardHistory() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let tags = [page: "[\(listed("v1"))]", "/git/ref/tags/v1": ref("tags/v1", pin)]
        let old = try await api(f, tags, responseTag: etag).shopRevision(source: f.source, policy: .release)
        #expect(old.revision.revision.commit == pin && old.etag == nil)
        var newer = tags
        newer[page] = "[\(listed("v2"))]"
        newer["/git/ref/tags/v2"] = ref("tags/v2", tip)
        let result = try await api(f, newer).shopRevision(
            source: f.source, previous: old.revision, policy: .release)
        #expect(result.revision.tag?.name == "v2" && result.revision.revision.commit == tip)
        for change in [[compare: comparison("diverged")], ["/git/ref/tags/v1": ref("tags/v1", tip)]] {
            let client = api(f, newer.merging(change) { _, value in value })
            await #expect(throws: CartridgeError.self) {
                try await client.shopRevision(source: f.source, previous: old.revision, policy: .release)
            }
        }
        await #expect(throws: CartridgeError.self) {
            try await api(f).shopRevision(source: f.source, previous: old.revision, policy: .commit)
        }
    }

    @Test func pinnedSubdirectoryKeepsArtworkHeadSeparateAndChecksScriptsWithoutReading() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let directory = "Flight + Café"
        let manifest = directory + "/cartridge.xml"
        let game = f.game()
        let raw = "/contents/Flight%20%2B%20Caf%C3%A9/cartridge.xml?ref=" + pin
        let requests = Requests()
        let client = api(
            f,
            [
                treePath: index([
                    folder(directory), blob(manifest, game), folder(directory + "/site"),
                    blob(directory + "/site/index.html", "never fetched"),
                    blob(directory + "/log.html", "never fetched"),
                ]),
                raw: game,
            ], token: "test-only", requests: requests)
        let package = try await client.pinnedPackage(
            source: f.source, commit: pin, kind: .game, subdirectory: directory)
        #expect(package.revision.commit == pin)
        #expect(try await client.shopHead(for: package).commit == tip)
        #expect(
            try await client.shopFile(package.revision, path: manifest, limit: game.utf8.count) == Data(game.utf8))
        try await client.checkShopFile(package.revision, path: directory + "/site/index.html")
        try await client.checkShopFile(package.revision, path: directory + "/log.html")
        #expect(try await client.shopTree(package.revision).count == 5)
        for path in ["", branch, compare, commitPath, treePath, raw] {
            #expect(await requests.count(path) == 1)
        }
        let changed = api(f, ["": repository(f.source, owner: 90)])
        await #expect(throws: CartridgeError.self) { try await changed.shopHead(for: package) }
        #expect(try await api(f).shopHead(for: package).commit == tip)
    }

    @Test func anonymousPublicFilesUseVerifiedBlobBytesAndPrivateFilesStayOnAPI() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        #expect(GitHubClient.blobID(Data("hello\n".utf8)) == "ce013625030ba8dba906f756967f9e9ca394464a")
        let profile = f.controller()
        for (fields, token, isRaw) in [
            (",\"private\":false", nil, true), (",\"private\":true", "test-only", false),
            (",\"private\":false", "test-only", false), ("", nil, false),
            (",\"private\":false,\"visibility\":\"internal\"", nil, false),
        ] {
            let path = isRaw ? "raw/\(pin)/Controller.xml" : "/contents/Controller.xml?ref=" + pin
            let client = api(
                f,
                [
                    "": repository(f.source, extras: fields), treePath: index([blob("Controller.xml", profile)]),
                    path: profile,
                ], token: token)
            let package = try await client.pinnedPackage(source: f.source, commit: pin, kind: .controller)
            #expect(package.info.id == "example.pad")
        }
    }

    @Test func olderReleasePinRequiresMatchingPublishedTag() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let description = f.game("1.0", extra: "<updatePolicy>release</updatePolicy>")
        let replies = [
            treePath: index([blob("cartridge.xml", description)]),
            "/contents/cartridge.xml?ref=" + pin: description,
            page: "[" + (1...9).map { listed("v\($0)") }.joined(separator: ",") + "]",
            "/git/ref/tags/v1": ref("tags/v1", pin),
        ]
        let result = try await api(f, replies).pinnedPackage(source: f.source, commit: pin, kind: .game)
        #expect(result.tag?.commit == pin && result.tag?.name == "v1")
        for bad in [[page: "[]"], ["/git/ref/tags/v1": ref("tags/v1", tip)], [compare: comparison("diverged")]] {
            let client = api(f, replies.merging(bad) { _, value in value })
            await #expect(throws: CartridgeError.self) {
                try await client.pinnedPackage(source: f.source, commit: pin, kind: .game)
            }
        }
    }

    @Test func rejectsUnsafePinsAndPathsBeforeTransport() async throws {
        let source = try GitHubSource("https://github.com/example/demo")
        let client = GitHubClient { _, _ in
            Issue.record("Invalid selections must fail before contacting GitHub")
            throw GitHubUnavailable()
        }
        let revision = try GitRevision(source: source, branch: "main", commit: pin)
        for path in ["", "..", "/x", "~user", "dir/.git", "folder/", "a//b", "a?b", "a:b", "%2f", "a#x", "a\\b"] {
            await #expect(throws: CartridgeError.self) {
                try await client.pinnedPackage(source: source, commit: pin, kind: .game, subdirectory: path)
            }
            await #expect(throws: CartridgeError.self) { try await client.checkShopFile(revision, path: path) }
        }
        for sha in [zero, "main", pin.uppercased(), pin + "1"] {
            await #expect(throws: CartridgeError.self) {
                try await client.pinnedPackage(source: source, commit: sha, kind: .controller)
            }
        }
        await #expect(throws: CartridgeError.self) {
            try await client.pinnedPackage(source: source, commit: pin, kind: .system)
        }
    }

    @Test func rejectsMalformedTreesLinksAndCaseAliases() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let revision = try GitRevision(source: f.source, branch: "main", commit: pin)
        let file = blob("assets/icon.png", "abc")
        let directory = folder("assets")
        for data in [
            index([directory, file], truncated: true), index([file]), index([directory, file, file]),
            index([directory, blob("assets/Icon.png", "abc")]),
            index([directory, file, blob("assets/ICON.PNG", "abc")]),
            index([blob("assets", "link", mode: "120000"), file]),
            index([directory, blob("assets/icon.png", "link", mode: "120000")]),
            index([directory, file]).replacingOccurrences(of: tree, with: tip),
        ] {
            let client = api(f, [treePath: data])
            await #expect(throws: CartridgeError.self) {
                try await client.checkShopFile(revision, path: "assets/icon.png")
            }
        }
    }

    @Test func concurrentChecksReuseTreeAndRejectSizeOrBlobMismatches() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let revision = try GitRevision(source: f.source, branch: "main", commit: pin)
        let files = index([blob("one", "abc"), blob("two", "123")])
        let requests = Requests()
        let client = api(f, [treePath: files], requests: requests)
        async let first: Void = client.checkShopFile(revision, path: "one")
        async let second: Void = client.checkShopFile(revision, path: "two")
        _ = try await (first, second)
        #expect(await requests.count(treePath) == 1)
        await #expect(throws: CartridgeError.self) {
            try await client.shopFile(revision, path: "one", limit: 2)
        }
        for wrong in ["abcd", "abd", "ab"] {
            let altered = api(f, [treePath: files, "/contents/one?ref=" + pin: wrong])
            await #expect(throws: CartridgeError.self) {
                try await altered.shopFile(revision, path: "one", limit: 6)
            }
        }
    }

    @Test func reusesDeveloperManifestOnlyAfterVerifyingItsGitObject() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let manifest = f.game()
        let path = "/contents/cartridge.xml?ref=" + pin
        let requests = Requests()
        let files = [path: manifest, branch: ref("heads/main", pin)]
        let client = api(
            f, files.merging([treePath: index([blob("cartridge.xml", manifest)])]) { _, value in value },
            requests: requests)
        let selected = try await client.newPackage(source: f.source, kind: .game)
        #expect(try await client.shopHead(for: selected) == selected.revision)
        let verified = try await client.shopFile(
            selected.revision, path: "cartridge.xml", limit: manifest.utf8.count)
        #expect(verified == Data(manifest.utf8))
        for route in [path, "", branch, commitPath, treePath] {
            #expect(await requests.count(route) == 1)
        }
        let altered = api(
            f, files.merging([treePath: index([blob("cartridge.xml", f.game("1.1"))])]) { _, value in value })
        let changed = try await altered.newPackage(source: f.source, kind: .game)
        await #expect(throws: CartridgeError.self) {
            try await altered.shopFile(changed.revision, path: "cartridge.xml", limit: manifest.utf8.count)
        }
    }

    @Test func cancellingOnePreviewDoesNotStrandAnother() async throws {
        let source = try GitHubSource("https://github.com/example/fixture")
        let revision = try GitRevision(source: source, branch: "main", commit: pin)
        let started = AsyncStream.makeStream(of: Void.self)
        let wait = AsyncStream.makeStream(of: Void.self)
        let client = GitHubClient { request, _ in
            if request.url?.path.hasSuffix(commitPath) == true {
                started.continuation.yield()
                for await _ in wait.stream { break }
                try Task.checkCancellation()
                return Data("{\"sha\":\"\(pin)\",\"tree\":{\"sha\":\"\(tree)\"}}".utf8)
            }
            return Data(index([blob("one", "1"), blob("two", "2")]).utf8)
        }
        let offscreen = Task { try await client.checkShopFile(revision, path: "one") }
        for await _ in started.stream { break }
        let visible = Task { try await client.checkShopFile(revision, path: "two") }
        await Task.yield()
        offscreen.cancel()
        wait.continuation.finish()
        await #expect(throws: CancellationError.self) { try await offscreen.value }
        try await visible.value
        started.continuation.finish()
    }
}
