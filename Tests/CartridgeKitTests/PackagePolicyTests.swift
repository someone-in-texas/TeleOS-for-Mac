import Foundation
import Testing

@testable import CartridgeKit

struct PackagePolicyTests {
    @Test func strictDeclarationsAndLegacyDisplayText() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        try f.write("Play", "site/index.html")
        for value in ["commit", "version", "release", "", "Release", "unknown"] {
            let game = f.game(extra: "<updatePolicy>\(value)</updatePolicy>")
            let pad = f.controller().replacingOccurrences(
                of: "<controller ", with: "<controller updatePolicy=\"\(value)\" ")
            try f.write(game, "cartridge.xml")
            try f.write(pad, "Controller.xml")
            let file = f.checkout.appendingPathComponent("cartridge.xml")
            if let policy = UpdatePolicy(rawValue: value) {
                #expect(try Cartridge(at: file).updatePolicy == policy)
                #expect(try ControllerProfile(at: f.checkout).updatePolicy == policy)
                #expect(try ReleaseInfo(kind: .game, data: Data(game.utf8)).updatePolicy == policy)
                #expect(try ReleaseInfo(kind: .controller, data: Data(pad.utf8)).updatePolicy == policy)
            } else {
                #expect(throws: CartridgeError.self) { try Cartridge(at: file) }
                #expect(throws: CartridgeError.self) { try ControllerProfile(at: f.checkout) }
                #expect(throws: CartridgeError.self) { try ReleaseInfo(kind: .game, data: Data(game.utf8)) }
                #expect(throws: CartridgeError.self) { try ReleaseInfo(kind: .controller, data: Data(pad.utf8)) }
            }
        }
        let policy = "<updatePolicy>version</updatePolicy>"
        for invalid in [
            f.game(extra: policy + policy), f.game(extra: "<updatePolicy><x>commit</x></updatePolicy>"),
            f.game(extra: "<updatePolicy on=\"1\">release</updatePolicy>"),
            f.game().replacingOccurrences(of: "<cartridge ", with: "<cartridge updatePolicy=\"commit\" "),
            f.game("", extra: policy), f.game("nightly", extra: policy),
            f.game(extra: policy).replacingOccurrences(of: "<version>1.0</version>", with: ""),
        ] {
            #expect(throws: CartridgeError.self) { try ReleaseInfo(kind: .game, data: Data(invalid.utf8)) }
        }
        let pad = f.controller("Anniversary").replacingOccurrences(
            of: "<controller ", with: "<controller updatePolicy=\"version\" ")
        #expect(throws: CartridgeError.self) { try ReleaseInfo(kind: .controller, data: Data(pad.utf8)) }
        #expect(try ReleaseInfo(kind: .game, data: Data(f.game("Summer Tour").utf8)).version == "Summer Tour")
        #expect(
            try ReleaseInfo(kind: .controller, data: Data(f.controller("Edition B").utf8)).version == "Edition B")
        #expect(try ReleaseInfo(kind: .system, data: Data(f.system().utf8)).updatePolicy == nil)
    }

    @Test func developmentPushesStaySilentUntilVersionBump() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        func game(_ version: String) -> String {
            f.game(version, extra: "<updatePolicy>version</updatePolicy>")
        }
        try f.write(game("1.4.0"), "cartridge.xml")
        try f.write("Play", "site/index.html")
        let first = try f.commit(repo)
        let initial = try f.installer(first)
        let installed = try await initial.install(first)
        let local = try InstalledPackage(folder: installed.folder, kind: .game, receipt: installed.receipt)
        let commit = PackageUpdateResolver(
            policy: .commit, version: local.version, commit: first.revision.commit, digest: local.digest)
        var offers = 0
        for edit in ["README.md", "site/log.html", "site/art-in-progress.svg", "cartridge.xml"] {
            let bump = edit == "cartridge.xml"
            try f.write(bump ? game("1.4.1") : "Draft", edit)
            let change = try f.commit(repo)
            let client = UpdateFixture.api(change, data: Data((bump ? game("1.4.1") : game("1.4.0")).utf8))
            let next = try await client.candidate(for: local)
            let available = try local.available(next)
            if available { offers += 1 }
            #expect(available == bump)
            #expect(
                try commit.offers(
                    version: next.info.version, commit: next.revision.commit, digest: next.info.digest))
            print(
                "Fixture \(edit) · \(next.displayVersion) · version \(available ? "offer" : "silent") · commit offer"
            )
        }
        #expect(offers == 1)
        #expect(try GitCheckout(installed.folder).revision(requireClean: true) == first.revision)
    }

    @Test func installedRuleControlsMigrationAndHiddenVersions() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try f.write(f.game("1.9", extra: "<updatePolicy>version</updatePolicy>"), "cartridge.xml")
        try f.write("Play", "site/index.html")
        let first = try f.commit(repo)
        let installed = try await f.installer(first).install(first)
        let local = try InstalledPackage(folder: installed.folder, kind: .game, receipt: installed.receipt)
        let commitPolicy = "<updatePolicy>commit</updatePolicy>"
        var hidden = UpdateReminders()
        for (version, available) in [
            ("1.8", false), ("1.9.0", false), ("1.9.0+build", false), ("1.10", true), ("1.10.0+build", true),
        ] {
            try f.write(f.game(version, extra: commitPolicy), "cartridge.xml")
            let next = try f.commit(repo)
            #expect(try local.available(next) == available)
            let key = local.reminderVersion(next)
            if version == "1.10" { hidden.hide(local.id, version: key) }
            if available { #expect(!hidden.shows(local.id, version: key)) }
        }
        try f.write(f.game("nightly"), "cartridge.xml")
        let invalid = try f.commit(repo)
        #expect(throws: CartridgeError.self) { try local.available(invalid) }
        try f.write(f.game("1.11", extra: commitPolicy), "cartridge.xml")
        let changed = try f.commit(repo)
        #expect(hidden.shows(local.id, version: local.reminderVersion(changed)))
        let accepted = try await f.installer(changed).install(changed, updating: local)
        let now = try InstalledPackage(folder: installed.folder, kind: .game, receipt: accepted.receipt)
        #expect(now.updatePolicy == .commit)
        try f.write("One", "README.md")
        let edit = try f.commit(repo)
        #expect(try now.available(edit))
        hidden.hide(now.id, version: now.reminderVersion(edit))
        try f.write("Two", "README.md")
        let later = try f.commit(repo)
        #expect(hidden.shows(now.id, version: now.reminderVersion(later)))
    }

    @Test func sharedCommitBaselineAndOmittedUnversionedDigest() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        let unversioned = f.game().replacingOccurrences(of: "<version>1.0</version>", with: "")
        let shared = unversioned.replacingOccurrences(
            of: "</title>", with: "</title><updatePolicy>commit</updatePolicy>")
        try f.write(shared, "cartridge.xml", under: f.gameFolder)
        try f.write(shared, "cartridge.xml")
        let first = try f.commit(repo)
        let copy = try InstalledPackage(folder: f.gameFolder, kind: .game)
        #expect(try !copy.available(first))
        let observed = try #require(UpdateObservation(first, for: copy))
        let reloaded = try JSONDecoder().decode(UpdateObservation.self, from: JSONEncoder().encode(observed))
        let tracking = try InstalledPackage(folder: f.gameFolder, kind: .game, observation: reloaded)
        #expect(tracking.receipt == nil && tracking.checkout == nil && tracking.revision == nil)
        try f.write("Changed elsewhere", "README.md")
        let later = try f.commit(repo)
        #expect(try tracking.available(later))
        #expect(tracking.reminderVersion(later) == later.revision.commit)
        try f.write(unversioned, "cartridge.xml", under: f.gameFolder)
        try f.write(unversioned, "cartridge.xml")
        let omitted = try InstalledPackage(folder: f.gameFolder, kind: .game, observation: reloaded)
        #expect(omitted.version == nil && omitted.observation == nil && omitted.updatePolicy == nil)
        let same = try f.commit(repo)
        #expect(try !omitted.available(same))
        #expect(try omitted.available(first))
        let checkout = try InstalledPackage(folder: f.checkout, kind: .game)
        try f.write("Another edit", "README.md")
        let changed = try f.commit(repo)
        #expect(try checkout.hasUpdate(changed))
        #expect(try !omitted.hasUpdate(changed))
    }

    @Test func importedXMLUsesReceiptBranchAndInstalledVersion() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let repo = try f.start()
        try repo.git(["branch", "-m", "mac/beta"])
        let xml = f.controller("1.0", repository: "https://github.com/upstream/Other")
            .replacingOccurrences(of: "<controller ", with: "<controller updatePolicy=\"version\" ")
        try f.write(xml, "Controller.xml")
        let first = try f.commit(repo, .controller)
        let result = try await f.installer(first).install(first)
        let item = try InstalledPackage(folder: result.folder, kind: .controller, receipt: result.receipt)
        #expect(item.source == f.source && item.branch == "mac/beta")
        try f.write("Update notes", "README.md")
        let notes = try f.commit(repo, .controller)
        let checked = try await UpdateFixture.api(notes, data: Data(xml.utf8)).candidate(for: item)
        #expect(try !item.available(checked))
        try f.write(f.controller("1.1"), "Controller.xml")
        let next = try f.commit(repo, .controller)
        #expect(try item.available(next))
        let oldReceipt = try JSONEncoder().encode(result.receipt)
        #expect(!String(decoding: oldReceipt, as: UTF8.self).contains("\"tag\""))
        #expect(try JSONDecoder().decode(InstallReceipt.self, from: oldReceipt) == result.receipt)
        try f.write(xml, "Z-duplicate/Controller.xml", under: f.catalog.personal)
        let inventory = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "", games: [], controllers: f.catalog,
            receipts: [item.id: result.receipt])
        #expect(inventory.packages == [item])
    }
}
