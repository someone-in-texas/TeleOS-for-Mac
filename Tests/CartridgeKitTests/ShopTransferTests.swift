import Foundation
import Testing

@testable import CartridgeKit

/// Build raw objects in a disposable repository without staging any files,
/// advancing a branch, touching a user Git configuration, or opening a socket.
struct ShopObjects {
    let commit: String
    let tree: String
    let fixture: UpdateFixture
    var cache: URL { fixture.root.appendingPathComponent("Cache", isDirectory: true) }

    init(
        _ fixture: UpdateFixture, policy: String = "version", version: String = "1.0", manifest: String? = nil,
        mode: String = "100755", readme: String = "Overview"
    )
        throws
    {
        self.fixture = fixture
        let repo = GitCheckout(fixture.checkout)
        let input = fixture.root.appendingPathComponent("object")
        func write(_ bytes: Data, type: String) throws -> String {
            try bytes.write(to: input)
            let data = try repo.git(["hash-object", "-w", "-t", type, "--", input.path])
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        func blob(_ text: String) throws -> String { try write(Data(text.utf8), type: "blob") }
        func folder(_ children: [(String, String)]) throws -> String {
            var payload = Data()
            for (entry, id) in children {
                payload += Data((entry + "\0").utf8)
                var rest = id[...]
                while !rest.isEmpty {
                    payload.append(try #require(UInt8(rest.prefix(2), radix: 16)))
                    rest = rest.dropFirst(2)
                }
            }
            return try write(payload, type: "tree")
        }
        let xml =
            manifest ?? """
                <shop format="1"><id>demo.arcade</id><name>Demo</name><publisher>Test</publisher>
                <version>\(version)</version><description>Offline</description><updatePolicy>\(policy)</updatePolicy>
                <collection name="Featured"><cartridge><folder>Local Game</folder></cartridge></collection></shop>
                """
        let page = try folder([("100644 index.html", blob("Example"))])
        let game = try folder([("100644 cartridge.xml", blob(fixture.game())), ("40000 site", page)])
        tree = try folder([
            ("100644 .gitignore", blob("Ignored")), ("40000 Local Game", game),
            ("100644 README.md", blob(readme)), ("100644 TeleOS-Shop.xml", blob(xml)), ("100644 café.md", blob("")),
            (mode + " review.command", blob("#!/bin/sh\nexit 1\n")),
        ])
        let header = "Example <test@example.invalid> 1760000000 +0000"
        let data = Data("tree \(tree)\nauthor \(header)\ncommitter \(header)\n\nFixture\n".utf8)
        commit = try write(data, type: "commit")
    }

    func transport(
        owner: Int = 52, previous: String? = nil, mode: String = "100644", size: Int = 100, tag: String = "v1.0",
        release: ShopObjects? = nil, retained: ShopObjects? = nil, diverged: Bool = false
    ) -> ShopTransfer {
        let source = fixture.source
        let commit = self.commit
        let tree = self.tree
        let objects = fixture.checkout.appendingPathComponent(".git/objects")
        let retainedCommit = retained?.commit
        let other = (
            commit: release?.commit ?? retainedCommit ?? commit, tree: release?.tree ?? retained?.tree ?? tree
        )
        let ancestor = release?.commit ?? retainedCommit ?? previous ?? ""
        let client = GitHubClient(
            http: { request, _ in
                let url = try #require(request.url)
                #expect(url.host == "api.github.com")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
                let prefix = "/repos/" + source.slug
                let text: String
                switch url.path {
                case prefix:
                    text = """
                        {"id":209,"owner":{"id":\(owner)},"full_name":"\(source.slug)",
                        "default_branch":"main","disabled":false}
                        """
                case prefix + "/git/ref/heads/main":
                    if let validator = request.value(forHTTPHeaderField: "If-None-Match") {
                        #expect(validator == "\"test-branch\"")
                        if retainedCommit == nil || retainedCommit == commit { return .notModified }
                    }
                    text = #"{"ref":"refs/heads/main","object":{"type":"commit","sha":"\#(commit)"}}"#
                    return .body(Data(text.utf8), etag: "\"test-branch\"")
                case prefix + "/git/commits/" + commit, prefix + "/git/commits/" + other.commit:
                    let sha = url.lastPathComponent
                    let root = sha == commit ? tree : other.tree
                    text = #"{"sha":"\#(sha)","tree":{"sha":"\#(root)"}}"#
                case prefix + "/git/trees/" + tree, prefix + "/git/trees/" + other.tree:
                    let root = url.lastPathComponent
                    #expect(url.query == "recursive=1")
                    text = """
                        {"sha":"\(root)","truncated":false,"tree":[{"path":"TeleOS-Shop.xml",
                        "mode":"\(mode)","type":"blob","size":\(size),"sha":"\(commit)"}]}
                        """
                case prefix + "/compare/" + commit + "..." + ancestor:
                    text = """
                        {"status":"\(diverged ? "diverged" : "behind")","behind_by":1,"ahead_by":0,
                        "base_commit":{"sha":"\(commit)"},
                        "merge_base_commit":{"sha":"\(ancestor)"}}
                        """
                case prefix + "/releases":
                    text = """
                        [{"tag_name":"\(tag)","draft":false,"prerelease":false,"published_at":"2026-01-01T00:00:00Z"}]
                        """
                case prefix + "/git/ref/tags/" + tag:
                    text = #"{"ref":"refs/tags/\#(tag)","object":{"type":"commit","sha":"\#(other.commit)"}}"#
                default:
                    throw CartridgeError("Unexpected catalog fixture request.")
                }
                return .body(Data(text.utf8))
            }, token: "fixture")
        var result = ShopTransfer(cache: cache, client: client)
        result.transfer = { destination, requested, _ in
            #expect(requested.source == source && [commit, other.commit].contains(requested.commit))
            let fm = FileManager.default
            for bucket in try fm.contentsOfDirectory(at: objects, includingPropertiesForKeys: nil)
            where bucket.lastPathComponent.count == 2 {
                let path = ".git/objects/" + bucket.lastPathComponent
                try fm.copyItem(at: bucket, to: destination.root.appendingPathComponent(path))
            }
        }
        return result
    }
}

struct ShopTransferTests {
    @Test func privateSnapshotIsReusableAndBoundToNumericOrigin() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let data = try ShopObjects(f)
        let first = try await data.transport().fetch(source: f.source)
        let folder = first.catalog.root
        #expect(first.catalog.entries.first?.package?.info.id == "example.demo")
        #expect(first.revision.revision.commit == data.commit)
        #expect(first.etag != nil)
        #expect(try ShopTransfer.cached(first.revision, in: data.cache).root == folder)
        let box = folder.deletingLastPathComponent()
        #expect(box.lastPathComponent.count == 64)
        let namespace = box.deletingLastPathComponent()
        #expect(try f.fm.contentsOfDirectory(atPath: namespace.path) == [box.lastPathComponent])
        for path in [namespace, box]
            + (try f.fm.subpathsOfDirectory(atPath: box.path)).map({
                box.appendingPathComponent($0)
            })
        {
            let properties = try f.fm.attributesOfItem(atPath: path.path)
            #expect(path.lastPathComponent != ".git")
            let directory = properties[.type] as? FileAttributeType == .typeDirectory
            #expect(properties[.posixPermissions] as? Int == (directory ? 0o700 : 0o600))
        }
        var conditional = data.transport()
        conditional.transfer = { _, _, _ in throw CartridgeError("Unexpected repeat transfer.") }
        let hit = try await conditional.fetch(source: f.source, previous: first.revision, etag: first.etag)
        #expect(hit.catalog.root == folder && hit.etag == first.etag)
        let other = try await data.transport(owner: 75).fetch(source: f.source)
        #expect(other.catalog.root != folder)
        try ShopTransfer.prune(other.revision, in: data.cache)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(other.revision, in: data.cache) }
        #expect(try ShopTransfer.cached(first.revision, in: data.cache).root == folder)
    }

