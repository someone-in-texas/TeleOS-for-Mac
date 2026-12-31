#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkIncludedShop(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, store.active, !store.canUseNetwork,
            let gallery = store.current, gallery.official, gallery.reviewed == GameGallery.seed,
            let catalog = gallery.catalog
        else { throw CartridgeError("Missing offline Gallery") }
        try require((try? ShopSubscription(catalog)) == nil, "Local copy authorized verified source moves")
        let clone = c.personal.appendingPathComponent("Lookalike", isDirectory: true)
        try FileManager.default.copyItem(at: catalog.root, to: clone)
        try FileManager.default.removeItem(at: clone.appendingPathComponent("TeleOS-Source-Moves.xml"))
        let copy = try ShopSubscription(ShopCatalog(at: clone))
        try require(catalog.entries.count == 5 && store.arrivals.isEmpty, "Incorrect initial Gallery")
        try require(!Storefront(copy).official, "A matching local clone claimed an official badge")
        try await pause(0.3)
        try capture(host.homeView, "shops-gallery")
        store.browse(gallery.id)
        await store.artJob?.value
        try require(store.previews.isEmpty && store.working.isEmpty, "Unexpected network on offline boot")
        for item in catalog.entries {
            try require(
                item.package == nil && item.genre != nil && item.summary == store.caption(item)
                    && !store.facts(item).isEmpty && !store.facts(item).contains("/")
                    && store.art(item) != nil, "Missing offline cover, description or genre")
        }
        guard let music = catalog.entries.first(where: { $0.expectedID == "games.sustain" }) else {
            throw CartridgeError("Missing Sustain")
        }
        store.showItem(music.id)
        try require(store.pictures.count == 4 && store.captions.count == 4, "Missing offline screenshots")
        store.cyclePhoto(1)
        store.perform(.picture, pad: false)
        try require(store.page == .picture && store.photo == 1, "Offline full preview unavailable")
        store.back()
        store.back()
        guard let builtIn = catalog.entries.first(where: { $0.expectedID == "teleos.comet-run" })
        else { throw CartridgeError("Missing built-in game") }
        store.showItem(builtIn.id)
        try require(store.detailButtons.first?.action == .play && store.installed(builtIn), "Lost Play")
        try require(!store.detailButtons.contains { $0.action == .install }, "Duplicated a built-in")
        store.selector()
        try require(await store.persist().value, "Couldn’t save the offline catalog")
        let restored = Storefront.saved(in: store.library, bundle: Resources.shops)
        try require(!restored.1 && restored.0.filter(\.official).count == 1, "Failed to reopen seed offline")
        let local = Storefront(copy)
        await store.add(local)
        store.message = nil
        try await pause(0.25)
        try capture(host.homeView, "shops-lookalike")
        try require(store.current?.official == false, "Local clone received the seal")
        store.toggleNotifications()
        store.toggleUnread()
        try require(!store.notificationsEnabled && store.unread(local), "Missing local shop preferences")
        await store.remove(local)
        store.message = nil
        try require(store.current?.official == true, "Removing the clone removed the original")
        try require(store.notificationsEnabled && store.homeNotice == nil, "Removed shop left a notification")
        await store.add(local)
        try require(store.notificationsEnabled && !store.unread(local), "Re-added shop inherited stale preferences")
        await store.remove(local)
        store.message = nil
        print("PASS offline Gallery, separate lookalike, no duplicate Comet Run, no startup arrivals")
    }

    private static func inputField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable,
            field.placeholderString?.hasPrefix("https://") == true
        {
            return field
        }
        for child in view.subviews {
            if let field = inputField(in: child) { return field }
        }
        return nil
    }

    /// Opt-in only. Live checks can spend API quota. Restrict automatic
    /// acceptance and game launches to the exact set reviewed for this build.
    static func checkLiveShop(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, !c.interactive, let window = host.window,
            CommandLine.arguments.contains("--smoke"), CommandLine.arguments.contains("--offscreen"),
            c.personal.lastPathComponent.hasPrefix("test-"), c.defaults !== UserDefaults.standard
        else { throw CartridgeError("Use the isolated offscreen test app.") }
        let login = CommandLine.arguments.contains("--shop-login")
        c.defaults.set(login, forKey: "useGitHubCLI")
        c.defaults.set(true, forKey: "checkGitHub")
        store.startup()
        await store.firstLoad?.value
        await store.warmJob?.value
        guard let gallery = store.current, gallery.official, let catalog = gallery.catalog,
            gallery.reviewed == GameGallery.seed, gallery.registration.checked != nil,
            gallery.error == nil, c.session == nil, !store.active
        else {
            throw CartridgeError("Couldn’t verify the shipped revision. Recheck the Gallery and GitHub limits.")
        }
        try require(store.trusted, "The included Gallery should be trusted in a fresh test library")
        if CommandLine.arguments.contains("--shop-trusted") {
            try await checkLiveTrustedUpdate(host)
            return
        }
        try require(store.previews.count == 4 && store.errors.isEmpty, "Incomplete warmup \(store.errors.values)")
        try require(
            store.previews.values.allSatisfy { $0.cover != nil && $0.detailsDate == nil },
            "Startup should fetch just covers")
        print("PASS Home stayed interactive during a verified Gallery refresh and four cover loads")
        // The regular app ships only the Gallery. Match that selector even
        // when using the QA app that also contains the Orbit Arcade fixture.
        store.shops.removeAll(where: \.sample)
        c.usingPad = false
        c.openShops()
        try await pause(0.3)
        try capture(host.homeView, "shops-live-selector")
        store.browse(gallery.id)
        func snapshot(_ name: String) async throws {
            store.message = nil
            try await pause(0.27)
            try capture(host.homeView, "shops-live-" + name)
        }
        try await snapshot("featured")
        for (i, item) in catalog.entries.enumerated() {
            store.focus.item = item.id
            try await snapshot("hover-\(i)")
            store.showItem(item.id)
            await store.artJob?.value
            guard let card = store.preview, let selected = store.selected, selected.id == item.id,
                let release = selected.release, let id = selected.packageID, release.info.id == id,
                release.revision.commit == item.commit, store.errors[store.key(item)] == nil
            else { throw CartridgeError("Missing reviewed listing \(i) \(store.errors.values)") }
            try require(
                store.pictures.count == item.captions.count && store.captions == item.captions
                    && card.screenshots.count == (item.presentation.screenshots?.source == .shop ? 0 : item.captions.count)
                    && store.art(selected) == card.cover && store.caption(selected) == item.presentation.summary
                    && store.facts(selected).hasPrefix(item.genre ?? "Missing genre"),
                "Incomplete listing previews \(i)")
            try await snapshot("item-\(i)")
            if CommandLine.arguments.contains("--shop-edges") {
                for j in store.pictures.indices {
                    store.photo = j
                    if j != 0 { try await snapshot("item-\(i)-\(j)") }
                    store.perform(.picture, pad: false)
                    try await snapshot("full-\(i)-\(j)")
                    store.back()
                }
                store.photo = 0
            }
            print(
                "PASS listing", id, release.displayVersion, release.revision.short, store.pictures.count,
                "previews")
            if i == 0 {
                store.perform(.picture, pad: false)
                try await snapshot("preview")
                store.back()
                store.perform(.info, pad: false)
                try await snapshot("about")
                store.back()
            }
            if id != "teleos.comet-run" { store.toggleWish() }
            store.back()
        }
        _ = await store.saveJob?.value
        let offline = Storefront.saved(in: store.library, bundle: Resources.shops)
        try require(!offline.1 && offline.0.first?.official == true, "Failed to reopen public Gallery")
        for entry in catalog.entries {
            let cache = try store.library.previews(for: gallery.id)
            let saved = try ShopPreview.cached(entry, in: cache, details: true)
            try require(
                saved?.cover != nil && saved?.detailsDate != nil
                    && (entry.pictures.count == entry.captions.count
                        || saved?.screenshots.count == entry.captions.count), "Offline details missing")
        }
        print("PASS all listing details reopened from disk without network")
        store.selector()
        c.navigationPriority = NavigationPriority()
        try await tap(3, c)
        try require(store.page == .wishlist && store.wishes.count == catalog.entries.count - 1, "Controller wishlist")
        try await snapshot("wishlist")
        try await tap(1, c)
        try require(store.page == .detail && store.selected?.id == catalog.entries[0].id, "Missing wish")
        try await tap(0, c)
        try require(store.page == .wishlist && store.cursor == 0, "Wishlist return")
        try await tap(0, c)
        c.usingPad = false
        if CommandLine.arguments.contains("--shop-browse-only") { return }
        store.selector()
        store.perform(.manage, pad: false)
        store.perform(.remove, pad: false)
        try await shopSheet(window, "Remove Shop", .alertSecondButtonReturn)
        try await wait("remove Gallery") { !c.software.reviewing }
        let after = Storefront.saved(
            in: store.library, bundle: Resources.shops,
            includeGallery: !c.defaults.bool(forKey: store.galleryRemovedKey))
        try require(!after.1 && !after.0.contains(where: \.official), "Removed Gallery reappeared")
        store.showWishlist()
        try require(store.wishes.allSatisfy { $0.listing == nil }, "Removed shop still available")
        try await snapshot("unavailable")
        store.back()
        store.perform(.manage, pad: false)
        store.perform(.add, pad: false)
        try await wait("GitHub URL") { inputField(in: window.attachedSheet?.contentView) != nil }
        guard let field = inputField(in: window.attachedSheet?.contentView) else {
            throw CartridgeError("Missing URL field")
        }
        field.stringValue = GameGallery.address
        try await shopSheet(window, "Check Shop", .alertFirstButtonReturn)
        try await shopSheet(window, "Add Shop", .alertSecondButtonReturn, timeout: 80)
        try await wait("re-add Gallery", timeout: 45) { !c.software.reviewing }
        let removed = c.defaults.bool(forKey: store.galleryRemovedKey)
        guard !removed, let shop = store.current, shop.official, !store.trusted, shop.reviewed == GameGallery.seed,
            shop.catalog?.manifestDigest == catalog.manifestDigest
        else { throw CartridgeError("Live catalog is different. Review the current commit before testing.") }
        print("PASS remove, persisted opt-out, add by URL, identity review, signed-in preference", login)
        try require(store.wishes.allSatisfy { $0.listing != nil }, "Added shop didn't restore saved listings")
        let controller = CommandLine.arguments.contains("--shop-controller")
        if controller {
            store.perform(.manage, pad: false)
            try require(!store.padEnabled, "Re-adding the Gallery enabled individual approvals")
            store.perform(.permissions, pad: false)
            try await shopSheet(window, "Allow Controller Installs", .alertFirstButtonReturn, timeout: 60)
            try await wait("decline pad permission") { !c.software.reviewing }
            try require(!store.padEnabled, "Cancel enabled installation")
            store.perform(.permissions, pad: false)
            try await shopSheet(window, "Allow Controller Installs", .alertSecondButtonReturn, timeout: 60)
            try await wait("enable pad permission") { !c.software.reviewing }
            try require(store.padEnabled, "Unable to opt in")
            try await snapshot("pad-enabled")
        }
        store.browse(shop.id)
        await store.artJob?.value
        for (i, entry) in catalog.entries.enumerated() {
            store.showItem(entry.id)
            await store.artJob?.value
            guard let item = store.selected, let id = item.packageID, let release = item.release,
                let pin = try shop.subscription?.pin(for: item), item.id == entry.id,
                release.revision.commit == entry.commit, id == entry.expectedID,
                item.identity?.repository == release.repositoryID, item.identity?.owner == release.ownerID
            else { throw CartridgeError("Unreviewed package \(i)") }
            if id == "teleos.comet-run" {
                let missing = c.personal.appendingPathComponent("NoBundle")
                let client = try GitHubClient(useGitHubCLI: login).requiringPublicSources()
                let installer = GitHubInstaller(
                    client: client, personal: missing, games: [],
                    controllers: c.hub.catalog, teleOSVersion: Resources.version)
                let result = try await installer.install(release, pin: pin)
                let separate = try Cartridge(at: result.folder.appendingPathComponent("cartridge.xml"))
                try require(separate.id == id && result.receipt.pin == pin, "Comet Run subfolder failed")
                print("PASS standalone Comet Run in a library without a bundled copy")
            } else {
                if i == 0 {
                    store.perform(.install, pad: false)
                    try await shopSheet(window, "Install Game", .alertSecondButtonReturn, timeout: 60)
                    try await wait("declined installation") { !c.software.reviewing }
                    try require(!store.installed(item), "Declined installation was published")
                    print("PASS declined installation")
                }
                if controller && i == 0 {
                    try await confirmLivePackage(host, item: item)
                } else {
                    if controller {
                        try require(!store.approvedForPad, "Controller approval spread to another package")
                    }
                    store.perform(.install, pad: false)
                    let consent = "I reviewed and trust this GitHub repository URL"
                    try await wait("Review pin", timeout: 60) {
                        shopButton(consent, in: window.attachedSheet?.contentView) != nil
                    }
                    guard let checkbox = shopButton(consent, in: window.attachedSheet?.contentView),
                        let button = shopButton("Install Game", in: window.attachedSheet?.contentView),
                        !button.isEnabled, checkbox.state == .off
                    else { throw CartridgeError("Installation pre-approved") }
                    checkbox.performClick(nil)
                    try require(button.isEnabled, "Approval missing")
                    try await shopSheet(window, "Install Game", .alertFirstButtonReturn)
                }
                try await wait("installed " + id, timeout: 180) {
                    !c.software.reviewing || shopButton("OK", in: window.attachedSheet?.contentView) != nil
                }
                try require(store.installed(item), "Installation failed for \(id)")
                try await wait("receipt " + id, timeout: 30) { store.package(item)?.pin == pin }
            }
            try require(store.detailButtons.first?.action == .play, "Play unavailable after install")
            try await snapshot("installed-\(i)")
            store.perform(.play, pad: false)
            let game = try await playing(c, id: id)
            try await webWait(game.view, "document.readyState === 'complete'")
            if i == 0 {
                try await pause(0.8)
                try await ConsoleChecks.snapshot(game.view, "shops-live-launched")
            }
            _ = try await js(game.view, "window.resumeProbe = 73")
            c.openShops()
            store.browse(shop.id)
            store.showItem(item.id)
            try require(store.detailButtons.first?.title == "Resume" && c.suspended, "No suspended game")
            if i == 0 { try await snapshot("resume") }
            store.perform(.play, pad: true)
            try await webWait(game.view, "!TeleOS.suspended && window.resumeProbe === 73")
            try require(c.state == .playing && c.session === game, "Resume replaced the live session")
            if i == 0 { try await ConsoleChecks.snapshot(game.view, "shops-live-resumed") }
            c.closeGame()
            try await wait("game closed") { c.session == nil && c.atHome }
            c.usingPad = false
            c.openShops()
            store.browse(shop.id)
            print("PASS installed listing, launch, suspend, browse, resume and close", id)
        }
        try await snapshot("owned")
    }

    /// Exercise a real transfer and fast-forward without changing a public catalog.
    /// Only the disposable opt-in live check may download these two reviewed pins.
    private static func checkLiveTrustedUpdate(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        let id = "games.sustain"
        let first = "312dd15a4fd51a7d6d4c6cc32f1c6bb87c473b6b"
        let next = "21887be535975b3a4e6d279e5b4e35eb50fa86b8"
        guard let window = host.window, c.testing, c.session == nil,
            !c.games.contains(where: { $0.id == id }),
            let official = store.current?.catalog?.entries.first(where: { $0.expectedID == id }),
            official.commit == next, official.identity?.owner == 225304264, official.identity?.repository == 1502881953
        else { throw CartridgeError("Check the reviewed Sustain releases before testing") }
        let root = c.personal.appendingPathComponent("Release test")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        func writeCatalog(_ sha: String, version: Int) throws {
            let xml = """
                <shop format="1"><id>qa.releases</id><name>Release test</name><publisher>Studio</publisher>
                <description>Test releases</description><version>\(version)</version><collection name="Music">
                <cartridge id="\(id)"><repository>https://github.com/someone-in-texas/Sustain</repository>
                <identity owner="225304264" repository="1502881953"/><commit>\(sha)</commit>
                </cartridge></collection></shop>
                """
            try Data(xml.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest), options: .atomic)
        }
        try writeCatalog(first, version: 1)
        let shop = Storefront(try ShopSubscription(ShopCatalog(at: root)))
        c.usingPad = false
        c.openShops()
        try await reviewLocalShop(shop, host: host, grant: true)
        try require(store.current?.id == shop.id && store.trusted && !store.padEnabled, "Missing trust")
        c.displayMode(fullscreen: true)
        c.usingPad = true
        c.navigationPriority = NavigationPriority()
        for (sha, version) in [(first, "1.1.0"), (next, "1.2.0")] {
            if sha == next {
                store.selector()
                try writeCatalog(next, version: 2)
                store.refresh(shop.id, manual: true)
                await store.refreshJobs[shop.id]?.value
            }
            store.browse(shop.id)
            await store.artJob?.value
            store.showItem(store.focus.item)
            await store.artJob?.value
            guard let item = store.selected, let release = item.release, release.info.id == id,
                release.info.version == version, release.revision.commit == sha,
                release.ownerID == official.identity?.owner, release.repositoryID == official.identity?.repository,
                store.trusted, !store.approvedForPad, let pin = try store.current?.subscription?.pin(for: item)
            else { throw CartridgeError("Expected the exact reviewed package for \(version)") }
            if sha == next {
                try require(store.preferredAction == .play && store.package(item)?.pin?.commit == first,
                    "The installed game lost its receipt")
                try await tap(15, c)
            }
            try require(store.preferredAction == (sha == first ? .install : .update), "Wrong listing action")
            try await tap(1, c)
            try await wait("trusted game confirmation") { store.controllerPrompt?.armed == true }
            try require(store.controllerPrompt?.decision.trustedGame?.release == release
                && store.controllerPrompt?.choseInstall == false && store.controllerPrompt?.review == nil
                && window.attachedSheet == nil, "Unexpected source review or confirmation")
            try await tap(15, c)
            try capture(host.homeView, sha == first ? "shops-live-install" : "shops-live-update")
            try await tap(1, c)
            try await wait("controller transfer", timeout: 180) { !c.software.reviewing }
            try require(store.game?.version == version && window.attachedSheet == nil && c.isFullscreen,
                "Controller transfer failed for \(version): \(store.message ?? "No message")")
            try await wait("controller receipt", timeout: 30) { store.package(item)?.pin == pin }
            try require(store.detailButtons.first?.action == .play && store.update(item) == nil,
                "Update was not applied")
            print("PASS controller-only transfer, matching receipt and Play", version)
        }
    }

    private static func confirmLivePackage(_ host: ConsoleWindow, item: ShopEntry) async throws {
        let c = host.console
        let store = c.shops
        guard let window = host.window, store.current?.reviewed == GameGallery.seed,
            !store.approvedForPad, store.controllerReview != nil, !store.installed(item),
            store.selected?.id == item.id, item.id == store.catalog?.entries.first?.id
        else { throw CartridgeError("Pad approval scope changed") }
        store.perform(.approve, pad: false)
        let trust = "I reviewed and trust this GitHub repository URL"
        let action = "Approve for Controller"
        try await wait("review exact pin", timeout: 60) {
            shopButton(action, in: window.attachedSheet?.contentView) != nil
        }
        guard let check = shopButton(trust, in: window.attachedSheet?.contentView),
            let button = shopButton(action, in: window.attachedSheet?.contentView),
            !button.isEnabled, check.state == .off
        else { throw CartridgeError("Pad pre-approved") }
        try await pause(0.2)
        if let sheet = window.attachedSheet?.contentView { try capture(sheet, "shops-live-approval") }
        check.performClick(nil)
        try require(button.isEnabled, "Checkbox disabled")
        try await shopSheet(window, action, .alertFirstButtonReturn)
        try await wait("pin approved") { !c.software.reviewing }
        try require(store.approvedForPad && !store.installed(item), "Approval installed the game")
        c.navigationPriority = NavigationPriority()
        c.usingPad = true
        c.displayMode(fullscreen: true)
        store.message = nil
        try require(store.focusedAction.map { store.actions[$0].action } == .install, "Install locked")
        try await pause(0.25)
        try capture(host.homeView, "shops-live-approved")
        func openPrompt() async throws {
            try await tap(1, c)
            try await wait("controller prompt") { store.controllerPrompt?.armed == true }
            try require(!host.canCapture && store.controllerPrompt?.choseInstall == false, "Unsafe prompt")
        }
        try await openPrompt()
        try capture(host.homeView, "shops-live-controller")
        try await tap(3, c)
        try capture(host.homeView, "shops-live-sources")
        try await tap(3, c)
        try await tap(0, c)
        try require(!c.software.reviewing && !store.installed(item), "Decline failed")
        try await pause(0.2)
        try capture(host.homeView, "shops-live-declined")
        try await openPrompt()
        try await tap(15, c)
        try await tap(1, c)
        try require(c.installing && store.controllerPrompt?.working == true, "Controller didn't confirm")
        try await tap(0, c)
        try await wait("controller cancellation", timeout: 90) { !c.software.reviewing }
        try require(!store.installed(item), "Installation survived cancellation")
        try await openPrompt()
        try await tap(15, c)
        try capture(host.homeView, "shops-live-confirm")
        try await tap(1, c)
        try await wait("controller installation", timeout: 180) { !c.software.reviewing }
        try require(store.installed(item), "Controller install failed: \(store.message ?? "check the source")")
        c.displayMode(fullscreen: false)
        c.usingPad = false
        print(
            "PASS desktop opt-in, approval for one pin, fullscreen pad decline, cancellation, confirmation and activation"
        )
    }
}
#endif
