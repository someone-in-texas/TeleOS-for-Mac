import Foundation
import Testing

@testable import CartridgeKit

extension ShopSourceMovesTests {
    /// The production client sees a different Git tree for each endpoint.
    /// Comparisons between unrelated repositories are deliberately unsupported.
    struct Remote: Sendable {
        let name: String
        let owner: Int64
        let repo: Int64
        let sha: String
        let folder: String?
        let manifest: Data
        let page: Data
        var branch = "main"
        var ancestor: String?
        var head: String?

        var source: GitHubSource { get throws { try GitHubSource("https://github.com/" + name) } }
        var release: GitHubRelease {
            get throws {
                try GitHubRelease(
                    repositoryID: repo, ownerID: owner,
                    revision: GitRevision(source: source, branch: branch, commit: sha),
                    info: ReleaseInfo(kind: .game, data: manifest))
            }
        }

        var package: ShopPackage {
            get throws {
                let files = ShopResources.Preview(blobs: ["cartridge.xml": manifest], html: ["site/index.html"])
                return try ShopPackage(kind: .game, in: ShopResources(preview: files))
            }
        }
        func response(_ url: URL) throws -> Data? {
            let base = "/repos/" + name
            let path = (folder.map { $0 + "/" } ?? "")
            func json(_ content: [String: Any]) throws -> Data {
                try JSONSerialization.data(withJSONObject: content)
            }
            switch url.path {
            case base:
                return try json([
                    "id": repo, "owner": ["id": owner], "full_name": name, "disabled": false,
                    "private": false, "visibility": "public", "default_branch": branch,
                ])
            case base + "/git/ref/heads/" + branch:
                return try json(["ref": "refs/heads/" + branch, "object": ["type": "commit", "sha": head ?? sha]])
            case base + "/git/commits/" + sha: return try json(["sha": sha, "tree": ["sha": sha]])
            case base + "/git/trees/" + sha:
                var nodes = [[String: Any]]()
                var paths = Set<String>()
                for (file, bytes) in [(path + "cartridge.xml", manifest), (path + "site/index.html", page)] {
                    var dir = ""
                    for part in file.split(separator: "/").dropLast() {
                        dir += (dir.isEmpty ? "" : "/") + part
                        if paths.insert(dir).inserted {
                            nodes.append(["path": dir, "type": "tree", "mode": "040000", "sha": sha])
                        }
                    }
                    nodes.append([
                        "path": file, "size": bytes.count, "sha": GitHubClient.blobID(bytes),
                        "type": "blob", "mode": "100644",
                    ])
                }
                return try json(["sha": sha, "tree": nodes, "truncated": false])
            case base + "/contents/" + path + "cartridge.xml":
                guard url.query == "ref=" + sha else { return nil }
                return manifest
            case let path where path.hasPrefix(base + "/compare/" + sha + "..."):
                guard let ancestor, path.hasSuffix(ancestor) else { return nil }
                return try json([
                    "status": "behind", "behind_by": 1, "ahead_by": 0,
                    "base_commit": ["sha": sha], "merge_base_commit": ["sha": ancestor],
                ])
            default: return nil
            }
        }
    }

    func mock(_ remotes: Remote...) -> GitHubClient {
        GitHubClient(token: "test-only") { request, _ in
            let url = try #require(request.url)
            for remote in remotes {
                if let bytes = try remote.response(url) { return bytes }
            }
            throw CartridgeError("Unexpected request or ancestry comparison")
        }
    }

    func game(
        _ name: String, version: String, folder: String?, repository: Int64, sha: String,
        owner: Int64 = 11, access: String = "offline"
    ) -> Remote {
        let xml = """
            <cartridge schema="1" id="studio.stars"><title>Stars</title><version>\(version)</version>
            <runtime type="web" root="site" entry="index.html" network="\(access)"/></cartridge>
            """
        return Remote(
            name: name, owner: owner, repo: repository, sha: sha, folder: folder,
            manifest: Data(xml.utf8), page: Data("Stars \(version)".utf8))
    }

    var previous: Remote {
        game("studio/old", version: "1", folder: "Games/Stars", repository: 31, sha: b)
    }
    var successor: Remote {
        game("studio/stars", version: "2", folder: nil, repository: 32, sha: a, access: "https")
    }