    @Test func offlineVerificationIncludesPackageBytesAndRefusesLinkSubstitutions() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let data = try ShopObjects(f)
        let first = try await data.transport().fetch(source: f.source)
        let page = first.catalog.root.appendingPathComponent("Local Game/site/index.html")
        let linked = f.root.appendingPathComponent("outside")
        try f.fm.linkItem(at: page, to: linked)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(first.revision, in: data.cache) }
        try f.fm.removeItem(at: page)
        try f.fm.createSymbolicLink(at: page, withDestinationURL: linked)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(first.revision, in: data.cache) }
        try f.fm.removeItem(at: page)
        try Data("Changed".utf8).write(to: page)
        try f.fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: page.path)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(first.revision, in: data.cache) }
        let repaired = try await data.transport().fetch(source: f.source)
        #expect(repaired.catalog.root == first.catalog.root)
        #expect(try String(contentsOf: page, encoding: .utf8) == "Example")
        #expect(try String(contentsOf: linked, encoding: .utf8) == "Example")
        let added = first.catalog.root.appendingPathComponent("extra")
        try Data().write(to: added)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(first.revision, in: data.cache) }
        try f.fm.removeItem(at: added)
        let proof = first.catalog.root.deletingLastPathComponent().appendingPathComponent("commit")
        try Data("wrong".utf8).write(to: proof)
        #expect(throws: CartridgeError.self) { try ShopTransfer.cached(first.revision, in: data.cache) }
    }

    @Test func failedAndCancelledCandidatesKeepOnlyLastValidSnapshot() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let data = try ShopObjects(f)
        let good = try await data.transport().fetch(source: f.source)
        let bad = try ShopObjects(f, manifest: "<shop format=\"2\"/>")
        await #expect(throws: CartridgeError.self) {
            try await bad.transport(previous: data.commit).fetch(source: f.source, previous: good.revision)
        }
        var cancelled = bad.transport(previous: data.commit)
        cancelled.transfer = { _, _, _ in withUnsafeCurrentTask { $0?.cancel() } }
        let job = Task { try await cancelled.fetch(source: f.source, previous: good.revision) }
        await #expect(throws: CancellationError.self) { try await job.value }
        let namespace = good.catalog.root.deletingLastPathComponent().deletingLastPathComponent()
        #expect(try f.fm.contentsOfDirectory(atPath: namespace.path).count == 1)
        #expect(try ShopTransfer.cached(good.revision, in: data.cache).name == "Demo")
    }

    @Test func rejectUnsafeTreesBeforeExportAndDoNotFollowCacheLinks() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let data = try ShopObjects(f, mode: "120000")
        for var unsafe in [
            data.transport(mode: "120000"), data.transport(mode: "160000"), data.transport(size: 262145),
        ] {
            unsafe.transfer = { _, _, _ in Issue.record("Unsafe tree reached the Git transfer.") }
            await #expect(throws: CartridgeError.self) { try await unsafe.fetch(source: f.source) }
        }
        #expect(!f.fm.fileExists(atPath: data.cache.path))
        await #expect(throws: CartridgeError.self) { try await data.transport().fetch(source: f.source) }
        try f.fm.removeItem(at: data.cache)
        try f.fm.createSymbolicLink(at: data.cache, withDestinationURL: f.personal)
        await #expect(throws: CartridgeError.self) { try await data.transport().fetch(source: f.source) }
        #expect(!f.fm.fileExists(atPath: f.personal.appendingPathComponent("Catalogs-v1").path))
    }

    @Test func sharedTreeChecksApplyToEveryCatalogPath() throws {
        let oid = String(repeating: "b", count: 40)
        let root = "100644 blob \(oid) 20\tTeleOS-Shop.xml\0"
        let game = "100644 blob \(oid) 20\tGame/index.html\0"
        for item in [
            "100644 blob \(oid) 10\tgame/other.txt", "100644 blob \(oid) 10\tGame/INDEX.html",
            "160000 commit \(oid) -\tModule", "120000 blob \(oid) 9\tLink",
        ] {
            let listing = Data((root + game + item + "\0").utf8)
            #expect(throws: CartridgeError.self) {
                try GitCheckout.validateTree(listing, kind: .game, rootManifest: ShopCatalog.manifest)
            }
        }
    }

    @Test func releaseBehindBranchUsesOnlyThePublishedSnapshot() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let stable = try ShopObjects(f, policy: "release")
        let branch = try ShopObjects(f, policy: "release", version: "2.0")
        let response = try await branch.transport(release: stable).fetch(source: f.source)
        #expect(response.revision.revision.commit == stable.commit)
        #expect(response.catalog.version == "1.0")
        let namespace = response.catalog.root.deletingLastPathComponent().deletingLastPathComponent()
        #expect(try f.fm.contentsOfDirectory(atPath: namespace.path).count == 1)
    }

    @Test func releaseDiscoveryRequiresMatchingTag() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let data = try ShopObjects(f, policy: "release")
        await #expect(throws: CartridgeError.self) { try await data.transport(tag: "v1.1").fetch(source: f.source) }
        let accepted = try await data.transport().fetch(source: f.source)
        #expect(accepted.revision.tag?.name == "v1.0")
        #expect(accepted.etag == nil)
        let parent = accepted.catalog.root.deletingLastPathComponent().deletingLastPathComponent()
        #expect(try f.fm.contentsOfDirectory(atPath: parent.path).count == 1)
        #expect(try ShopTransfer.cached(accepted.revision, in: data.cache).updatePolicy == .release)
    }
}

