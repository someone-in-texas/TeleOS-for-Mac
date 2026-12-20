import Foundation
import Testing

@testable import CartridgeKit

struct PublishedReleaseTests {
    private let tip = String(repeating: "a", count: 40)
    private let tagged = String(repeating: "b", count: 40)
    private let outer = String(repeating: "c", count: 40)
    private let inner = String(repeating: "d", count: 40)
    private let page = "/releases?per_page=30&page=1"
    private let ref = "/git/ref/tags/v1.10"
    private var compare: String { "/compare/\(tip)...\(tagged)?per_page=1" }
    private var game: String { "/contents/cartridge.xml?ref=" + tagged }

    private func listing(_ name: String, draft: Bool = false, prerelease: Bool = false) -> String {
        """
        {"tag_name":"\(name)","draft":\(draft),"prerelease":\(prerelease),
        "target_commitish":"other","published_at":"2026-01-15T09:30:00Z"}
        """
    }

    private func reference(_ name: String, _ sha: String, type: String = "commit") -> String {
        """
        {"ref":"refs/\(name)","object":{"type":"\(type)","sha":"\(sha)","url":"https://example.invalid/"}}
        """
    }

    private func annotation(_ name: String, _ sha: String, _ target: String, type: String = "commit") -> String {
        """
        {"tag":"\(name)","sha":"\(sha)","object":{"type":"\(type)","sha":"\(target)"}}
        """
    }

    private func comparison(_ status: String = "behind", base: String? = nil, ancestor: String? = nil) -> String {
        """
        {"status":"\(status)","behind_by":2,"ahead_by":0,"base_commit":{"sha":"\(base ?? tip)"},
        "merge_base_commit":{"sha":"\(ancestor ?? tagged)"}}
        """
    }

