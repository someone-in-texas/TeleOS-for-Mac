import Foundation
import Testing

@testable import CartridgeKit

struct ShopSourceMovesTests {
    let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    var shops: URL { base.appendingPathComponent("Shops", isDirectory: true) }
    let a = String(repeating: "a", count: 40)
    let b = String(repeating: "b", count: 40)
    let c = String(repeating: "c", count: 40)

    struct Vectors: Decodable {
        struct Example: Decodable {
            let shop, xml, second: String
            let invalid: [[String]]
        }
        struct Gallery: Decodable {
            struct Record: Decodable {
                let version, commit, manifest: String
                let listing, review: [String: String]
                let placements: Int
            }
            let id, companion: String
            let previous, conflict: Record
        }
        let independent: Example
        let gallery: Gallery
    }

    var fixtures: Vectors {
        get throws {
            let data = try Data(contentsOf: base.appendingPathComponent("Tests/Fixtures/source-moves.json"))
            return try JSONDecoder().decode(Vectors.self, from: data)
        }
    }

    @Test func sharedContractRejectionsAndBounds() throws {
        let example = try fixtures.independent
        func read(_ xml: String) throws -> ShopSourceMoves {
            try ShopSourceMoves(Data(xml.utf8), shop: example.shop)
        }
        let valid = try read(example.xml)
        let label = example.xml.replacingOccurrences(of: "Stars moved", with: "The label xmlns=Stars moved")
        #expect(try read("\u{feff}" + label).preserves(valid))
        for mark in ["\u{00a0}", "\u{0085}", "\u{200b}", "\u{feff}"] {
            let mixed = example.xml.replacingOccurrences(of: "<from ", with: mark + "<from ")
            #expect(throws: ShopSourceError.self) { try read(mixed) }
        }
        for parts in example.invalid {
            let range = try #require(example.xml.range(of: parts[1]))
            let bad = example.xml.replacingCharacters(in: range, with: parts[2])
            #expect(throws: ShopSourceError.self, "\(parts[0])") { try read(bad) }
        }
        let chained = example.xml.replacingOccurrences(
            of: "</sourceMoves>", with: example.second + "</sourceMoves>")
        #expect(try read(chained).preserves(valid))
        #expect(try !valid.preserves(read(chained)))
        #expect(try read(chained).paths["studio.stars"]?.count == 2)
        let cycle = chained.replacingOccurrences(
            of: #"second/studio" owner="12" repository="33" subdirectory="Star Game"#,
            with: #"studio/old" owner="11" repository="31" subdirectory="Games/Stars"#)
        for xml in [
            "", example.xml + String(repeating: " ", count: 65_536), cycle,
            chained.replacingOccurrences(of: example.second, with: example.second + example.second),
        ] {
            #expect(throws: ShopSourceError.self) { try read(xml) }
        }
        func path(_ count: Int, distinct: Bool) -> String {
            let rows = (0..<count).map { n in
                let i = distinct ? 2 * n : n
                return """
                    <move id="studio.game\(distinct ? n : 0)" kind="cartridge">
                      <from url="https://github.com/user/r\(i)" owner="1" repository="\(i + 1)"/>
                      <to url="https://github.com/user/r\(i + 1)" owner="1" repository="\(i + 2)"/>
                    </move>
                    """
            }
            return #"<sourceMoves format="1" shop="studio.shop">"# + rows.joined() + "</sourceMoves>"
        }
        #expect(try read(path(8, distinct: false)).paths.count == 1)
        #expect(try read(path(128, distinct: true)).paths.count == 128)
        #expect(throws: ShopSourceError.self) { try read(path(9, distinct: false)) }
        #expect(throws: ShopSourceError.self) { try read(path(129, distinct: true)) }
    }

    func revision(_ commit: String, official: Bool = false) throws -> ShopRevision {
        let sample = GameGallery.seed
        return try ShopRevision(
            ownerID: official ? sample.ownerID : 1, repositoryID: official ? sample.repositoryID : 2,
            revision: GitRevision(
                source: official ? sample.revision.source : GitHubSource("https://github.com/studio/shop"),
                branch: "main", commit: commit))
    }

    func attach(_ entry: ShopEntry, to catalog: inout ShopCatalog, version: String = "2") throws {
        let id = try #require(entry.packageID)
        let commit = try #require(entry.commit)
        let identity = try #require(entry.identity)
        guard case .repository(let repo) = entry.source else { throw ShopSourceError.invalid }
        let xml = """
            <cartridge schema="1" id="\(id)"><title>Test game</title><version>\(version)</version>
            <runtime type="web"/></cartridge>
            """
        let input = ShopResources.Preview(blobs: ["cartridge.xml": Data(xml.utf8)], html: ["index.html"])
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: input))
        let release = try GitHubRelease(
            repositoryID: identity.repository, ownerID: identity.owner,
            revision: GitRevision(source: repo, branch: "main", commit: commit), info: package.info)
        try catalog.attach(package, release: release, to: entry.id)
    }

    func legacy(_ record: ShopSubscription.Record) throws -> ShopSubscription.Record {
        var fields = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        var history = try #require(fields["history"] as? [String: [String: Any]])
        for key in history.keys { history[key]?["identity"] = nil }
        fields["history"] = history
        fields["sourceHistory"] = nil
        return try JSONDecoder().decode(
            ShopSubscription.Record.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test func previousReaderAlreadyStoredTheDestinationWithoutACompanion() throws {
        let snapshot = try GameGallery.bundled(in: shops)
        let record = try legacy(snapshot.record)
        #expect(!record.hasSourceHistory)
        #expect(throws: CartridgeError.self) { try record.restoring(snapshot.catalog) }
        let reopened = try #require(try GameGallery.restore(record, in: shops))
        let recovered = try record.recovering(snapshot.catalog, reviewed: GameGallery.seed)
        for shop in [reopened, recovered] {
            #expect(shop.catalog.pendingSources.isEmpty)
            #expect(shop.record.history == snapshot.record.history)
            #expect(shop.record.sourceHistory == snapshot.record.sourceHistory)
            #expect(shop.arrivals.map(\.id) == snapshot.arrivals.map(\.id))
            let saved = try shop.record.restoring(snapshot.catalog)
            #expect(saved.record.sourceHistory == shop.record.sourceHistory)
        }
        var fields = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot.record)) as? [String: Any])
        fields["sourceHistory"] = nil
        func read() throws -> ShopSubscription.Record {
            try JSONDecoder().decode(
                ShopSubscription.Record.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        #expect(throws: CartridgeError.self) { try GameGallery.restore(read(), in: shops) }
        fields = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        var rows = try #require(fields["history"] as? [String: [String: Any]])
        let item = try #require(snapshot.catalog.entries.first)
        rows[item.sourceKey]?["pin"] = a
        fields["history"] = rows
        #expect(throws: CartridgeError.self) { try GameGallery.restore(read(), in: shops) }
        rows[item.sourceKey] = nil
        fields["history"] = rows
        #expect(throws: CartridgeError.self) { try GameGallery.restore(read(), in: shops) }
    }

    @Test func realPreMoveRecordRejectsUndeclaredCatalogAndRecoversWithoutCache() async throws {
        let vectors = try fixtures.gallery
        let snapshots = try GameGallery.archive(in: shops)
        let previous = vectors.previous
        func catalog(_ example: Vectors.Gallery.Record) throws -> ShopCatalog {
            let historical = try #require(snapshots.first { $0.commit == example.commit })
            let catalog = try GameGallery.previous(historical, in: shops)
            #expect(catalog.manifestDigest == example.manifest && catalog.version == example.version)
            let entry = try #require(catalog.entries.first { $0.packageID == example.listing["id"] })
            #expect(catalog.collections.filter { $0.members.contains(entry.id) }.count == example.placements)
            #expect(
                entry.commit == example.listing["commit"] && entry.subdirectory == example.listing["subdirectory"])
            return catalog
        }
        var original = try catalog(previous)
        let originalEntry = try #require(original.entries.first { $0.packageID == previous.listing["id"] })
        let manifest = try Data(contentsOf: base.appendingPathComponent("Tests/Fixtures/SourceMoves/previous.xml"))
        let cover = try Data(
            contentsOf: shops.appendingPathComponent("Orbit Arcade/packages/Orbit Relay/orbit.jpg"))
        let files = ShopResources.Preview(
            blobs: ["cartridge.xml": manifest, "cover.jpg": cover],
            html: ["site/index.html", "site/flight-log.html"])
        let package = try ShopPackage(kind: .game, in: ShopResources(preview: files))
        #expect(package.info.digest == previous.review["manifest"] && package.info.version == "4.0.1")
        let release = try GitHubRelease(
            repositoryID: 1_502_522_050, ownerID: 225_304_264,
            revision: GitRevision(
                source: GitHubSource(previous.listing["url"]!), branch: "main",
                commit: previous.review["commit"]!), info: package.info)
        try original.attach(package, release: release, to: originalEntry.id)
        let originalSub = try ShopSubscription(original, reviewed: revision(previous.commit, official: true))
        let saved = try legacy(originalSub.record)
        #expect(saved.history[originalEntry.sourceKey]?.review == InstallReceipt(release))
        var wishes = ShopWishlist()
        let wished = try #require(original.entries.first { $0.id == originalEntry.id })
        try wishes.toggle(wished, in: originalSub, title: "Comet Run")
        var restored = try #require(try GameGallery.restore(saved, in: shops))

        var conflict = try catalog(vectors.conflict)
        for entry in saved.changedPins(in: conflict) { try attach(entry, to: &conflict) }
        let next = try revision(vectors.conflict.commit, official: true)
        #expect(throws: CartridgeError.self) { try restored.refresh(conflict, reviewed: next) }
        #expect(throws: CartridgeError.self) { try saved.recovering(conflict, reviewed: next) }
        #expect(restored.catalog.version == "1.2.0")

        // A player may have seen the proposal in 3.0.3 and left it pending.
        // Recover the earlier destination pin with no cache, then check the new catalog.
        let priorSeed = try #require(snapshots.first { $0.commit == "2407e531487d76bbfc8cee7fada546aef78aec62" })
        let priorRevision = try revision(priorSeed.commit, official: true)
        var priorCatalog = try GameGallery.previous(priorSeed, in: shops)
        // A pin shared by both catalogs must resolve to identical package bytes.
        for entry in saved.changedPins(in: priorCatalog) { try attach(entry, to: &priorCatalog) }
        let proposed = try saved.recovering(priorCatalog, reviewed: priorRevision)
        let retained = try #require(try GameGallery.restore(proposed.record, in: shops))
        let earlierMove = try #require(retained.catalog.pendingSources.first)
        #expect(earlierMove.destinationPin == "91a4250f5a5adeff37ee7ddf550b48f5dfb5940d")
        var current = try GameGallery.bundled(in: shops).catalog
        #expect(current.pendingSources.isEmpty)
        #expect(current.moves?.bytes == Data(vectors.companion.utf8))
        #expect(saved.changedPins(in: current).count == 4)
        #expect(throws: CartridgeError.self) { try restored.refresh(current, reviewed: GameGallery.seed) }
        for entry in saved.changedPins(in: current) { try attach(entry, to: &current) }
        #expect(try restored.refresh(current, reviewed: GameGallery.seed))
        let missing = try saved.recovering(current, reviewed: GameGallery.seed)
        let carried = try retained.record.recovering(current, reviewed: GameGallery.seed)
        let recovered = try #require(try GameGallery.restore(carried.record, in: shops))
        #expect(recovered.catalog.pendingSources == missing.catalog.pendingSources)
        let observations = recovered.record.sourceHistory?.observed?[earlierMove.to.key]
        #expect(observations?.compactMap(\.pin) == [earlierMove.destinationPin])
        #expect(restored.catalog.pendingSources == missing.catalog.pendingSources)
        #expect(restored.catalog.pendingSources.count == 1)
        let move = try #require(missing.catalog.pendingSources.first)
        #expect(move.from.identity.repository == 1_502_522_050 && move.previousReview == InstallReceipt(release))
        #expect(move.to.identity.repository == 1_514_345_102 && move.sameOwner)
        #expect(
            move.previousPin == previous.review["commit"]
                && move.destinationPin == CometRelease.bundled.commit)
        #expect(move.to.subdirectory == nil && move.from.subdirectory == "Cartridges/CometRun")
        #expect(restored.arrivals.isEmpty && missing.arrivals.isEmpty)
        #expect(missing.record.trustKey == saved.trustKey && missing.record.trustedByDefault)
        let folder = try UpdateFixture()
        defer { folder.finish() }
        let store = ShopLibrary(personal: folder.personal, cache: folder.root.appendingPathComponent("Absent"))
        let registry = folder.personal.appendingPathComponent("MyShops/Subscriptions/Catalogs.json")
        try store.save([ShopRegistration(missing)])
        let protected = try Data(contentsOf: registry)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([ShopRegistration].self, from: protected)
        }
        // Stripping the registry wrapper must not turn a proposal into an ordinary subscription.
        try JSONEncoder().encode([ShopRegistration(missing)]).write(to: registry)
        #expect(throws: ShopSourceError.self) { try store.registrations() }
        try protected.write(to: registry)
        let record = try #require(try store.registrations().first?.record)
        var reopened = try #require(try GameGallery.restore(record, in: shops))
        #expect(reopened.catalog.pendingSources == [move])
        #expect(try !reopened.refresh(current, reviewed: GameGallery.seed))
        for entry in reopened.catalog.entries {
            if entry.packageID == move.id {
                #expect(throws: ShopSourceError.self) { try reopened.pin(for: entry) }
                #expect(wishes.contains(entry, in: reopened))
                #expect(wishes.match(wishes.items[0], in: reopened)?.id == entry.id)
                #expect(wishes.matches(in: reopened)[wishes.items[0].id]?.id == entry.id)
            } else {
                #expect(try reopened.pin(for: entry)?.commit == entry.commit)
            }
        }

        // Finish with the original published package bytes on both sides,
        // including the destination's game-defined Universal Saves validator.
        let destination = try Data(
            contentsOf: base.appendingPathComponent("Tests/Fixtures/SourceMoves/destination-5.1.xml"))
        let validator = try Data(contentsOf: base.appendingPathComponent("Tests/Saves/fixtures/pilot-v1.json"))
        let inputs = ShopResources.Preview(
            blobs: ["cartridge.xml": destination, "cover.jpg": cover, "site/validators/pilot-v1.json": validator],
            html: ["site/index.html", "site/flight-log.html"])
        let nextPackage = try ShopPackage(kind: .game, in: ShopResources(preview: inputs))
        #expect(
            nextPackage.info.digest == "08c49bf672221590ae6a234ffc0e29552dca11b327e987d6c919d4877f1e7ce3"
                && nextPackage.info.version == CometRelease.bundled.version)
        func remote(_ endpoint: ShopEndpoint, _ pin: String, _ bytes: Data) -> Remote {
            Remote(
                name: endpoint.source.slug, owner: endpoint.identity.owner, repo: endpoint.identity.repository,
                sha: pin, folder: endpoint.subdirectory, manifest: bytes, page: Data("Game".utf8))
        }
        let from = remote(move.from, move.previousPin, manifest)
        let to = remote(move.to, move.destinationPin, destination)
        func review(_ subscription: inout ShopSubscription) throws -> ShopSourceOffer {
            try subscription.attach(nextPackage, release: to.release, to: move.newEntryID)
            return try ShopSourceOffer(
                subscription: subscription, listing: move.newEntryID, trusted: subscription.record.trustedByDefault,
                installed: nil, replacing: false, runningVersion: "3.0.3")
        }
        // Exhaust the public quota between preview and the independent acceptance check.
        let pending = try review(&reopened)
        _ = try await pending.verify(using: mock(from, to))
        let limited = GitHubClient(read: { request, _ in
            guard let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)
            else { throw URLError(.badServerResponse) }
            try GitHubClient.checkStatus(response)
            return Data()
        })
        await #expect(throws: CartridgeError.self) { try await pending.verify(using: limited) }
        #expect(try Data(contentsOf: registry) == protected)
        let offline = try #require(try store.registrations().first?.record)
        #expect(offline == record)
        reopened = try #require(try GameGallery.restore(offline, in: shops))
        #expect(reopened.catalog.pendingSources == [move])
        for entry in reopened.catalog.entries where entry.packageID != move.id {
            #expect(try reopened.pin(for: entry)?.commit == entry.commit)
        }
        // After the limit resets, review the restored pins from the beginning.
        let offer = try review(&reopened)
        let first = try await offer.verify(using: mock(from, to))
        let verified = try await offer.verify(using: mock(from, to))
        #expect(first.offer.allowsController && first.previous == release)
        let approval = try first.confirmed(against: verified, controller: true, acknowledged: false)
        try reopened.acceptSource(approval, trusted: true, installed: nil, runningVersion: "3.0.3")
        try store.save([ShopRegistration(reopened)])
        let accepted = try #require(try store.registrations().first?.record)
        var final = try #require(try GameGallery.restore(accepted, in: shops))
        #expect(final.catalog.pendingSources.isEmpty && final.arrivals.isEmpty)
        #expect(try !final.refresh(current, reviewed: GameGallery.seed))
        let entry = try #require(final.catalog.entries.first { $0.id == move.newEntryID })
        #expect(wishes.contains(entry, in: final))
        #expect(try final.pin(for: entry)?.commit == move.destinationPin)
    }

    func shop(
        _ f: UpdateFixture, _ version: String, _ endpoint: String, _ moves: String? = nil,
        pin: String? = nil, access: String = ""
    ) throws -> ShopCatalog {
        let point = try XMLDocument(xmlString: "<point \(endpoint)/>").rootElement()!
        func attr(_ name: String) -> String { point.attribute(forName: name)?.stringValue ?? "" }
        let folder = attr("subdirectory")
        let xml = """
            <shop format="1"><id>studio.shop</id><name>Test shop</name><version>\(version)</version>
            <publisher>Studio</publisher><description>Tests</description><updatePolicy>version</updatePolicy>
            <collection name="New"><cartridge id="studio.stars">
            <repository>\(attr("url"))</repository><identity owner="\(attr("owner"))" repository="\(attr("repository"))"/>
            <commit>\(pin ?? a)</commit>\(folder.isEmpty ? "" : "<subdirectory>\(folder)</subdirectory>")\(access)
            </cartridge></collection></shop>
            """
        try f.write(xml, ShopCatalog.manifest)
        let file = f.checkout.appendingPathComponent(ShopSourceMoves.filename)
        if let moves {
            try f.write(moves, ShopSourceMoves.filename)
        } else if f.fm.fileExists(atPath: file.path) {
            try f.fm.removeItem(at: file)
        }
        return try ShopCatalog(at: f.checkout)
    }
    let old = #"url="https://github.com/studio/old" owner="11" repository="31" subdirectory="Games/Stars""#
    let middle = #"url="https://github.com/studio/stars" owner="11" repository="32""#
    let end = #"url="https://github.com/second/studio" owner="12" repository="33" subdirectory="Star Game""#

    @Test func skipTwoMovesAndNeverTrustMissingOrForgedEvidence() throws {
        let f = try UpdateFixture()
        defer { f.finish() }
        let example = try fixtures.independent
        let route = example.xml.replacingOccurrences(of: "</sourceMoves>", with: example.second + "</sourceMoves>")
        let start = try shop(f, "1", old, pin: b)
        var subscription = try ShopSubscription(start, reviewed: revision(a))
        let next = try shop(f, "2", middle, example.xml)
        #expect(throws: CartridgeError.self) { try ShopSubscription(next) }
        #expect(throws: ShopSourceError.self) {
            try legacy(subscription.record).recovering(next, reviewed: revision(b))
        }
        let forged = example.xml.replacingOccurrences(of: #"repository="31""#, with: #"repository="99""#)
        let altered = try shop(f, "2", middle, forged)
        #expect(throws: ShopSourceError.self) { try subscription.refresh(altered, reviewed: revision(b)) }
        #expect(throws: ShopSourceError.self) { try subscription.refresh(next, reviewed: revision(a)) }
        #expect(throws: ShopSourceError.self) { try shop(f, "2", old, example.xml) }
        let latest = try shop(f, "3", end, route, pin: c)
        let skipped = try subscription.record.recovering(latest, reviewed: revision(c))
        #expect(try subscription.refresh(next, reviewed: revision(b)))
        let pending = try #require(subscription.catalog.pendingSources.first)
        #expect(pending.sameOwner && pending.steps.count == 1)
        let lost = try shop(f, "3", middle)
        #expect(throws: ShopSourceError.self) { try subscription.refresh(lost, reviewed: revision(c)) }
        #expect(throws: CartridgeError.self) { try subscription.record.restoring(lost) }
        #expect(try subscription.refresh(latest, reviewed: revision(c)))
        #expect(subscription.catalog.pendingSources == skipped.catalog.pendingSources)
        let change = try #require(skipped.catalog.pendingSources.first)
        #expect(!change.sameOwner && change.steps.count == 2)
        #expect(change.from.subdirectory == "Games/Stars" && change.to.subdirectory == "Star Game")
        #expect(subscription.catalog.sourceHistory?.retired.count == 1)
        #expect(subscription.catalog.sourceHistory?.skipped.count == 1)
        #expect(skipped.catalog.sourceHistory?.skipped.isEmpty == true)
        let reopened = try subscription.record.restoring(latest)
        #expect(reopened.catalog.pendingSources == [change])
        let middleKey = change.steps[0].to.key
        #expect(reopened.catalog.change(latest.entries[0], from: middleKey) == nil)
        var forgedHistory = try #require(reopened.catalog.sourceHistory)
        forgedHistory.retired[middleKey] = forgedHistory.skipped.removeValue(forKey: middleKey)
        #expect(throws: ShopSourceError.self) {
            try forgedHistory.validate(shop: reopened.catalog.id, records: reopened.catalog.history)
        }
    }
}
