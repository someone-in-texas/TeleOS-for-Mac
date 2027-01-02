#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    private static func checkLibraryUpdatePreferences(
        _ c: Console, direct: UpdateInventory, installed: GitHubRelease, next: GitHubRelease, pin: ShopPin,
        observations: [String: UpdateObservation]
    ) throws {
        let suite = "TeleOS.LibraryUpdates." + UUID().uuidString
        guard c.testing, let defaults = UserDefaults(suiteName: suite), let item = direct.packages.first else {
            throw CartridgeError("Expected a disposable library and update settings")
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let portable = c.personal.appendingPathComponent("Portable")
        let linked = c.personal.appendingPathComponent("Linked")
        for root in [portable, linked] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        }
        // An unpinned notice has the same fields as 1.9.1. Build a legacy
        // snapshot with an observed tag, a hidden release and a muted package.
        let fixture = SoftwareUpdates(defaults: defaults, personal: c.personal)
        fixture.replace(with: direct)
        try fixture.record(next, for: item)
        fixture.toggleVersion(item)
        fixture.toggleMute(item)
        let seed = LibraryUpdatePreferences(defaults: defaults, personal: c.personal)
        for name in ["githubAvailable", "githubReminders"] {
            guard let data = defaults.data(forKey: seed.key(name)) else {
                throw CartridgeError("Missing legacy settings fixture")
            }
            defaults.set(data, forKey: name)
        }
        defaults.set(try JSONEncoder().encode(observations), forKey: "githubObservations")
        let receipt = InstallReceipt(installed)
        let original = try JSONEncoder().encode([item.id: receipt])
        let checked = Date(timeIntervalSinceReferenceDate: 50)
        defaults.set(original, forKey: "githubReceipts")
        defaults.set(checked, forKey: "githubLastChecked")
        defaults.set([item.id: portable.path], forKey: "githubRecovery")

        let first = SoftwareUpdates(defaults: defaults, personal: portable)
        first.replace(with: direct)
        var portableRecords = LibraryUpdatePreferences(defaults: defaults, personal: portable)
        try require(
            portableRecords.receipts?[item.id] == receipt && first.muted(item) && first.hidden(item)
                && first.backup(item)?.path == portable.path && first.lastCheck == checked
                && defaults.data(forKey: portableRecords.key("githubObservations"))
                    == defaults.data(forKey: "githubObservations"),
            "The first library lost existing update records during migration")
        let second = SoftwareUpdates(defaults: defaults, personal: linked)
        second.replace(with: direct)
        var linkedRecords = LibraryUpdatePreferences(defaults: defaults, personal: linked)
        try require(
            linkedRecords.receipts?.isEmpty == true && !second.muted(item) && second.version(item) == nil
                && second.backup(item) == nil && second.lastCheck == nil
                && defaults.object(forKey: linkedRecords.key("githubObservations")) == nil,
            "A second library inherited the first library’s history")
        try second.record(next, for: item)
        try require(second.count == 1, "A hidden release in another library suppressed a new reminder")
        second.unavailable(item, error: GitHubUnavailable())
        let resumed = SoftwareUpdates(defaults: defaults, personal: portable)
        resumed.replace(with: direct)
        try require(resumed.hidden(item) && resumed.muted(item), "Another library erased a saved reminder")

        let curated = InstallReceipt(installed, pin: pin)
        let independent = InstallReceipt(next)
        try require(
            portableRecords.store(curated, for: item.id) && linkedRecords.store(independent, for: item.id),
            "Missing install records")
        let reopened = LibraryUpdatePreferences(defaults: defaults, personal: portable.appendingPathComponent("."))
        let other = LibraryUpdatePreferences(defaults: defaults, personal: linked)
        let installedGame = try InstalledPackage(
            folder: item.folder, kind: item.kind, receipt: reopened.receipts?[item.id])
        try require(
            installedGame.pin == pin && other.receipts?[item.id] == independent
                && defaults.data(forKey: "githubReceipts") == original,
            "A second installation of the same ID changed the original channel or legacy records")

        let registry = portableRecords.key("githubReceipts")
        guard let bytes = defaults.data(forKey: registry),
            var ledger = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            var records = ledger["records"] as? [String: [String: Any]],
            records[item.id]?.removeValue(forKey: "pin") != nil
        else { throw CartridgeError("Missing pinned ledger fixture") }
        ledger["records"] = records
        let stripped = try JSONSerialization.data(withJSONObject: ledger)
        defaults.set(stripped, forKey: registry)
        let damaged = SoftwareUpdates(defaults: defaults, personal: portable)
        damaged.replace(with: direct)
        try require(
            !damaged.receiptsValid && damaged.packages.isEmpty && defaults.data(forKey: registry) == stripped,
            "A removed pin silently reverted to branch updates")
        defaults.removeObject(forKey: registry)
        try require(
            !SoftwareUpdates(defaults: defaults, personal: portable).receiptsValid
                && SoftwareUpdates(defaults: defaults, personal: linked).receiptsValid,
            "A missing registry was recreated or damaged an unrelated library")
        print(
            "PASS legacy update migration and isolated receipts, reminders, history and recovery across libraries")
    }

    private static func checkShopReminders(
        _ c: Console, game: Cartridge, direct: UpdateInventory, next: GitHubRelease
    ) throws {
        let suite = "TeleOS.UpdateChecks." + UUID().uuidString
        guard c.testing, let defaults = UserDefaults(suiteName: suite) else {
            throw CartridgeError("Expected isolated update settings")
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = c.shops
        let saved = store.shops
        let loading = store.loading
        defer {
            store.shops = saved
            store.loading = loading
        }
        let root = c.personal.appendingPathComponent("Reminder Shop")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let source = next.revision.source
        let path = "Games/Sky Lab"
        func shop(_ commit: String, gated: Bool = false) throws -> Storefront {
            let access = gated ? "<access type='account' url='https://store.example/account'/>" : ""
            let xml = """
                <shop format="1"><id>qa.arcade</id><name>Arcade</name><publisher>Tester</publisher>
                <description>Test updates</description><version>1</version><collection name="Games">
                <cartridge id="\(game.id)"><repository>\(source.url)</repository><commit>\(commit)</commit>
                <subdirectory>\(path)</subdirectory>\(access)</cartridge></collection></shop>
                """
            try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
            return try Storefront(ShopSubscription(ShopCatalog(at: root)))
        }
        let current = try shop(next.revision.commit)
        let old = try GitHubRelease(
            repositoryID: next.repositoryID, ownerID: next.ownerID,
            revision: GitRevision(
                source: source, branch: next.revision.branch, commit: String(repeating: "b", count: 40)),
            info: ReleaseInfo(kind: .game, data: Data(contentsOf: game.manifest)))
        let pin = try ShopPin(shopKey: current.id, commit: old.revision.commit, subdirectory: path)
        let key = InstalledPackage.key(.game, game.id)
        let ledger = [key: InstallReceipt(old, pin: pin), "game.qa.other": InstallReceipt(old)]
        let bytes = try JSONEncoder().encode(ledger)
        var malformed = try JSONSerialization.jsonObject(with: bytes) as? [String: [String: Any]]
        malformed?[key]?["pin"] = ["shopKey": current.id, "commit": "invalid"]
        guard let malformed else { throw CartridgeError("Missing receipt fixture") }
        let invalid = try JSONSerialization.data(withJSONObject: malformed)
        defaults.set(invalid, forKey: "githubReceipts")
        let blocked = SoftwareUpdates(defaults: defaults, personal: c.personal)
        blocked.replace(with: direct)
        try require(
            !blocked.receiptsValid && blocked.packages.isEmpty && blocked.message != nil
                && defaults.data(forKey: "githubReceipts") == invalid,
            "An unreadable pin lost installation records or switched to direct updates")

        defaults.set(bytes, forKey: "githubReceipts")
        let scope = LibraryUpdatePreferences(defaults: defaults, personal: c.personal)
        guard let records = scope.receipts, records == ledger else {
            throw CartridgeError("Missing receipt history")
        }
        let inventory = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "Test", games: [game], controllers: c.hub.catalog,
            receipts: records)
        guard let item = inventory.packages.first, item.pin == pin else {
            throw CartridgeError("Missing pinned game")
        }
        func restart() -> SoftwareUpdates {
            let updates = SoftwareUpdates(defaults: defaults, personal: c.personal)
            updates.console = c
            updates.shopsChanged()
            updates.replace(with: inventory)
            return updates
        }
        store.shops = [current]
        store.loading = false
        let first = restart()
        try first.record(next, for: item)
        try require(first.count == 1 && restart().count == 1, "A shop reminder vanished on restart")
        store.shops = []
        store.loading = true
        let waiting = restart()
        try require(waiting.count == 0, "A reminder appeared before checking its shop")
        store.shops = [current]
        store.loading = false
        waiting.shopsChanged()
        try require(waiting.count == 1, "An inventory loading before its shop discarded a valid reminder")
        store.shops = [try shop(String(repeating: "c", count: 40))]
        waiting.shopsChanged()
        do {
            try waiting.record(next, for: item)
            throw CartridgeError("A stale network result was accepted after repinning")
        } catch is CancellationError {}
        store.shops = [current]
        let restored = restart()
        try require(waiting.display(item) == nil && restored.count == 0, "A stale pin survived on disk")
        try restored.record(next, for: item)
        store.shops = []
        restored.shopsChanged()
        store.shops = [current]
        try require(restored.count == 0 && restart().count == 0, "Removing a shop left a pending update")
        store.shops = [try shop(next.revision.commit, gated: true)]
        let tagged = try GitHubRelease(
            repositoryID: next.repositoryID, ownerID: next.ownerID, revision: next.revision, info: next.info,
            tag: PublishedTag(name: "v1.1", commit: next.revision.commit))
        try restored.record(tagged, for: item, afterAccessReview: true)
        let evidence = try JSONDecoder().decode(
            [String: UpdateObservation].self, from: defaults.data(forKey: scope.key("githubObservations")) ?? Data()
        )
        store.shops = [current]
        try require(
            evidence[key]?.applies(to: item) == true && restart().count == 0,
            "A gated check lost its tag history or allowed an update outside the shop")
        print("PASS damaged receipt protection, shop startup order, pin changes, removal and access review")
        try checkLibraryUpdatePreferences(
            c, direct: direct, installed: old, next: next, pin: pin, observations: evidence)
    }

    static func checkUpdates(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard c.testing, let window = host.window else { throw CartridgeError("Expected isolated test window") }
        let software = c.software
        let sample = try sampleGame(c)
        let url = try GitHubSource("https://github.com/example/Sky-Lab")
        let xml = try String(contentsOf: sample.manifest, encoding: .utf8)
            .replacingOccurrences(of: "</title>", with: "</title><repository>\(url.url)</repository>")
            .replacingOccurrences(of: "</version>", with: "</version><updatePolicy>version</updatePolicy>")
        try xml.write(to: sample.manifest, atomically: true, encoding: .utf8)
        let game = try Cartridge(at: sample.manifest)
        let list = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "Test", games: [game],
            controllers: c.hub.catalog, receipts: [:])
        guard let item = list.packages.first else { throw CartridgeError("Missing update candidate") }
        func release(_ version: String, minimum: String? = nil) throws -> GitHubRelease {
            var text = xml.replacingOccurrences(of: ">1.0<", with: ">\(version)<")
            if let minimum {
                text = text.replacingOccurrences(
                    of: "</version>", with: "</version><minimumTeleOSVersion>\(minimum)</minimumTeleOSVersion>")
            }
            return try GitHubRelease(
                repositoryID: 42, ownerID: 7,
                revision: GitRevision(source: url, branch: "main", commit: String(repeating: "a", count: 40)),
                info: ReleaseInfo(kind: .game, data: Data(text.utf8)))
        }
        let next = try release("1.1")
        try checkShopReminders(c, game: game, direct: list, next: next)
        try require(software.consoleAutomatic && !software.automatic && !software.automaticShops
            && !software.useLogin && software.count == 0, "Only console checks should start on")
        try require(c.updateChoices.prefix(4).map(\.id) == ["checkNow", "consoleChecks", "automatic", "login"],
            "Check preferences must stay together")
        software.replace(with: list)
        try software.record(try release("1.0.0+draft"), for: item)
        try require(software.count == 0 && item.updatePolicy == .version, "Same version raised a badge")
        let future = "9999.1"
        try software.record(try release("1.1", minimum: future), for: item)
        let locked = SoftwareUpdates(defaults: c.defaults, personal: c.personal)
        locked.replace(with: list)
        let action = c.packageActions(for: item.id).first { $0.id == "install" }
        try require(
            locked.count == 1 && locked.requiredUpgrade(item) == future && locked.status(item).contains("1.1")
                && locked.status(item).contains(future) && action?.enabled == false
                && action?.title.contains(future) == true,
            "An incompatible update disappeared, lost its requirement or enabled installation")
        let comparable = (try? PackageVersion(Resources.version)) != nil
        try software.record(try release("1.1", minimum: comparable ? Resources.version : "0"), for: item)
        try require(
            software.requiredUpgrade(item) == (comparable ? nil : "0"),
            "The running TeleOS version was compared incorrectly")
        try software.record(next, for: item)
        try require(
            software.count == 1 && software.badge == "1 update" && software.requiredUpgrade(item) == nil,
            "A compatible update lost its reminder or kept an old requirement")
        print("PASS minimum TeleOS version survives restart and blocks only incompatible updates")
        c.hub.releaseInputs()
        c.home()
        try await pause(0.2)
        try capture(host.homeView, "update-badge")
        c.present(.settings)
        c.chooseCategory(.updates, enter: true)
        func choose(_ id: String) throws {
            guard let row = c.choices.firstIndex(where: { $0.id == id }) else {
                throw CartridgeError("Missing " + id)
            }
            c.row = row
            c.handle(.select)
        }
        try await pause(0.2)
        try capture(host.homeView, "settings-updates")
        try choose("updates")
        try await pause(0.2)
        try capture(host.homeView, "updates")
        try choose(item.id)
        try await pause(0.2)
        try capture(host.homeView, "update-item")
        try require(c.panel?.captureLabel == "Updates", "A settings screenshot leaked the selected package")
        try choose("hide")
        try require(software.count == 0 && software.hidden(item), "A hidden version still appears")
        let restored = SoftwareUpdates(defaults: c.defaults, personal: c.personal)
        restored.replace(with: list)
        try restored.record(try release("1.1.0+docs"), for: item)
        try require(restored.count == 0 && restored.hidden(item), "Hidden version lost on restart")
        let newer = try release("1.2")
        try software.record(newer, for: item)
        try require(software.count == 1, "A later release stayed hidden")
        try choose("mute")
        try software.record(try release("1.3"), for: item)
        try require(
            software.count == 0 && software.muted(item) && software.version(item) != nil,
            "Mute removed the manual listing")
        try choose("mute")
        try require(software.count == 1, "Could not restore reminders")
        c.usingPad = true
        c.row = 0
        c.handle(.select, fromController: true)
        try require(
            !c.canInstall && !software.reviewing && window.attachedSheet == nil, "Controller opened installer")
        c.usingPad = false
        c.displayMode(fullscreen: true)
        try require(!c.canInstall && !c.choices[0].enabled, "Fullscreen allowed installation")
        c.displayMode(fullscreen: false)
        try require(c.canInstall, "Couldn’t review a package on desktop")
        let review = RepositoryReview(newer, updating: item)
        try require(
            !review.accept.isEnabled && review.address.stringValue == url.url, "Install enabled before URL review")
        review.consent.performClick(nil)
        try require(review.accept.isEnabled, "Checkbox didn't enable install")
        review.consent.performClick(nil)
        try require(!review.accept.isEnabled, "Revoked consent left the button enabled")
        software.fixture = newer
        func button(_ name: String, _ view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let b = view as? NSButton, b.title == name { return b }
            for sub in view.subviews { if let b = button(name, sub) { return b } }
            return nil
        }
        try choose("install")
        try await wait("review sheet after GitHub lookup") {
            button("Install Update", window.attachedSheet?.contentView) != nil
        }
        guard let sheet = window.attachedSheet, let view = sheet.contentView,
            let install = button("Install Update", view)
        else {
            throw CartridgeError("Missing URL review sheet")
        }
        try require(!install.isEnabled && !host.canCapture, "Bypassed consent or captured sensitive sheet")
        c.handle(.home, fromController: true)
        try require(
            window.attachedSheet === sheet && c.panel?.captureLabel == "Updates", "Pad navigated under review")
        try await pause(0.25)
        try capture(view, "review-source")
        window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        try await wait("cancelled review") { !software.reviewing }
        try require(!c.installing && software.count == 1, "Cancellation changed installation")
        software.unavailable(item, error: GitHubUnavailable())
        try require(
            software.count == 0 && software.status(item) == "Local copy", "Private source treated as failure")
        c.handle(.back)
        try require(c.choices[c.row].id == item.id, "Return from update detail lost focus")
        c.handle(.back)
        try require(c.choices[c.row].id == "updates", "Return to Settings lost focus")
        c.home()
        let stableXML = xml.replacingOccurrences(of: ">version<", with: ">release<")
        try stableXML.write(to: sample.manifest, atomically: true, encoding: .utf8)
        let stableList = try UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "Test", games: [Cartridge(at: sample.manifest)],
            controllers: c.hub.catalog, receipts: [:])
        guard let stable = stableList.packages.first else { throw CartridgeError("Missing release fixture") }
        func tagged(_ letter: Character) throws -> GitHubRelease {
            let commit = String(repeating: letter, count: 40)
            let data = Data(stableXML.replacingOccurrences(of: ">1.0<", with: ">1.4.1<").utf8)
            return try GitHubRelease(
                repositoryID: 42, ownerID: 7, revision: GitRevision(source: url, branch: "main", commit: commit),
                info: ReleaseInfo(kind: .game, data: data), tag: PublishedTag(name: "v1.4.1", commit: commit))
        }
        software.replace(with: stableList)
        let shown = try tagged("b")
        try software.record(shown, for: stable)
        try require(software.count == 1 && stable.updatePolicy == .release, "Missing release alert")
        let changed = RepositoryReview(shown, updating: item)
        try require(
            changed.consent.title.contains("new update policy") && !changed.accept.isEnabled,
            "Update policy changed without consent")
        c.present(.updateItem(stable.id))
        software.fixture = shown
        try choose("install")
        try await wait("published release review") {
            button("Install Update", window.attachedSheet?.contentView) != nil
        }
        guard let tagSheet = window.attachedSheet, let tagView = tagSheet.contentView else {
            throw CartridgeError("Missing published release review")
        }
        try await pause(0.25)
        try capture(tagView, "review-release")
        window.endSheet(tagSheet, returnCode: .alertSecondButtonReturn)
        try await wait("cancelled release review") { !software.reviewing }
        software.fixture = try tagged("c")
        try choose("install")
        try await wait("rejected moved release tag") { !software.reviewing && software.count == 0 }
        try require(
            !c.installing && software.detail(stable)?.contains("moved") == true && window.attachedSheet == nil,
            "A moved tag remained installable")
        try await pause(0.2)
        try capture(host.homeView, "moved-release")
        print("PASS normalized versions, review of update policy change and invalidation of moved release")
        c.home()
        software.fixture = newer
        func editor(_ view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let field = editor(sub) { return field } }
            return nil
        }
        func chooseGitHub(_ action: String) async throws {
            try await wait("local or GitHub") { button("From GitHub…", window.attachedSheet?.contentView) != nil }
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            try await wait("source field") { button("Check Repository", window.attachedSheet?.contentView) != nil }
            guard let sheet = window.attachedSheet, let entry = editor(sheet.contentView) else {
                throw CartridgeError("Missing URL field")
            }
            entry.stringValue = url.url
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            try await wait("consent for " + action) { button(action, window.attachedSheet?.contentView) != nil }
            guard let review = window.attachedSheet else { throw CartridgeError("Missing confirmation") }
            try require(
                software.reviewing && button(action, review.contentView)?.isEnabled == false,
                "Lost consent gate during import")
            window.endSheet(review, returnCode: .alertSecondButtonReturn)
            try await wait("returned from picker") { !software.reviewing }
        }
        c.chooseCartridge()
        guard case .addGame = c.panel else { throw CartridgeError("Missing game source choices") }
        c.handle(.down)
        c.handle(.select)
        try await chooseGitHub("Install Game")
        c.present(.controllerTypes)
        let profile = try Data(
            contentsOf: Resources.project.appendingPathComponent("Examples/Controllers/Arcade Stick/Controller.xml")
        )
        software.fixture = try GitHubRelease(
            repositoryID: 42, ownerID: 7, revision: newer.revision,
            info: ReleaseInfo(kind: .controller, data: profile))
        c.chooseController()
        try await chooseGitHub("Import Controller")
        c.home()
        let plist = try Data(contentsOf: Resources.project.appendingPathComponent("Resources/Info.plist"))
        let os = try GitHubRelease(
            repositoryID: 42, ownerID: 7, revision: newer.revision, info: ReleaseInfo(kind: .system, data: plist))
        let rebuild = Task { await RepositoryReview.confirmBuild(in: window, release: os) }
        try await wait("native confirmation") {
            button("Build & Restart", window.attachedSheet?.contentView) != nil
        }
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
        try require(await rebuild.value == false, "Native confirmation default accepted a build")
        try require(
            !c.installing && !c.games.contains { $0.id == item.itemID } && c.hub.catalog.profiles.count == 2,
            "A cancelled install modified a library")
        print("PASS cancelled new game and controller imports and native rebuild confirmation")
        print(
            "PASS update badge, reminder persistence, private copies, desktop limits, URL consent and cancellation")
    }
}
#endif
