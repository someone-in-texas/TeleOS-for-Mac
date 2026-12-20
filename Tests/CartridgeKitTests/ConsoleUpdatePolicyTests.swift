import Foundation
import Testing

@testable import CartridgeKit

struct ConsoleUpdatePolicyTests {
    private let quiet = "Maintenance\n\nTeleOS-Update: quiet"
    private let a = String(repeating: "a", count: 40)
    private let b = String(repeating: "b", count: 40)
    private let c = String(repeating: "c", count: 40)
    private let d = String(repeating: "d", count: 40)
    private enum Failure: Sendable { case offline, limited, cancelled }

    private struct Entry: Encodable {
        let sha: String
        let commit: [String: String]
        let parents: [[String: String]]
        init(_ sha: String, _ message: String, _ parents: String...) {
            self.sha = sha
            commit = ["message": message]
            self.parents = parents.map { ["sha": $0] }
        }
    }

    private func console(_ f: UpdateFixture) throws -> InstalledPackage {
        let repo = try f.start()
        try repo.git(["branch", "-m", "stable/mac"])
        try f.write(f.system(), "Resources/Info.plist")
        let release = try f.commit(repo, .system)
        return try InstalledPackage(
            folder: f.checkout, kind: .system, installed: release.revision, receipt: InstallReceipt(release))
    }