struct ShopRecoveryTests {
    private func evict(_ original: ShopObjects) async throws -> ShopRegistration {
        let result = try await original.transport().fetch(source: original.fixture.source)
        let shop = try ShopSubscription(result.catalog, reviewed: result.revision)
        let registration = ShopRegistration(shop, checked: Date(), etag: result.etag)
        let saved = try JSONDecoder().decode(ShopRegistration.self, from: JSONEncoder().encode(registration))
        try ShopTransfer.prune(result.revision, in: original.cache)
        #expect(throws: CartridgeError.self) { try saved.reopen(in: original.cache) }
        return saved
    }

    @Test func aReadmeOnlyTipRebuildsTheExactAcceptedTree() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let original = try ShopObjects(f, readme: "Accepted")
        let saved = try await evict(original)
        let reviewed = try #require(saved.record.reviewed)
        let head = try ShopObjects(f, readme: "Unreleased")
        let result = try await head.transport(retained: original).fetch(
            source: f.source, previous: reviewed, policy: saved.record.policy,
            etag: saved.etag, recovering: saved.record)
        #expect(result.revision == reviewed && result.etag == nil)
        let shop = try saved.record.recovering(result.catalog, reviewed: result.revision)
        #expect(shop.arrivals.isEmpty && shop.catalog.entries.first?.packageID == "example.demo")
        let reopened = try saved.reopen(in: original.cache)
        let file = reopened.catalog.root.appendingPathComponent("README.md")
        #expect(try String(contentsOf: file, encoding: .utf8) == "Accepted")
        let namespace = reopened.catalog.root.deletingLastPathComponent().deletingLastPathComponent()
        #expect(try f.fm.contentsOfDirectory(atPath: namespace.path).count == 1)
    }

    @Test func newerEligibleCatalogDoesNotNeedTheEvictedTree() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let original = try ShopObjects(f, version: "1.9")
        let saved = try await evict(original)
        let head = try ShopObjects(f, version: "1.10")
        var transfer = head.transport(retained: original)
        let export = transfer.transfer
        let expected = head.commit
        transfer.transfer = { destination, requested, client in
            #expect(requested.commit == expected)
            try export(destination, requested, client)
        }
        let result = try await transfer.fetch(
            source: f.source, previous: saved.record.reviewed, etag: saved.etag, recovering: saved.record)
        let updated = try saved.record.recovering(result.catalog, reviewed: result.revision)
        #expect(result.revision.revision.commit == head.commit && updated.catalog.version == "1.10")
        #expect(result.revision.validator(result.etag) != nil)
        #expect(throws: CartridgeError.self) { try saved.reopen(in: original.cache) }
    }

    @Test func recoveryRequiresCurrentOwnershipAncestryAndTheExactOriginalFiles() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        _ = try f.start()
        let original = try ShopObjects(f)
        let saved = try await evict(original)
        let head = try ShopObjects(f, readme: "New head")
        for var invalid in [
            head.transport(owner: 53, retained: original), head.transport(retained: original, diverged: true),
        ] {
            invalid.transfer = { _, _, _ in Issue.record("Unverified source reached the transfer.") }
            await #expect(throws: CartridgeError.self) {
                try await invalid.fetch(source: f.source, previous: saved.record.reviewed, recovering: saved.record)
            }
        }

        let changed = try ShopObjects(f, policy: "commit")
        await #expect(throws: CartridgeError.self) {
            try await changed.transport(retained: original).fetch(
                source: f.source, previous: saved.record.reviewed, recovering: saved.record)
        }

        var missing = head.transport(retained: original)
        let export = missing.transfer
        let unavailable = original.commit
        missing.transfer = { destination, requested, client in
            // Only the new tip is available, despite the two manifests being identical.
            if requested.commit == unavailable { throw GitHubUnavailable() }
            try export(destination, requested, client)
        }
        await #expect(throws: CartridgeError.self) {
            try await missing.fetch(source: f.source, previous: saved.record.reviewed, recovering: saved.record)
        }
        #expect(throws: CartridgeError.self) { try saved.reopen(in: original.cache) }
    }
}
