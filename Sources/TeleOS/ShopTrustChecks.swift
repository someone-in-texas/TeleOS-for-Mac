#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func reviewLocalShop(_ shop: Storefront, host: ConsoleWindow, grant: Bool, accept: Bool = true) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, let window = host.window, shop.reviewed == nil else {
            throw CartridgeError("Use a local test shop")
        }
        let label = "Trust this shop for game installs and updates"
        store.perform(.manage, pad: false)
        c.software.reviewing = true
        defer { c.software.reviewing = false }
        let job = Task { try await store.reviewAndAdd(shop, in: window, generation: store.serial, login: false) }
        try await wait("trust checkbox") { shopButton(label, in: window.attachedSheet?.contentView) != nil }
        guard let box = shopButton(label, in: window.attachedSheet?.contentView), box.state == .off else {
            throw CartridgeError("Trust preselected")
        }
        if grant { box.performClick(nil) }
        try await shopSheet(window, "Add Shop", .alertSecondButtonReturn)
        if grant {
            try await shopSheet(window, "Trust Shop", accept ? .alertSecondButtonReturn : .alertFirstButtonReturn)
        }
        try await job.value
    }

    /// Real AppKit sheets and the native input gate, isolated preferences,
    /// an offline folder and a simulated GitHub update. No personal library.
    static func checkShopTrust(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, !store.canUseNetwork, let window = host.window, let gallery = store.current,
            gallery.official, let subscription = gallery.subscription
        else { throw CartridgeError("Use the offline Gallery fixture") }
        let local = try? ShopSubscription(subscription.catalog)
        try require(store.trusted && local == nil, "A local copy accepted public source history")
        let fork = try ShopRevision(
            ownerID: 82, repositoryID: 222,
            revision: GitRevision(
                source: GitHubSource("https://github.com/example/Gallery"), branch: "main",
                commit: String(repeating: "a", count: 40)))
        let clone = Storefront(try ShopSubscription(subscription.catalog, reviewed: fork))
        try require(!store.trusts(clone), "A fork inherited the Gallery default")
        c.usingPad = false
        c.present(.settings)
        c.chooseCategory(.shops, enter: true)
        guard let manage = c.choices.first(where: { $0.id == "manageShops" }) else {
            throw CartridgeError("No shop settings")
        }
        manage.action()
        try require(store.active && store.page == .manage && store.trusted, "Missing shop settings")
        try await pause(0.26)
        try capture(host.homeView, "shops-trust-settings")
        store.perform(.trust, pad: true)
        try require(store.trusted, "A controller changed shop permissions")
        store.perform(.trust, pad: false)
        let reopened = ShopStore(personal: c.personal, defaults: c.defaults, testing: true)
        let independent = ShopStore(
            personal: c.personal.appendingPathComponent("Other"), defaults: c.defaults, testing: true)
        try require(!store.trusted && !reopened.trusts(gallery) && independent.trusts(gallery),
            "Gallery opt-out lost or shared with another library")
        store.back()
        guard case .settings = c.panel, c.choices[c.row].id == manage.id else {
            throw CartridgeError("Back did not return to Settings")
        }
        manage.action()
        let root = c.personal.appendingPathComponent("Local shop")
        let folder = root.appendingPathComponent("Game")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = "qa.local.game"
        let xml = """
            <shop format="1"><id>qa.shop</id><name>Evening Games</name><publisher>Studio</publisher>
            <description>Games</description><version>1</version><collection name="Arcade">
            <cartridge id="\(id)"><folder>Game</folder></cartridge></collection></shop>
            """
        try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
        let game = """
            <cartridge schema="1" id="\(id)"><title>Evening Run</title><version>1.0</version>
            <runtime type="web" root="." entry="index.html"/></cartridge>
            """
        try Data(game.utf8).write(to: folder.appendingPathComponent("cartridge.xml"))
        try Data("<p>Play</p>".utf8).write(to: folder.appendingPathComponent("index.html"))
        let shop = Storefront(try ShopSubscription(ShopCatalog(at: root)))
        try await reviewLocalShop(shop, host: host, grant: true, accept: false)
        try require(!store.trusts(shop) && !store.shops.contains { $0.id == shop.id }, "Canceled trust added a shop")
        try await reviewLocalShop(shop, host: host, grant: false)
        try require(store.current?.id == shop.id && !store.trusted, "Adding a shop granted trust")
        await store.remove(shop)
        try await reviewLocalShop(shop, host: host, grant: true)
        try require(store.trusted && reopened.trusts(shop) && !independent.trusts(shop), "Trust not saved locally")
        store.browse(shop.id)
        store.showItem(store.focus.item)
        await store.artJob?.value
        store.perform(.install, pad: false)
        try await shopSheet(window, "Install Game", .alertFirstButtonReturn)
        try await wait("declined trusted game") { !c.software.reviewing }
        try require(store.game == nil, "Desktop Cancel installed a game")
        c.displayMode(fullscreen: true)
        c.usingPad = true
        c.navigationPriority = NavigationPriority()
        store.preferredAction = .install
        func prompt() async throws {
            try await tap(1, c)
            try await wait("trusted confirmation") { store.controllerPrompt?.armed == true }
            try require(window.attachedSheet == nil && store.controllerPrompt?.review == nil
                && store.controllerPrompt?.decision.trustedGame?.info.id == id
                && store.controllerPrompt?.choseInstall == false, "Wrong game, source sheet or unsafe default")
        }
        try await prompt()
        try await tap(1, c)
        try require(store.game == nil && store.controllerPrompt == nil, "Cancel installed a game")
        try await prompt()
        try await tap(15, c)
        try require(store.controllerPrompt?.choseInstall == true, "Controller could not select Install")
        // A second reader of the same preferences revokes during confirmation.
        reopened.setTrust(false, for: shop)
        try await tap(1, c)
        try require(store.controllerPrompt == nil && store.game == nil, "Consent survived revocation")
        store.setTrust(true, for: shop)
        try await prompt()
        try await tap(15, c)
        try capture(host.homeView, "shops-trusted-confirm")
        try await tap(1, c)
        try await wait("controller-only install") { !c.software.reviewing && store.controllerPrompt == nil }
        try require(store.game?.id == id && store.detailButtons.first?.action == .play, "Trusted install failed")
        try await checkTrustedUpdate(host, shop: shop, folder: folder, xml: xml, game: game)
        c.displayMode(fullscreen: false)
        c.usingPad = false
        store.selector()
        await store.remove(shop)
        try require(!reopened.trusts(shop), "Removal retained trust")
        try await reviewLocalShop(shop, host: host, grant: false)
        try require(!store.trusted, "Re-adding retained trust")
        store.perform(.manage, pad: false)
        store.perform(.trust, pad: false)
        try await shopSheet(window, "Trust Shop", .alertSecondButtonReturn)
        try await wait("trust through settings") { !c.software.reviewing }
        try require(store.trusted, "Could not trust a verified local shop")
        await store.remove(shop)
        store.source = gallery.id
        store.setTrust(true, for: gallery)
        store.selector()
        c.navigationPriority = NavigationPriority()
        print("PASS trusted Gallery, isolated opt-out, unchecked add, warning, cancel, revoke, fullscreen install and removal")
    }

    /// A reviewed subtree copy has a receipt and no Git working tree. Feed
    /// the UI an exact newer listing and stop before any network request.
    private static func checkTrustedUpdate(
        _ host: ConsoleWindow, shop: Storefront, folder: URL, xml: String, game: String
    ) async throws {
        let c = host.console
        let store = c.shops
        guard let installed = store.game else { throw CartridgeError("No installed game") }
        let source = try GitHubSource("https://github.com/example/Arcade")
        func release(_ data: String, sequence: String) throws -> GitHubRelease {
            try GitHubRelease(
                repositoryID: 7, ownerID: 4,
                revision: GitRevision(source: source, branch: "main", commit: String(repeating: sequence, count: 40)),
                info: ReleaseInfo(kind: .game, data: Data(data.utf8)))
        }
        let old = try release(game, sequence: "1")
        let pin = try ShopPin(shopKey: shop.id, commit: old.revision.commit, subdirectory: "Run")
        let newer = game.replacingOccurrences(of: ">1.0</version>", with: ">1.1</version>")
        let next = try release(newer, sequence: "2")
        try Data(newer.utf8).write(to: folder.appendingPathComponent("cartridge.xml"))
        let path = folder.deletingLastPathComponent()
        let file = path.appendingPathComponent(ShopCatalog.manifest)
        let remote = "<repository>\(source.url)</repository><commit>\(next.revision.commit)</commit>"
        let listing = xml.replacingOccurrences(of: "<folder>Game</folder>", with: remote)
        try Data(listing.utf8).write(to: file)
        let resolved = try ShopCatalog(at: path).resolving(next, at: folder)
        try Data(listing.replacingOccurrences(of: remote,
            with: remote + "<subdirectory>Run</subdirectory>").utf8).write(to: file)
        var sub = try ShopSubscription(ShopCatalog(at: path))
        guard let entry = sub.catalog.entries.first, let package = resolved.entries.first?.package,
            let index = store.shops.firstIndex(where: { $0.id == shop.id })
        else { throw CartridgeError("Missing update fixture") }
        try sub.attach(package, release: next, to: entry.id)
        store.shops[index] = Storefront(sub)
        c.software.replace(with: UpdateInventory(
            checkout: nil, installed: nil, systemVersion: Resources.version, games: c.games,
            controllers: c.hub.catalog,
            receipts: [InstalledPackage.key(.game, installed.id): InstallReceipt(old, pin: pin)]))
        store.browse(shop.id)
        store.showItem(entry.id)
        await store.artJob?.value
        try require(store.preferredAction == .play && store.restriction(.update) == nil,
            "Controller update unavailable")
        try await tap(15, c)
        try await tap(1, c)
        try await wait("update confirmation") { store.controllerPrompt?.armed == true }
        try require(store.controllerPrompt?.decision.trustedGame?.previous?.pin == pin
            && store.controllerPrompt?.decision.trustedGame?.release == next && host.window?.attachedSheet == nil,
            "Controller lost the original channel")
        try await tap(15, c)
        try capture(host.homeView, "shops-trusted-update")
        try await tap(0, c)
        try require(store.game?.version == "1.0" && !c.installing, "Cancel changed the installed version")
        store.shops[index] = shop
        try Data(xml.utf8).write(to: file)
        try Data(game.utf8).write(to: folder.appendingPathComponent("cartridge.xml"))
        c.software.replace(with: UpdateInventory(
            checkout: nil, installed: nil, systemVersion: Resources.version, games: c.games,
            controllers: c.hub.catalog, receipts: [:]))
        print("PASS trusted fullscreen Update, original game and receipt, no desktop sheet, safe cancellation")
    }
}
#endif