    /// The fake transport accepts exact paths, including immutable SHAs and
    /// query parameters, and fails the test if any fallback request occurs.
    private func api(_ f: UpdateFixture, branch: String = "main", _ changes: [String: String] = [:])
        -> GitHubClient
    {
        let responses = [
            "": """
            {"id":209,"owner":{"id":52},"full_name":"\(f.source.slug)","default_branch":"main","disabled":false}
            """,
            "/git/ref/heads/" + branch: reference("heads/" + branch, tip),
            page: "[\(listing("v1.10"))]",
            ref: reference("tags/v1.10", tagged),
            compare: comparison(),
            game: f.game("1.10.0"),
        ].merging(changes) { _, changed in changed }
        return GitHubClient(token: "test-only") { request, limit in
            let url = try #require(request.url?.absoluteString)
            let prefix = "https://api.github.com/repos/" + f.source.slug
            #expect(url.hasPrefix(prefix))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
            let path = String(url.dropFirst(prefix.count))
            let raw = path.hasPrefix("/contents/")
            #expect(
                request.value(forHTTPHeaderField: "Accept")
                    == (raw ? "application/vnd.github.raw+json" : "application/vnd.github+json"))
            #expect(limit == (raw ? 8 * 1024 * 1024 : 512 * 1024))
            let text = try #require(responses[path], "Unexpected GitHub lookup at \(path)")
            if text.isEmpty { throw GitHubUnavailable() }
            return Data(text.utf8)
        }
    }

    @Test func validatesStoredTagAndMatchesTheSameBuild() throws {
        let tag = try PublishedTag(name: "v1.10+mac.2", commit: tagged)
        #expect(tag.matches(version: "1.10.0+mac.2"))
        for value in [nil, "", "1.10", "1.10-rc.1+mac.2", "v1.10+mac.2", "1.10+mac.3"] {
            #expect(!tag.matches(version: value))
        }
        let encoded = try JSONEncoder().encode(tag)
        #expect(try JSONDecoder().decode(PublishedTag.self, from: encoded) == tag)
        for name in ["", "V1.0", "v1.00", "../main", "1?x", "1%2fmain", "v1-rc", "v1.1\n", "tags/v1"] {
            let data = try JSONEncoder().encode(["name": name, "commit": tagged])
            #expect(throws: CartridgeError.self) { try JSONDecoder().decode(PublishedTag.self, from: data) }
        }
        let invalid = try JSONEncoder().encode(["name": "1", "commit": "HEAD"])
        #expect(throws: CartridgeError.self) { try JSONDecoder().decode(PublishedTag.self, from: invalid) }
    }

    @Test func choosesHighestStableAndResolvesNestedAnnotationsOnTrackedBranch() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let listings = [
            listing("1.9"), listing("v1.10"), listing("v2.0-rc.1"), listing("2.0", prerelease: true),
            listing("v5", draft: true), listing("beta"), listing("../other"),
            listing("9").replacingOccurrences(of: "\"2026-01-15T09:30:00Z\"", with: "null"),
        ]
        let client = api(
            f, branch: "stable/mac",
            [
                page: "[" + listings.joined(separator: ",") + "]",
                ref: reference("tags/v1.10", outer, type: "tag"),
                "/git/tags/" + outer: annotation("v1.10", outer, inner, type: "tag"),
                "/git/tags/" + inner: annotation("inner-name", inner, tagged),
            ])
        let result = try await client.publishedRelease(source: f.source, branch: "stable/mac", kind: .game)
        #expect(result.repositoryID == 209 && result.ownerID == 52)
        #expect(result.info.id == "example.demo" && result.info.version == "1.10.0")
        #expect(result.revision.branch == "stable/mac" && result.revision.commit == tagged)
        #expect(try result.tag == PublishedTag(name: "v1.10", commit: tagged))
        let direct = try await api(f).publishedRelease(source: f.source, kind: .game)
        #expect(direct.tag == result.tag)
    }

    @Test func skipsOtherBranchesAndFindsControllerReleaseOnNextPage() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let drafts = Array(repeating: listing("v9", draft: true), count: 29)
        let client = api(
            f,
            [
                page: "[" + (drafts + [listing("v1.10")]).joined(separator: ",") + "]",
                "/releases?per_page=30&page=2": "[\(listing("1"))]",
                compare: comparison("diverged", ancestor: inner),
                "/git/ref/tags/1": reference("tags/1", tip),
                "/contents/Controller.xml?ref=" + tip: f.controller("1.0"),
            ])
        let result = try await client.publishedRelease(source: f.source, kind: .controller)
        #expect(result.info.id == "example.pad")
        #expect(try result.tag == PublishedTag(name: "1", commit: tip))
    }

    @Test func rechecksApprovedTagEvenWhenSuperseded() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let approved = try PublishedTag(name: "v1", commit: outer)
        let oldRef = "/git/ref/tags/v1"
        let ok = api(f, [oldRef: reference("tags/v1", outer)])
        let update = try await ok.publishedRelease(source: f.source, kind: .game, approved: approved)
        #expect(update.tag?.commit == tagged)
        for (value, expected) in [(reference("tags/v1", tip), "moved"), ("", "removed")] {
            let client = api(f, [oldRef: value])
            let error = await #expect(throws: CartridgeError.self) {
                try await client.publishedRelease(source: f.source, kind: .game, approved: approved)
            }
            #expect(error?.localizedDescription.contains(expected) == true)
        }
        let changed = api(
            f, [ref: reference("tags/v1.10", tip), "/contents/cartridge.xml?ref=" + tip: f.game("1.10")])
        let replacement = try await changed.publishedRelease(source: f.source, kind: .game)
        #expect(throws: CartridgeError.self) { try replacement.verify(update) }
    }

    @Test func advancingBranchPreservesReviewedCommitAndRequiresPublishedRelease() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let reviewed = try await api(f).publishedRelease(source: f.source, kind: .game)
        let advanced = api(
            f,
            [
                "/git/ref/heads/main": reference("heads/main", inner),
                "/compare/\(inner)...\(tagged)?per_page=1": comparison(base: inner),
            ])
        let current = try await advanced.publishedRelease(source: f.source, kind: .game, approved: reviewed.tag)
        try current.verify(reviewed)
        let withdrawn = api(f, [page: "[]"])
        await #expect(throws: CartridgeError.self) {
            try await withdrawn.publishedRelease(source: f.source, kind: .game, approved: reviewed.tag)
        }
    }

    @Test func rejectsMissingOrInconsistentReferencesAndManifests() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let indirect = reference("tags/v1.10", outer, type: "tag")
        let tag = "/git/tags/" + outer
        let cases = [
            [page: "[]"], [page: "[{}]"], [page: "[\(listing("3-beta"))]"],
            [ref: ""], [ref: reference("tags/2", tagged)], [ref: reference("tags/v1.10", "HEAD")],
            [ref: reference("tags/v1.10", tagged, type: "tree")],
            [ref: reference("tags/v1.10", "../other", type: "tag")],
            [ref: indirect, tag: annotation("v1.10", inner, tagged)],
            [ref: indirect, tag: annotation("other", outer, tagged)],
            [ref: indirect, tag: annotation("v1.10", outer, outer, type: "tag")],
            [compare: comparison("ahead")], [compare: comparison(base: outer)],
            [compare: comparison(ancestor: inner)],
            [game: ""], [game: f.game("1.9")], [game: f.game("1.10-rc.1")], [game: f.game("Summer Edition")],
        ]
        for changes in cases {
            let client = api(f, changes)
            await #expect(throws: CartridgeError.self) {
                try await client.publishedRelease(source: f.source, kind: .game)
            }
        }
    }

    @Test func boundedListingsWithNoStableRelease() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let batch = "[" + Array(repeating: listing("draft", draft: true), count: 30).joined(separator: ",") + "]"
        let pages = Dictionary(
            uniqueKeysWithValues: (1...4).map { ("/releases?per_page=30&page=" + String($0), batch) })
        let client = api(f, pages)
        let error = await #expect(throws: CartridgeError.self) {
            try await client.publishedRelease(source: f.source, kind: .game)
        }
        #expect(error?.localizedDescription.contains("stable release") == true)
    }

    @Test func boundsCandidateLookupsAndAnnotationDepth() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var branches = [
            page: "[" + (1...7).map { listing("v\($0)") }.joined(separator: ",") + "]",
            compare: comparison("diverged", ancestor: inner),
        ]
        for i in 2...7 { branches["/git/ref/tags/v\(i)"] = reference("tags/v\(i)", tagged) }
        let differentBranch = api(f, branches)
        await #expect(throws: CartridgeError.self) {
            try await differentBranch.publishedRelease(source: f.source, kind: .game)
        }

        let ids = (1...5).map { String(repeating: String($0), count: 40) }
        var chain = [ref: reference("tags/v1.10", ids[0], type: "tag")]
        for (id, target) in zip(ids, ids.dropFirst()) {
            chain["/git/tags/" + id] = annotation("v1.10", id, target, type: "tag")
        }
        let tooDeep = api(f, chain)
        await #expect(throws: CartridgeError.self) {
            try await tooDeep.publishedRelease(source: f.source, kind: .game)
        }
    }

    @Test func privateOfflineCancelledRateLimitedAndSystemChecks() async throws {
        let source = try GitHubSource("https://github.com/example/game")
        let restricted = GitHubClient { _, _ in throw GitHubUnavailable() }
        await #expect(throws: GitHubUnavailable.self) {
            try await restricted.publishedRelease(source: source, kind: .game)
        }
        await #expect(throws: CartridgeError.self) {
            try await restricted.publishedRelease(source: source, kind: .system)
        }
        let cancelled = GitHubClient { _, _ in throw CancellationError() }
        await #expect(throws: CancellationError.self) {
            try await cancelled.publishedRelease(source: source, kind: .game)
        }
        let offline = GitHubClient { _, _ in throw URLError(.notConnectedToInternet) }
        let error = await #expect(throws: CartridgeError.self) {
            try await offline.publishedRelease(source: source, kind: .game)
        }
        #expect(error?.localizedDescription.contains("offline") == true)
        for (status, headers) in [(403, ["X-RateLimit-Remaining": "0"]), (403, ["Retry-After": "60"]), (429, [:])] {
            let limited = GitHubClient { request, _ in
                let url = try #require(request.url)
                let http = try #require(
                    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
                try GitHubClient.checkStatus(http)
                return Data()
            }
            let reason = await #expect(throws: CartridgeError.self) {
                try await limited.publishedRelease(source: source, kind: .controller)
            }
            #expect(reason?.localizedDescription.contains("request limit") == true)
        }
    }
}
