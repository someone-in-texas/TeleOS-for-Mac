import Foundation
import Testing

@testable import CartridgeKit

extension ShopSourceMovesTests {
    struct Installation {
        let fixture: UpdateFixture
        let original: InstalledPackage
        let replacement: GitHubRelease
        let sub: ShopSubscription
        let installer: GitHubInstaller
        let approval: ShopSourceApproval

        func install(authorize: @escaping @Sendable () async throws -> Void = {}) async throws -> UpdateResult {
            try await installer.install(
                replacement, updating: original, pin: approval.review.offer.pin, migration: approval,
                authorize: authorize)
        }
    }

    func installation(_ f: UpdateFixture) async throws -> Installation {
        let repo = try GitCheckout.initialize(f.checkout, revision: successor.release.revision)
        let xml = String(decoding: successor.manifest, as: UTF8.self)
        try f.write(xml, "cartridge.xml")
        try f.write(String(decoding: successor.page, as: UTF8.self), "site/index.html")
        let committed = try f.commit(repo)
        let next = game(
            "studio/stars", version: "2", folder: nil, repository: 32,
            sha: committed.revision.commit, access: "https")
        var sub = try pending(f, next: next)
        let shop = try #require(sub.reviewed)
        let old = previous
        try f.write(String(decoding: old.manifest, as: UTF8.self), "cartridge.xml", under: f.gameFolder)
        try f.write(String(decoding: old.page, as: UTF8.self), "site/index.html", under: f.gameFolder)
        try ShopPinMarker.mark(f.gameFolder, checkout: false)
        let pin = try ShopPin(shopKey: shop.sourceKey, commit: old.sha, subdirectory: old.folder)
        let receipt = try InstallReceipt(old.release, pin: pin)
        let installed = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: receipt)
        let client = mock(old, next)
        let item = sub.catalog.entries[0]
        #expect(sub.catalog.installationChange(for: installed, entry: item, shop: shop) == nil)
        #expect(try sub.updatedPin(for: installed) == nil)
        let listing = try await offer(sub, installed: installed).verify(using: client)
        let decision = try listing.confirmed(against: listing, controller: true, acknowledged: false)
        try sub.acceptSource(decision, trusted: true, installed: installed, runningVersion: "3.0.3")
        #expect(try sub.updatedPin(for: installed) == nil)
        #expect(try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: receipt) == installed)
        #expect(throws: CartridgeError.self) { try installed.hasUpdate(next.release) }
        #expect(
            ShopGameOffer(subscription: sub, listing: item.id, updating: installed, runningVersion: "3.0.3") == nil)
        let second = try await offer(sub, installed: installed, replace: true).verify(using: client)
        #expect(second.offer.replacing && second != listing)
        #expect(throws: ShopSourceError.self) {
            try second.confirmed(against: listing, controller: true, acknowledged: true)
        }
        let approved = try second.confirmed(against: second, controller: true, acknowledged: false)
        var installer = GitHubInstaller(
            client: client, personal: f.personal, games: [], controllers: f.catalog,
            teleOSVersion: "3.0.3")
        installer.transfer = try f.installer(next.release).transfer
        return try Installation(
            fixture: f, original: installed, replacement: next.release, sub: sub,
            installer: installer, approval: approved)
    }

    @Test(arguments: [false, true])
    func recoverInterruptionsOnEachSideOfReceiptCommit(_ receiptWritten: Bool) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let task = try await installation(f)
        let prior = try #require(task.original.receipt)
        let save = "MySaves/studio.stars/progress.json"
        let stats = "stats/studio.stars"
        try f.write("slot data", save, under: f.personal)
        try f.write("280", stats, under: f.personal)
        let result = try await task.install()
        let backup = try #require(result.backup)
        #expect(result.moved && result.folder.path == task.original.folder.path)
        let current = try InstalledPackage(folder: result.folder, kind: .game, receipt: result.receipt)
        #expect(current.version == "2" && current.itemID == task.original.itemID)
        #expect(current.source.slug == successor.name && current.pin?.subdirectory == nil)
        #expect(
            current.pin?.shopKey == prior.pin?.shopKey && current.pin?.commit == task.replacement.revision.commit)
        #expect(try InstalledPackage(folder: backup, kind: .game, receipt: prior).version == "1")
        let durable = receiptWritten ? result.receipt : prior
        try ShopMoveJournal.recover(personal: f.personal, receipts: [task.original.id: durable])
        try ShopMoveJournal.recover(personal: f.personal, receipts: [task.original.id: durable])
        let after = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: durable)
        #expect(after.version == (receiptWritten ? "2" : "1"))
        #expect(after.pin == durable.pin)
        #expect(try String(contentsOf: f.personal.appendingPathComponent(save)) == "slot data")
        #expect(try String(contentsOf: f.personal.appendingPathComponent(stats)) == "280")
    }

    @Test func keepBothTreesOnUnknownOrTamperedRecovery() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let task = try await installation(f)
        let result = try await task.install()
        #expect(throws: ShopSourceError.self) { try ShopMoveJournal.recover(personal: f.personal, receipts: [:]) }
        let prior = try #require(task.original.receipt)
        try f.write("my edit", "site/index.html", under: f.gameFolder)
        #expect(throws: ShopSourceError.self) {
            try ShopMoveJournal.recover(personal: f.personal, receipts: [task.original.id: prior])
        }
        #expect(try String(contentsOf: f.gameFolder.appendingPathComponent("site/index.html")) == "my edit")
        let backup = try #require(result.backup)
        #expect(try InstalledPackage(folder: backup, kind: .game, receipt: prior).version == "1")
    }

    @Test(arguments: ["edit", "extra", "removed", "link", "cancel", "transfer"])
    func neverReplaceModifiedOrUnapprovedGame(_ scenario: String) async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let task = try await installation(f)
        let target = f.gameFolder.appendingPathComponent("site/index.html")
        switch scenario {
        case "edit": try f.write("my local changes", "site/index.html", under: f.gameFolder)
        case "extra": try f.write("untracked", "personal.txt", under: f.gameFolder)
        case "removed": try f.fm.removeItem(at: target)
        case "link":
            try f.fm.removeItem(at: target)
            try f.fm.createSymbolicLink(
                at: target, withDestinationURL: f.checkout.appendingPathComponent("site/index.html"))
        default: break
        }
        if scenario == "transfer" {
            var broken = task.installer
            broken.transfer = { _, _, _, _ in throw ShopSourceError.stale }
            await #expect(throws: ShopSourceError.self) {
                try await broken.install(
                    task.replacement, updating: task.original, pin: task.approval.review.offer.pin,
                    migration: task.approval)
            }
        } else if scenario == "cancel" {
            actor Counter {
                var calls = 0
                func validate() throws {
                    calls += 1
                    if calls >= 2 { throw CancellationError() }
                }
            }
            let gate = Counter()
            await #expect(throws: CancellationError.self) { try await task.install { try await gate.validate() } }
            #expect(await gate.calls == 2)
        } else {
            await #expect(throws: (any Error).self) { try await task.install() }
        }
        let original = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: task.original.receipt)
        #expect(original == task.original)
        #expect(
            !f.fm.fileExists(atPath: task.installer.gamesFolder.appendingPathComponent(ShopMoveJournal.name).path))
    }

    @Test func rejectAnotherShopDirectForkAndUnknownSources() async throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let task = try await installation(f)
        let entry = task.sub.catalog.entries[0]
        let sub = task.sub
        let wrongPin = try ShopPin(shopKey: "unrelated", commit: b, subdirectory: previous.folder)
        let wrongShop = try InstallReceipt(previous.release, pin: wrongPin)
        let other = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: wrongShop)
        #expect(throws: ShopSourceError.self) { try offer(sub, installed: other, replace: true) }
        #expect(throws: ShopSourceError.self) { try offer(sub, installed: nil, replace: true) }
        let fork = game("fork/stars", version: "1", folder: "Games/Stars", repository: 83, sha: b)
        let copy = try InstallReceipt(fork.release, pin: task.original.pin)
        let independent = try InstalledPackage(folder: f.gameFolder, kind: .game, receipt: copy)
        #expect(throws: ShopSourceError.self) { try offer(sub, installed: independent, replace: true) }
        let direct = try InstalledPackage(folder: f.checkout, kind: .game)
        #expect(throws: ShopSourceError.self) { try offer(sub, installed: direct, replace: true) }
        #expect(sub.catalog.installationChange(for: direct, entry: entry, shop: GameGallery.seed) == nil)
        await #expect(throws: ShopSourceError.self) {
            try await task.installer.install(
                task.replacement, updating: other, pin: task.approval.review.offer.pin, migration: task.approval)
        }
    }
}
