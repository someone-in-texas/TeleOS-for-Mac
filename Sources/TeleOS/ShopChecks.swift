#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func shopButton(_ name: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let b = view as? NSButton, b.title == name { return b }
        for sub in view.subviews {
            if let button = shopButton(name, in: sub) { return button }
        }
        return nil
    }

    static func shopSheet(
        _ window: NSWindow, _ name: String, _ answer: NSApplication.ModalResponse,
        timeout: Double = 8
    ) async throws {
        try await wait("shop sheet " + name, timeout: timeout) {
            shopButton(name, in: window.attachedSheet?.contentView) != nil
        }
        guard let sheet = window.attachedSheet else { throw CartridgeError("Missing review") }
        window.endSheet(sheet, returnCode: answer)
        try await wait("sheet dismissal") { window.attachedSheet !== sheet }
    }

    static func checkShops(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, let window = host.window,
            let game = c.games.first(where: { $0.id == "teleos.comet-run" })
        else {
            throw CartridgeError("Missing isolated shop test library")
        }
        let fm = FileManager.default
        let root = c.personal.appendingPathComponent("MyShops/Projects/Night Market")
        let xml = root.appendingPathComponent("TeleOS-Shop.xml")
        let id = "local.orbit-arcade.relay"
        try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: Resources.shops.appendingPathComponent("Orbit Arcade"), to: root)
        let original = try String(contentsOf: xml, encoding: .utf8)
            .replacingOccurrences(of: "<name>Orbit Arcade", with: "<name>Night Market")
            .replacingOccurrences(of: "<id>local.orbit-arcade", with: "<id>local.night-market")
        try original.write(to: xml, atomically: true, encoding: .utf8)
        let second = try Storefront(ShopSubscription(ShopCatalog(at: root)))
        store.startup()
        await store.firstLoad?.value
        guard let sample = store.shops.first(where: \.sample) else { throw CartridgeError("Missing Orbit Arcade") }
        func picture(_ name: String) async throws {
            try await pause(0.25)
            try capture(host.homeView, "shops-" + name)
        }
        try await checkShopEntry(host)
        c.openShops()
        try await checkIncludedShop(host)
        try await checkShopTrust(host)
        try await checkShopPermissions(host)
        try await checkSourceMoves(host)
        try await checkShopPresentation(host)
        store.browse(sample.id)
        store.showItem(store.focus.item)
        try await picture("example")
        store.selector()
        let gated = c.personal.appendingPathComponent("MyShops/Projects/Next Arcade")
        try fm.copyItem(at: root, to: gated)
        for path in ["Orbit Relay/cartridge.xml", "Orbit Pad/Controller.xml"] {
            let file = gated.appendingPathComponent("packages/" + path)
            let data = try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(
                    of: "<shopListing>", with: "<minimumTeleOSVersion>99.1</minimumTeleOSVersion><shopListing>")
            try data.write(to: file, atomically: true, encoding: .utf8)
        }
        let future = try Storefront(ShopSubscription(ShopCatalog(at: gated)))
        await store.add(future)
        store.browse(future.id)
        for kind in [PackageKind.game, .controller] {
            guard let row = store.rows.firstIndex(where: { $0.entries.first?.kind == kind }) else {
                throw CartridgeError("Incompatible listing hidden")
            }
            store.chooseRow(row)
            store.showItem(store.focus.item)
            guard let item = store.selected, store.requiredUpgrade(item) == "99.1",
                store.restriction(.install)?.contains("Settings") == true
            else {
                throw CartridgeError("Missing minimum-version guidance")
            }
            try await picture(kind == .game ? "upgrade-game" : "upgrade-profile")
            store.perform(.install, pad: false)
            store.perform(.install, pad: true)
            try require(window.attachedSheet == nil && !c.software.reviewing, "Bypassed minimum version")
            try require(
                (try? LocalShopInstall(catalog: future.catalog!, entry: item, teleOSVersion: Resources.version))
                    == nil,
                "Installer ignored version")
            _ = try LocalShopInstall(catalog: future.catalog!, entry: item, teleOSVersion: "99.1.0")
            store.back()
        }
        store.selector()
        await store.remove(future)
        c.dismissPanel()
        print(
            "PASS newer TeleOS required, visible games and controllers, equal minimum accepted, incompatible install locked"
        )
        c.play(game)
        let session = try await playing(c, id: game.id)
        _ = try await js(session.view, "window.shopMarker = 49")
        c.home()
        c.focusCard(c.games.count)
        try await tap(1, c)
        try require(c.suspended && store.active && store.page == .selector, "Opening shops lost the game")
        await store.add(second)
        store.message = nil
        try await picture("selector")
        try await tap(1, c)
        try require(store.page == .browse && store.current?.id == second.id, "Can't browse local shop")
        try await tap(13, c)
        try require(store.row?.title == "Take a break", "Missing curator's second shelf")
        try await tap(1, c)
        try require(store.page == .detail && store.pictures.count == 2, "Missing previews")
        store.perform(.install, pad: true)
        try require(window.attachedSheet == nil && !c.software.reviewing, "Pad installed an item")
        c.usingPad = false
        store.perform(.install, pad: false)
        try require(!c.software.reviewing && c.suspended, "Install discarded a game")
        c.usingPad = true
        store.message = nil
        try await picture("paused")
        let focused = store.preferredAction
        c.usingPad = false
        try require(focused == .info && store.preferredAction == .info, "Input change silently moved focus")
        c.usingPad = true
        c.handle(.down, fromController: true)
        c.handle(.up, fromController: true)
        try require(store.preferredAction == .info, "Missing route around disabled action")
        c.handle(.next, fromController: true)
        try require(store.photo == 1, "Shoulder didn't move preview")
        store.perform(.picture, pad: true)
        try await picture("preview")
        try await tap(0, c)
        try await tap(0, c)
        try await tap(0, c)
        try require(store.page == .selector, "Back didn't unwind the stack")
        try await tap(15, c)
        try await tap(1, c)
        try require(store.source == sample.id && store.selected?.packageID == id, "Wrong second shop")
        try await picture("browse")
        try await tap(0, c)
        try await tap(14, c)
        try await tap(1, c)
        try require(store.row?.title == "Take a break", "Lost shelf on switch")
        try await tap(0, c)
        try await tap(0, c)
        try require(c.suspended && c.panel == nil, "Back didn't return Home")
        c.resume()
        try await webWait(session.view, "!TeleOS.suspended && window.shopMarker === 49")
        try require(c.session === session && c.state == .playing, "Didn't resume original view")
        print("PASS two shops during play, controller shelves, preview paging, same-view resume")
        c.closeGame()
        try await wait("game shutdown") { c.atHome && c.session == nil }
        c.perform(.shops, fromController: true)
        store.perform(.manage, pad: true)
        c.displayMode(fullscreen: true)
        for fromPad in [false, true] {
            c.usingPad = fromPad
            for action in [ShopAction.add, .addLocal, .remove] {
                store.perform(action, pad: fromPad)
                try require(!c.software.reviewing && window.attachedSheet == nil, "Fullscreen changed a shop")
            }
        }
        store.browse(second.id)
        store.showItem(store.focus.item)
        c.usingPad = false
        store.perform(.install, pad: false)
        try require(!c.software.reviewing && store.restriction(.install) != nil, "Fullscreen activated Install")
        c.displayMode(fullscreen: false, changing: true)
        store.perform(.install, pad: false)
        try require(!c.software.reviewing, "Install during transition")
        c.displayMode(fullscreen: false)
        store.perform(.install, pad: true)
        try require(!c.software.reviewing, "Pad inherited desktop authority")
        c.gallery.capture(origin: PhotoOrigin(screen: "Discover", version: Resources.version), at: Date()) {
            throw CancellationError()
        }
        store.perform(.install, pad: false)
        try require(!c.software.reviewing && c.gallery.writing, "Install during pending capture")
        try await wait("pending capture") { !c.gallery.writing }
        c.toast = nil
        store.message = nil
        try await picture("detail")
        store.perform(.info, pad: false)
        try require(store.text?.lines.joined().contains("6+") == true, "Age recommendation missing")
        try await picture("about")
        store.back()
        print("PASS locked fullscreen, input source, mode transition, pending capture and saved focus")
        for accept in [false, true] {
            store.perform(.install, pad: false)
            try await shopSheet(window, "Install Copy", accept ? .alertSecondButtonReturn : .alertFirstButtonReturn)
            try await wait("install review dismissal") { !c.software.reviewing }
            try require(c.games.contains { $0.id == id } == accept, "Local install did not respect the review")
        }
        try require(
            store.status(store.selected!) == "Installed" && store.detailButtons.first?.action == .play,
            "Installed listing lost its action")
        store.message = nil
        try await picture("installed")
        store.perform(.play, pad: false)
        let relay = try await playing(c, id: id)
        try require(
            relay.game.manifest.path.hasPrefix(c.personal.path + "/MyCartridges/"), "Wrong installation folder")
        c.openShops()
        store.browse(second.id)
        store.showItem(store.focus.item)
        try require(store.detailButtons.first?.title == "Resume", "Can't resume from a listing")
        store.perform(.play, pad: true)
        try require(c.session === relay && c.state == .playing, "Resume started a new game")
        c.closeGame()
        try await wait("installed game shutdown") { c.atHome && c.session == nil }
        let save = c.personal.appendingPathComponent("saved-progress")
        try Data("kept".utf8).write(to: save)
        c.openShops()
        store.browse(sample.id)
        try require(store.installed(store.selected!), "Duplicate installation offered in the other shop")
        store.selector()
        store.browse(second.id)
        let photo = root.appendingPathComponent("packages/Orbit Relay/orbit.jpg")
        let savedPhoto = try Data(contentsOf: photo)
        try Data(contentsOf: photo.deletingLastPathComponent().appendingPathComponent("relay.jpg")).write(to: photo)
        store.refresh(second.id, manual: true)
        await store.refreshJobs[second.id]?.value
        try require(
            store.current?.error == Storefront.UnpublishedChange().localizedDescription
                && store.selected?.package?.screenshots.first == savedPhoto,
            "An unversioned preview change was reported as current")
        try savedPhoto.write(to: photo)
        let changed = original.replacingOccurrences(of: "Night Market", with: "Market")
        try changed.write(to: xml, atomically: true, encoding: .utf8)
        store.refresh(second.id, manual: true)
        await store.refreshJobs[second.id]?.value
        try require(
            store.current?.error == Storefront.UnpublishedChange().localizedDescription
                && store.current?.name == "Night Market", "Changed XML needs a new catalog version")
        try Data("bad refresh".utf8).write(to: xml)
        store.refresh(second.id, manual: true)
        await store.refreshJobs[second.id]?.value
        try require(
            store.current?.error != nil && store.selected?.packageID == id, "Bad refresh replaced saved items")
        store.message = nil
        try await picture("failed-refresh")
        try original.write(to: xml, atomically: true, encoding: .utf8)
        store.refresh(second.id, manual: true)
        await store.refreshJobs[second.id]?.value
        _ = await store.saveJob?.value
        let list = Storefront.saved(in: store.library, bundle: Resources.shops)
        try require(!list.1 && list.0.contains { $0.id == second.id && $0.catalog != nil }, "Didn't reopen shop")
        store.selector()
        store.perform(.manage, pad: false)
        store.perform(.add, pad: true)
        try require(!c.software.reviewing, "Pad opened Add Shop")
        store.message = nil
        try await picture("manage")
        store.perform(.add, pad: false)
        try await shopSheet(window, "Check Shop", .alertSecondButtonReturn)
        try await wait("URL entry dismissal") { !c.software.reviewing }
        store.perform(.remove, pad: false)
        try await shopSheet(window, "Remove Shop", .alertSecondButtonReturn)
        try await wait("removal") { !c.software.reviewing }
        _ = await store.saveJob?.value
        let saved = try store.library.registrations()
        try require(
            !saved.contains { $0.id == second.id } && fm.fileExists(atPath: xml.path)
                && fm.fileExists(atPath: relay.game.manifest.path)
                && (try? Data(contentsOf: save)) == Data("kept".utf8),
            "Removal damaged a project, installation, or save")
        print("PASS cancellation, independent copy, WebKit launch, failed refresh, retry, restart and safe removal")
        try await checkShopUpgrade(host)
    }

    private static func checkShopUpgrade(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        let fm = FileManager.default
        let repo = try GitHubSource("https://github.com/example/Sky-Lab")
        let sample = try sampleGame(c)
        let base = sample.manifest.deletingLastPathComponent()
        let xml = try String(contentsOf: sample.manifest, encoding: .utf8)
            .replacingOccurrences(of: "</title>", with: "</title><repository>\(repo.url)</repository>")
            .replacingOccurrences(of: "</version>", with: "</version><updatePolicy>version</updatePolicy>")
        try xml.write(to: sample.manifest, atomically: true, encoding: .utf8)
        let newer = c.personal.appendingPathComponent("New version")
        try fm.copyItem(at: base, to: newer)
        let upgrade = xml.replacingOccurrences(
            of: ">1.0</version>",
            with:
                ">2.1</version><minimumTeleOSVersion>99</minimumTeleOSVersion>")
        let preview = Resources.shops.appendingPathComponent("Orbit Arcade/packages/Orbit Relay/orbit.jpg")
        try fm.copyItem(at: preview, to: newer.appendingPathComponent("example.jpg"))
        let listing = """
            <description>Explore the space station, review the next transmission and take a trip to the other side of the planet. Keep the entire team together to carry a beam from one end of the sky to the other.</description>
            <shopListing><screenshot src="example.jpg" caption="An example from Orbit Arcade."/>
            <requirement>A controller or keyboard</requirement></shopListing>
            """
        let data = Data(upgrade.replacingOccurrences(of: "</cartridge>", with: listing + "</cartridge>").utf8)
        try data.write(to: newer.appendingPathComponent("cartridge.xml"))
        let offer = try GitHubRelease(
            repositoryID: 42, ownerID: 7,
            revision: GitRevision(source: repo, branch: "main", commit: String(repeating: "a", count: 40)),
            info: ReleaseInfo(kind: .game, data: data))
        let directory = c.personal.appendingPathComponent("Test Releases")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let source = """
            <shop format="1"><id>qa.releases</id><name>Lab</name><version>1</version><publisher>Lab</publisher>
            <description>Try the next build</description><collection name="Featured">
            <cartridge id="qa.skylab"><repository>\(repo.url)</repository></cartridge></collection></shop>
            """
        try Data(source.utf8).write(to: directory.appendingPathComponent(ShopCatalog.manifest))
        let catalog = try ShopCatalog(at: directory).resolving(offer, at: newer)
        let shop = try Storefront(ShopSubscription(catalog))
        c.dismissPanel()
        c.add(sample.manifest)
        c.software.replace(
            with: UpdateInventory(
                checkout: nil, installed: nil, systemVersion: Resources.version,
                games: c.games, controllers: c.hub.catalog, receipts: [:]))
        c.openShops()
        await store.add(shop)
        store.browse(shop.id)
        store.showItem(store.focus.item)
        try require(
            store.selected.flatMap(store.update) == "2.1" && store.game?.version == "1.0"
                && store.restriction(.update)?.contains("99") == true && store.restriction(.play) == nil,
            "Can't distinguish an incompatible update from the installed game")
        try await pause(0.3)
        try require(
            store.detailButtons.map(\.action) == [.play, .update, .info, .picture, .log], "Missing update actions")
        try capture(host.homeView, "shops-upgrade-installed")
        store.perform(.picture, pad: false)
        try require(store.page == .picture && store.pictures.count == 1, "Missing single preview")
        guard let item = store.selected else { throw CartridgeError("No selected game") }
        store.photo = 5
        store.reconcilePictures(0, item: item, shop: "another shop")
        try require(store.page == .picture && store.photo == 5, "Unrelated shop changed the selected photo")
        store.reconcilePictures(1, item: item, shop: shop.id)
        try require(store.page == .picture && store.photo == 0, "Lost the last remaining preview")
        store.reconcilePictures(0, item: item, shop: shop.id)
        try require(store.page == .detail && store.photo == 0, "Empty picture viewer after a refresh")
        store.perform(.update, pad: false)
        try require(!c.software.reviewing && !c.installing, "Incompatible update entered the installer")
        guard let installed = store.package(item), installed.pin == nil else {
            throw CartridgeError("Expected a directly installed copy")
        }
        let offered = try GitHubRelease(
            repositoryID: 42, ownerID: 7,
            revision: GitRevision(source: repo, branch: "main", commit: String(repeating: "b", count: 40)),
            info: ReleaseInfo(
                kind: .game, data: Data(xml.replacingOccurrences(of: ">1.0</version>", with: ">2.2</version>").utf8)
            ))
        c.usingPad = false
        try c.software.record(offered, for: installed)
        try require(
            store.update(item) == "2.2" && store.requiredUpgrade(item) == nil
                && store.restriction(.update) == nil,
            "A separate shop revision blocked a compatible direct offer")
        guard let decision = store.decision(updating: true, pad: false) else {
            throw CartridgeError("Missing direct offer")
        }
        try store.authorize(decision)
        try c.software.record(offer, for: installed)
        try require(
            store.requiredUpgrade(item) == "99" && (try? store.authorize(decision)) == nil,
            "Accepted an incompatible direct offer")
        print("PASS independent minimum versions and changed screenshot counts during browsing")
        store.perform(.play, pad: true)
        let playingOld = try await playing(c, id: sample.id)
        try require(playingOld.game.version == "1.0", "Replaced the working game")
        c.openShops()
        store.browse(store.shops.first(where: \.sample)!.id)
        store.showItem(store.focus.item)
        store.perform(.play, pad: true)
        try require(c.returnToShop && c.suspended, "Lost return point from Close & Play")
        c.handle(.back, fromController: true)
        try require(
            store.active && store.page == .detail && c.session === playingOld,
            "Cancel did not restore the listing")
        c.closeGame()
        try await wait("shutdown") { c.atHome && c.session == nil }
        print(
            "PASS incompatible shop update blocked, original game launches, cancel Close & Play returns to listing")
    }
}
#endif