    func pending(
        _ f: UpdateFixture, next: Remote, endpoint: String? = nil, route: String? = nil,
        gate: String = ""
    ) throws -> ShopSubscription {
        var initial = try shop(f, "1", old, pin: b)
        try initial.attach(previous.package, release: previous.release, to: initial.entries[0].id)
        var subscription = try ShopSubscription(initial, reviewed: revision(a))
        var changed = try shop(
            f, "2", endpoint ?? middle, route ?? fixtures.independent.xml, pin: next.sha,
            access: gate)
        try changed.attach(next.package, release: next.release, to: changed.entries[0].id)
        _ = try subscription.refresh(changed, reviewed: revision(b))
        return subscription
    }

    func offer(
        _ subscription: ShopSubscription, trusted: Bool = true,
        installed: InstalledPackage? = nil, replace: Bool = false
    ) throws -> ShopSourceOffer {
        try ShopSourceOffer(
            subscription: subscription, listing: subscription.catalog.entries[0].id, trusted: trusted,
            installed: installed, replacing: replace, runningVersion: "3.0.3")
    }

    @Test(arguments: [true, false])
    func effectiveTrustAndExplicitConsentAreRechecked(_ trusted: Bool) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var sub = try pending(f, next: successor)
        let entry = sub.catalog.entries[0]
        let request = try offer(sub, trusted: trusted)
        let client = mock(previous, successor)
        let first = try await request.verify(using: client)
        #expect(first.offer.allowsController == trusted)
        #expect(first.oldURL.absoluteString == "https://github.com/studio/old")
        #expect(first.newURL.absoluteString == "https://github.com/studio/stars")
        #expect(first.commitURL.absoluteString == "https://github.com/studio/stars/commit/" + a)
        #expect(first.destination.info.allowsHTTPS && !first.previous.info.allowsHTTPS)
        #expect(ShopGameOffer(subscription: sub, listing: entry.id, updating: nil, runningVersion: "3.0.3") == nil)
        #expect(throws: ShopSourceError.self) {
            try ShopControllerAccess.Review(
                subscription: sub, entry: entry, release: successor.release,
                runningVersion: "3.0.3")
        }
        let fresh = try await request.verify(using: client)
        #expect(throws: ShopSourceError.self) {
            try first.confirmed(against: fresh, controller: false, acknowledged: false)
        }
        if !trusted {
            #expect(throws: ShopSourceError.self) {
                try first.confirmed(against: fresh, controller: true, acknowledged: true)
            }
        }
        let changed = try await offer(sub, trusted: !trusted).verify(using: client)
        #expect(throws: ShopSourceError.self) {
            try first.confirmed(against: changed, controller: false, acknowledged: true)
        }
        var branch = successor
        branch.branch = "other"
        let changedBranch = branch
        await #expect(throws: (any Error).self) { try await request.verify(using: mock(previous, changedBranch)) }
        let repo = game("studio/stars", version: "2", folder: nil, repository: 33, sha: a)
        await #expect(throws: (any Error).self) { try await request.verify(using: mock(previous, repo)) }
        let oldRecreated = game("studio/old", version: "1", folder: "Games/Stars", repository: 93, sha: b)
        await #expect(throws: (any Error).self) { try await request.verify(using: mock(oldRecreated, successor)) }
        let permissions = game("studio/stars", version: "2", folder: nil, repository: 32, sha: a)
        await #expect(throws: (any Error).self) { try await request.verify(using: mock(previous, permissions)) }
        let approval = try first.confirmed(against: fresh, controller: trusted, acknowledged: !trusted)
        #expect(throws: ShopSourceError.self) {
            try sub.acceptSource(approval, trusted: !trusted, installed: nil, runningVersion: "3.0.3")
        }
        #expect(sub.catalog.pendingSources.count == 1)
        try sub.acceptSource(approval, trusted: trusted, installed: nil, runningVersion: "3.0.3")
        #expect(sub.catalog.pendingSources.isEmpty && sub.arrivals.isEmpty)
        #expect(try sub.pin(for: entry)?.commit == a)
        #expect(throws: ShopSourceError.self) {
            try sub.acceptSource(approval, trusted: trusted, installed: nil, runningVersion: "3.0.3")
        }
        let stored = try JSONEncoder().encode(sub.record)
        let restored = try JSONDecoder().decode(ShopSubscription.Record.self, from: stored)
            .restoring(ShopCatalog(at: f.checkout))
        #expect(restored.catalog.pendingSources.isEmpty)
        #expect(try restored.pin(for: restored.catalog.entries[0])?.commit == a)
        #expect(restored.record.trustKey == sub.record.trustKey)
    }

    @Test func successiveMovesOwnershipAndAccessRequireAnIndependentDecision() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var sub = try pending(f, next: successor)
        let first = try await offer(sub).verify(using: mock(previous, successor))
        let approval = try first.confirmed(against: first, controller: true, acknowledged: false)
        try sub.acceptSource(approval, trusted: true, installed: nil, runningVersion: "3.0.3")
        let example = try fixtures.independent
        let xml = example.xml.replacingOccurrences(of: "</sourceMoves>", with: example.second + "</sourceMoves>")
        let third = game("second/studio", version: "3", folder: "Star Game", repository: 33, sha: c, owner: 12)
        var changed = try shop(f, "3", end, xml, pin: c)
        try changed.attach(third.package, release: third.release, to: changed.entries[0].id)
        #expect(try sub.refresh(changed, reviewed: revision(c)))
        let request = try offer(sub)
        #expect(request.change.steps.count == 1 && request.change.from.source.slug == successor.name)
        #expect(!request.allowsController)
        let final = try await request.verify(using: mock(successor, third))
        #expect(throws: ShopSourceError.self) {
            try final.confirmed(against: final, controller: true, acknowledged: true)
        }
        let accepted = try final.confirmed(against: final, controller: false, acknowledged: true)
        try sub.acceptSource(accepted, trusted: true, installed: nil, runningVersion: "3.0.3")
        #expect(sub.catalog.pendingSources.isEmpty && sub.record.sourceHistory?.retired.count == 2)
        let gated = try pending(
            f, next: successor, gate: #"<access type="account" url="https://store.example/check"/>"#)
        #expect(try !offer(gated).allowsController)
    }

    @Test func separateGameFilesAndSkippedBranchChangesInvalidateTheReview() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let example = try fixtures.independent
        let xml = example.xml.replacingOccurrences(of: "</sourceMoves>", with: example.second + "</sourceMoves>")
        let third = game("second/studio", version: "3", folder: "Star Game", repository: 33, sha: c, owner: 12)
        let sub = try pending(f, next: third, endpoint: end, route: xml)
        try f.write(String(decoding: previous.manifest, as: UTF8.self), "cartridge.xml", under: f.gameFolder)
        try f.write("Local copy", "site/index.html", under: f.gameFolder)
        let request = try ShopSourceOffer(
            subscription: sub, listing: sub.catalog.entries[0].id, trusted: true, installed: nil,
            replacing: false, runningVersion: "3.0.3",
            localManifest: f.gameFolder.appendingPathComponent("cartridge.xml"))
        let client = mock(previous, successor, third)
        let initial = try await request.verify(using: client)
        #expect(initial.intermediate == [try successor.release.revision])
        var switched = successor
        switched.branch = "another"
        let stale = try await request.verify(using: mock(previous, switched, third))
        #expect(throws: ShopSourceError.self) {
            try initial.confirmed(against: stale, controller: false, acknowledged: true)
        }
        try f.write("Changed", "site/index.html", under: f.gameFolder)
        let edited = try await request.verify(using: client)
        #expect(throws: ShopSourceError.self) {
            try initial.confirmed(against: edited, controller: false, acknowledged: true)
        }
    }

    @Test func movingToAnotherFolderKeepsAncestryWithinTheRepository() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let endpoint = #"url="https://github.com/studio/old" owner="11" repository="31""#
        let route = try fixtures.independent.xml.replacingOccurrences(of: middle, with: endpoint)
        var destination = game("studio/old", version: "2", folder: nil, repository: 31, sha: a)
        destination.ancestor = b
        let sub = try pending(f, next: destination, endpoint: endpoint, route: route)
        let request = try offer(sub)
        var source = previous
        source.head = a
        let verified = try await request.verify(using: mock(source, destination))
        #expect(verified.offer.change.sameOwner && verified.offer.change.to.subdirectory == nil)
        // Both commits are on the new branch but on different sides of a merge.
        // It is insufficient for each one to be reachable from the tip.
        var tip1 = source
        tip1.head = c
        var tip2 = destination
        tip2.head = c
        tip2.ancestor = nil
        var firstTip = game("studio/old", version: "3", folder: nil, repository: 31, sha: c)
        firstTip.ancestor = b
        var secondTip = firstTip
        secondTip.ancestor = a
        let fork = mock(tip1, tip2, firstTip, secondTip)
        await #expect(throws: (any Error).self) { try await request.verify(using: fork) }
        // With the same tip comparisons, adding proof of forward history works.
        let linear = mock(tip1, destination, firstTip, secondTip)
        let rechecked = try await request.verify(using: linear)
        #expect(verified == rechecked)
    }

    @Test func postponedListingChecksNewPinsAtReviewWithoutBlockingOtherRefreshes() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var sub = try pending(f, next: successor)
        let updated = try shop(f, "3", middle, fixtures.independent.xml, pin: c)
        #expect(sub.record.changedPins(in: updated).isEmpty)
        let recovered = try sub.record.recovering(updated, reviewed: revision(c))
        #expect(try sub.refresh(updated, reviewed: revision(c)))
        #expect(sub.record == recovered.record)
        let data = try JSONEncoder().encode(sub.record)
        var reopened = try JSONDecoder().decode(ShopSubscription.Record.self, from: data).restoring(updated)
        let key = updated.entries[0].sourceKey
        #expect(reopened.record.sourceHistory?.observed?[key]?.first?.pin == a)
        let rollback = try shop(f, "4", middle, fixtures.independent.xml, pin: a)
        #expect(throws: ShopSourceError.self) { try reopened.refresh(rollback, reviewed: revision(a)) }

        var next = game("studio/stars", version: "3", folder: nil, repository: 32, sha: c)
        try reopened.attach(next.package, release: next.release, to: updated.entries[0].id)
        let review = try offer(reopened)
        await #expect(throws: (any Error).self) { try await review.verify(using: mock(previous, next)) }
        next.ancestor = a
        let fresh = try await review.verify(using: mock(previous, next))
        let accepted = try fresh.confirmed(against: fresh, controller: true, acknowledged: false)
        try reopened.acceptSource(accepted, trusted: true, installed: nil, runningVersion: "3.0.3")
        #expect(reopened.catalog.pendingSources.isEmpty)
        #expect(reopened.record.sourceHistory?.observed?[key] == nil)
        let ordinary = try shop(f, "4", middle, fixtures.independent.xml, pin: b)
        #expect(reopened.record.changedPins(in: ordinary).count == 1)
        #expect(throws: CartridgeError.self) { try reopened.refresh(ordinary, reviewed: revision(a)) }
    }

    @Test func skippedRepositoryCannotHideDivergenceInPostponedPins() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var sub = try pending(f, next: successor)
        let updated = try shop(f, "3", middle, fixtures.independent.xml, pin: c)
        #expect(try sub.refresh(updated, reviewed: revision(c)))
        let example = try fixtures.independent
        let xml = example.xml.replacingOccurrences(of: "</sourceMoves>", with: example.second + "</sourceMoves>")
        let d = String(repeating: "d", count: 40)
        let third = game("second/studio", version: "4", folder: "Star Game", repository: 33, sha: d, owner: 12)
        var changed = try shop(f, "4", end, xml, pin: d)
        try changed.attach(third.package, release: third.release, to: changed.entries[0].id)
        #expect(try sub.refresh(changed, reviewed: revision(d)))
        let request = try offer(sub)
        #expect(request.change.steps.count == 2 && !request.allowsController)
        var intermediate = game("studio/stars", version: "3", folder: nil, repository: 32, sha: c)
        let divergent = mock(previous, intermediate, third)
        await #expect(throws: (any Error).self) { try await request.verify(using: divergent) }
        intermediate.ancestor = a
        let review = try await request.verify(using: mock(previous, intermediate, third))
        let approved = try review.confirmed(against: review, controller: false, acknowledged: true)
        try sub.acceptSource(approved, trusted: true, installed: nil, runningVersion: "3.0.3")
        #expect(sub.catalog.pendingSources.isEmpty && sub.record.sourceHistory?.observed?.isEmpty == true)
    }

    @Test func newPinOrNewAccessDuringReviewCancelsTheDecision() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        var sub = try pending(f, next: successor)
        let original = try await offer(sub).verify(using: mock(previous, successor))
        let old = try original.confirmed(against: original, controller: true, acknowledged: false)
        let next = game("studio/stars", version: "3", folder: nil, repository: 32, sha: c)
        var updated = try shop(f, "3", middle, fixtures.independent.xml, pin: c)
        try updated.attach(next.package, release: next.release, to: updated.entries[0].id)
        #expect(try sub.refresh(updated, reviewed: revision(c)))
        #expect(throws: ShopSourceError.self) {
            try sub.acceptSource(old, trusted: true, installed: nil, runningVersion: "3.0.3")
        }
        #expect(sub.catalog.pendingSources.first?.destinationPin == c)
    }
}
