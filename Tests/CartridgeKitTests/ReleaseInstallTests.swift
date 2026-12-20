import Foundation
import Testing

@testable import CartridgeKit

struct ReleaseInstallTests {
    /// Committed, playable data in a disposable Git repository. Only the
    /// transport is simulated. The tag can move during a real file transfer.
    private actor Remote {
        var stable: GitHubRelease
        var moveAfterRead = false
        let tip: GitHubRelease
        let repo: GitCheckout

        init(_ stable: GitHubRelease, tip: GitHubRelease, repo: GitCheckout) {
            self.stable = stable
            self.tip = tip
            self.repo = repo
        }
        func move() { stable = tip }
        func moveAfterNextLookup() { moveAfterRead = true }
        nonisolated func client() -> GitHubClient {
            GitHubClient { request, _ in try await self.response(request) }
        }
        func response(_ request: URLRequest) throws -> Data {
            let url = try #require(request.url)
            let stem = "/repos/" + tip.revision.source.slug
            let top = tip.revision.commit
            let sha = stable.revision.commit
            switch url.path {
            case stem:
                return Data(
                    """
                    {"id":209,"owner":{"id":52},"full_name":"example/Test-Project","default_branch":"main","disabled":false}
                    """.utf8)
            case stem + "/git/ref/heads/main":
                return Data(#"{"ref":"refs/heads/main","object":{"type":"commit","sha":"\#(top)"}}"#.utf8)
            case stem + "/releases":
                return Data(
                    """
                    [{"tag_name":"v1.4.1","draft":false,"prerelease":false,"published_at":"2026-01-04T10:00:00Z"}]
                    """.utf8)
            case stem + "/git/ref/tags/v1.4.1":
                if moveAfterRead { move() }
                return Data(#"{"ref":"refs/tags/v1.4.1","object":{"type":"commit","sha":"\#(sha)"}}"#.utf8)
            case stem + "/compare/" + top + "..." + sha:
                try repo.git(["merge-base", "--is-ancestor", sha, top])
                return Data(
                    """
                    {"status":"behind","behind_by":1,"ahead_by":0,"base_commit":{"sha":"\(top)"},"merge_base_commit":{"sha":"\(sha)"}}
                    """.utf8)
            case stem + "/contents/cartridge.xml":
                let commit = url.query == "ref=" + top ? top : sha
                #expect(url.query == "ref=" + commit)
                return try repo.git(["show", commit + ":cartridge.xml"])
            default: throw CartridgeError("Unexpected fixture request.")
            }
        }
    }

    @Test func onlyInstallApprovedTagEvenWithANewerBranchCommit() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let policy = "<updatePolicy>release</updatePolicy>"
        try f.write(f.game("1.4.0", extra: policy), "cartridge.xml")
        try f.write("Earlier", "site/index.html")
        let installed = try f.commit(repo)
        try f.write(f.game("1.4.1", extra: policy), "cartridge.xml")
        try f.write("Released", "site/index.html")
        let release = try f.commit(repo)
        try f.write("Unfinished", "site/index.html")
        let tip = try f.commit(repo)
        let remote = Remote(release, tip: tip, repo: repo)
        let client = remote.client()
        let fresh = try await client.newPackage(source: f.source, kind: .game)
        #expect(fresh.revision == release.revision && fresh.tag?.name == "v1.4.1")
        try repo.git(["checkout", "--quiet", "-B", "main", installed.revision.commit])
        let old = try InstalledPackage(folder: repo.root, kind: .game)
        let candidate = try await client.candidate(for: old)
        #expect(try old.available(candidate))
        #expect(throws: CartridgeError.self) { try old.available(tip) }
        #expect(candidate == fresh)
        var installer = GitHubInstaller(client: client, personal: f.personal, games: [], controllers: f.catalog)
        installer.transfer = try f.installer(release).transfer
        let result = try await installer.install(candidate, updating: old)
        #expect(try repo.revision(requireClean: true) == release.revision)
        #expect(
            try String(contentsOf: repo.root.appendingPathComponent("site/index.html"), encoding: .utf8)
                == "Released")
        let receipt = try JSONDecoder().decode(InstallReceipt.self, from: JSONEncoder().encode(result.receipt))
        #expect(receipt.tag?.commit == release.revision.commit && receipt.revision == release.revision)
        let updated = try InstalledPackage(folder: result.folder, kind: .game, receipt: receipt)
        #expect(try !updated.available(fresh))
        let newCopy = try await installer.install(fresh)
        let clone = GitCheckout(newCopy.folder)
        #expect(try clone.revision(requireClean: true) == fresh.revision)
        #expect(try clone.git(["for-each-ref", "refs/remotes"]).isEmpty)
        #expect(try clone.git(["config", "--get", "branch.main.merge"]) == Data("refs/heads/main\n".utf8))
        await remote.move()
        await #expect(throws: CartridgeError.self) { try await client.candidate(for: updated) }
        await #expect(throws: CartridgeError.self) { try await installer.install(fresh) }
        #expect(try repo.revision(requireClean: true) == release.revision)
        #expect(try clone.revision(requireClean: true) == fresh.revision)
    }

    @Test func movedDuringTransferAndPolicyMismatchLeaveOriginalUntouched() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let policy = "<updatePolicy>release</updatePolicy>"
        try f.write(f.game("1.4.1"), "cartridge.xml")
        try f.write("Release without policy", "site/index.html")
        let legacy = try f.commit(repo)
        try f.write(f.game("1.4.1", extra: policy), "cartridge.xml")
        let first = try f.commit(repo)
        try f.write("Unpublished", "site/index.html")
        let second = try f.commit(repo)
        let stale = Remote(legacy, tip: second, repo: repo).client()
        await #expect(throws: CartridgeError.self) { try await stale.newPackage(source: f.source, kind: .game) }

        let remote = Remote(first, tip: second, repo: repo)
        let client = remote.client()
        let release = try await client.newPackage(source: f.source, kind: .game)
        try f.write(f.game("1.4.0", extra: policy), "cartridge.xml", under: f.gameFolder)
        let old = try InstalledPackage(folder: f.gameFolder, kind: .game)
        let seen = try #require(UpdateObservation(release, for: old))
        var installer = GitHubInstaller(client: client, personal: f.personal, games: [], controllers: f.catalog)
        installer.transfer = try f.installer(first).transfer
        await remote.moveAfterNextLookup()
        await #expect(throws: CartridgeError.self) { try await installer.install(release, updating: old) }
        let rechecked = try InstalledPackage(folder: f.gameFolder, kind: .game, observation: seen)
        #expect(old.digest == rechecked.digest && rechecked.version == "1.4.0")
        await #expect(throws: CartridgeError.self) { try await client.candidate(for: rechecked) }
    }
}