    /// Omit paths a check must never read. No private local SHA is sent
    /// to GitHub, even for an app built with unpublished commits.
    private func api(
        _ f: UpdateFixture, tip: String, history: [String: [Entry]], versions: [String: String] = [:],
        owner: Int = 52, failure: Failure? = nil
    ) throws -> GitHubClient {
        let pages = try history.mapValues { try JSONEncoder().encode($0) }
        return GitHubClient(token: "test-only") { request, _ in
            let url = try #require(request.url)
            let prefix = "https://api.github.com/repos/" + f.source.slug
            #expect(url.absoluteString.hasPrefix(prefix))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
            let path = String(url.absoluteString.dropFirst(prefix.count))
            switch path {
            case "":
                return Data(
                    """
                    {"id":209,"owner":{"id":\(owner)},"full_name":"\(f.source.slug)","default_branch":"main","disabled":false}
                    """.utf8)
            case "/git/ref/heads/stable/mac":
                return Data(
                    """
                    {"ref":"refs/heads/stable/mac","object":{"type":"commit","sha":"\(tip)"}}
                    """.utf8)
            case "/contents/Resources/Info.plist?ref=" + tip:
                return Data(f.system(versions[tip] ?? "1.0").utf8)
            default:
                for (sha, version) in versions where path == "/contents/Resources/Info.plist?ref=" + sha {
                    return Data(f.system(version).utf8)
                }
                if let failure, path == "/commits?sha=\(tip)&per_page=30" {
                    switch failure {
                    case .offline: throw URLError(.notConnectedToInternet)
                    case .cancelled: throw CancellationError()
                    case .limited:
                        let http = try #require(
                            HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil))
                        try GitHubClient.checkStatus(http)
                    }
                }
                for (sha, data) in pages where path == "/commits?sha=\(sha)&per_page=30" { return data }
                Issue.record("Unexpected console lookup at \(path)")
                throw CartridgeError("Unexpected console lookup")
            }
        }
    }

    @Test func onlyOneExplicitTrailerInTheFinalParagraphCanBeQuiet() {
        for message in [
            quiet, quiet + "\n", quiet + "\nSigned-off-by: Test\n",
            "Update the build script\r\n\r\nReviewed-by: Test\r\nTeleOS-Update: quiet\r\n",
        ] {
            #expect(ConsoleUpdatePolicy.isQuiet(message))
        }
        for message in [
            "", "README only", "TeleOS-Update: quiet", "Title\nTeleOS-Update: quiet",
            "Quote TeleOS-Update: quiet in the docs", "Title\n\n> TeleOS-Update: quiet",
            "Title\n\nTeleOS-Update: Quiet", "Title\n\nTeleOS-Update: quiet please",
            "Title\n\nExample\nTeleOS-Update: quiet", quiet + "\n\nAfterword",
            quiet + "\nTeleOS-Update: quiet", quiet + "\nteleos-update: visible",
        ] {
            #expect(!ConsoleUpdatePolicy.isQuiet(message))
        }
    }

    @Test func quietSuffixKeepsAnEarlierReminderAndTheExactReviewedTip() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try console(f)
        let installed = try #require(old.revision?.commit)
        let regular = Entry(a, "Update the docs", installed)
        let initial = try await api(f, tip: a, history: [a: [regular]]).checkedUpdate(for: old)
        let first = try #require(initial.reminder)
        #expect(first == initial.release)
        var preferences = UpdateReminders()
        preferences.hide(old.id, version: old.reminderVersion(first))
        let second = Entry(b, quiet, a)
        let client = try api(f, tip: c, history: [c: [Entry(c, quiet, b), second, regular]], versions: [a: "1.0"])
        let check = try await client.checkedUpdate(for: old)
        let reminder = try #require(check.reminder)
        #expect(reminder == first && check.release.revision.commit == c)
        #expect(try old.available(check.release))
        #expect(old.reminderVersion(reminder) == a)
        #expect(!preferences.shows(old.id, version: old.reminderVersion(reminder)))
        #expect(throws: CartridgeError.self) { try initial.release.verify(check.release) }
        let next = try await api(f, tip: d, history: [d: [Entry(d, "Regular", c)]]).checkedUpdate(for: old)
        let visible = try #require(next.reminder)
        #expect(preferences.shows(old.id, version: old.reminderVersion(visible)))
    }

    @Test func changedVersionKeepsItsHiddenKeyEvenIfAQuietCommitEditsThePlist() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try console(f)
        let installed = try #require(old.revision?.commit)
        let first = Entry(a, "A visible build", installed)
        let changed = try await api(
            f, tip: b, history: [b: [Entry(b, quiet, a), first]], versions: [a: "2.0", b: "2.1"]
        ).checkedUpdate(for: old)
        let reminder = try #require(changed.reminder)
        #expect(old.reminderVersion(reminder) == "2.0 · Build 15")
        #expect(changed.release.info.version == "2.1 · Build 15")
    }

    @Test func allQuietAndUnchangedAreSilentAcrossFirstParentPages() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try console(f)
        let installed = try #require(old.revision?.commit)
        let current = try await api(f, tip: installed, history: [:]).checkedUpdate(for: old)
        #expect(current.reminder == nil)
        let pages = [
            c: [Entry(c, quiet, b, a), Entry(a, "Side branch", installed)],
            b: [Entry(b, quiet, installed)],
        ]
        let skipped = try await api(f, tip: c, history: pages).checkedUpdate(for: old)
        #expect(skipped.reminder == nil)
        #expect(skipped.release.revision.commit == c)
    }

    @Test func manuallyAdvancedCheckoutStillOffersTheMissingBuild() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try console(f)
        let installed = try #require(old.revision?.commit)
        let checkout = GitCheckout(f.checkout)
        try f.write(f.system("2.0"), "Resources/Info.plist")
        let visible = try f.commit(checkout, .system)
        try f.write("New screenshot", "screenshot.txt")
        let pulled = try f.commit(checkout, .system)
        let updated = try InstalledPackage(
            folder: f.checkout, kind: .system, installed: old.revision, version: old.version, receipt: old.receipt)
        let regular = visible.revision.commit
        let tip = pulled.revision.commit
        let result = try await api(
            f, tip: tip, history: [tip: [Entry(tip, quiet, regular), Entry(regular, "Visible", installed)]],
            versions: [tip: "2.0", regular: "2.0"]
        ).checkedUpdate(for: updated)
        #expect(result.reminder == visible && result.release == pulled)
        #expect(try updated.available(result.release))
        #expect(try !updated.available(visible))
        #expect(try checkout.revision(requireClean: true) == pulled.revision)
    }

    @Test func inconsistentHistoryLimitsAndFailuresNeverInventAnUpdate() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let old = try console(f)
        let e = String(repeating: "e", count: 40)
        let tooLong = [
            a: [Entry(a, quiet, b)], b: [Entry(b, quiet, c)], c: [Entry(c, quiet, d)], d: [Entry(d, quiet, e)],
        ]
        for history in [
            [a: []], [a: [Entry(b, "Wrong head")]], [a: [Entry(a, quiet, "bad")]],
            [a: [Entry(a, quiet, String(repeating: "0", count: 40))]],
            [a: [Entry(a, quiet, b), Entry(b, quiet, a)]], [a: [Entry(a, quiet)]],
            [a: [Entry(a, quiet, b), Entry(a, "Duplicate", b)]], tooLong,
        ] {
            let client = try api(f, tip: a, history: history)
            await #expect(throws: CartridgeError.self) { try await client.checkedUpdate(for: old) }
        }
        let owner = try api(f, tip: a, history: [:], owner: 222)
        await #expect(throws: CartridgeError.self) { try await owner.checkedUpdate(for: old) }
        for (failure, text) in [(Failure.offline, "offline"), (.limited, "request limit")] {
            let client = try api(f, tip: a, history: [:], failure: failure)
            let issue = await #expect(throws: CartridgeError.self) { try await client.checkedUpdate(for: old) }
            #expect(issue?.localizedDescription.contains(text) == true)
        }
        let stopped = try api(f, tip: a, history: [:], failure: .cancelled)
        await #expect(throws: CancellationError.self) { try await stopped.checkedUpdate(for: old) }
        #expect(try GitCheckout(f.checkout).revision(requireClean: true) == old.revision)
    }

    @Test func personalPackagesNeverRequestConsoleCommitMessages() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        for (kind, manifest) in [(PackageKind.game, f.game()), (.controller, f.controller())] {
            try f.write(manifest, kind.manifest)
            let record = try f.commit(repo, kind)
            let item = try InstalledPackage(folder: f.checkout, kind: kind)
            try f.write(quiet + kind.label, "notes")
            let next = try f.commit(repo, kind)
            let client = UpdateFixture.api(next, data: Data(manifest.utf8))
            let checked = try await client.checkedUpdate(for: item)
            #expect(checked.release != record && checked.reminder == next)
            let pin = try ShopPin(shopKey: "another-shop", commit: next.revision.commit)
            await #expect(throws: CartridgeError.self) { try await client.checkedUpdate(for: item, pin: pin) }
        }
    }
}
