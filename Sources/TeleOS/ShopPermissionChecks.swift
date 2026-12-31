#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    /// A pre-move reader may already have accepted this exact Gallery.
    /// Recovering the companion must preserve its unrelated version review.
    private static func checkExistingCatalogReview(_ c: Console) async throws {
        let folder = c.personal.appendingPathComponent("Earlier reader")
        let files = folder.appendingPathComponent("Test game")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let prior = ShopStore(personal: folder, defaults: c.defaults, testing: true)
        var catalog = try GameGallery.bundled(in: Resources.shops)
        guard let item = catalog.catalog.entries.first(where: { $0.presentation.screenshots?.source == .shop }),
            let id = item.packageID, let identity = item.identity, let commit = item.commit,
            case .repository(let repo) = item.source
        else { throw ShopSourceError.evidence }
        let xml = Data(
            """
            <cartridge schema="1" id="\(id)"><title>Test game</title><version>1</version>
            <runtime type="web"/></cartridge>
            """.utf8)
        try xml.write(to: files.appendingPathComponent("cartridge.xml"))
        try Data("Synthetic page".utf8).write(to: files.appendingPathComponent("index.html"))
        let release = try GitHubRelease(
            repositoryID: identity.repository, ownerID: identity.owner,
            revision: GitRevision(source: repo, branch: "main", commit: commit),
            info: ReleaseInfo(kind: .game, data: xml))
        try catalog.resolve(release, at: files)
        guard let entry = catalog.catalog.entries.first(where: { $0.id == item.id }) else {
            throw ShopSourceError.invalid
        }
        let review = try ShopControllerAccess.Review(
            subscription: catalog, entry: entry, release: release, runningVersion: Resources.version)
        prior.controllerAccess.enable(review.shop)
        try prior.controllerAccess.approve(review)
        try require(prior.savePermissions(), "Could not save a synthetic review")
        let registration = ShopRegistration(catalog, checked: Date())
        let bytes = try JSONEncoder().encode(registration)
        guard var row = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            var record = row["record"] as? [String: Any],
            var history = record["history"] as? [String: [String: Any]]
        else { throw ShopSourceError.evidence }
        for key in history.keys { history[key]?["identity"] = nil }
        record["history"] = history
        record["sourceHistory"] = nil
        row["record"] = record
        let legacy = try JSONDecoder().decode(
            ShopRegistration.self, from: JSONSerialization.data(withJSONObject: row))
        try prior.library.save([legacy])
        for _ in 0..<2 {
            let reopened = ShopStore(personal: folder, defaults: c.defaults, testing: true)
            reopened.startup()
            await reopened.firstLoad?.value
            _ = await reopened.saveJob?.value
            let saved = try reopened.library.registrations()
            try require(
                saved.first?.record.hasSourceHistory == true && saved.first?.checked == registration.checked
                    && reopened.controllerAccess.allows(review)
                    && reopened.current?.catalog?.pendingSources.isEmpty == true,
                "An unchanged catalog lost its review or opened a new decision")
        }
        print("PASS earlier reader, exact catalog, retained controller approval and two offline opens")
    }

    /// Use a real, validated fixture with an example repository and simulated
    /// transport evidence. This path never approves or fetches a live source.
    static func checkShopPermissions(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, !store.canUseNetwork, c.session == nil, !store.loading, let window = host.window
        else { throw CartridgeError("Use an isolated offline library.") }
        try await checkExistingCatalogReview(c)
        let root = c.personal.appendingPathComponent("Pad review")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = Resources.shops.appendingPathComponent("Orbit Arcade/packages/Orbit Pad")
        let bytes = try Data(contentsOf: folder.appendingPathComponent("Controller.xml"))
        let revision = try GitRevision(
            source: GitHubSource("https://github.com/example/Pad"), branch: "main",
            commit: String(repeating: "7", count: 40))
        let release = try GitHubRelease(
            repositoryID: 65, ownerID: 32, revision: revision, info: ReleaseInfo(kind: .controller, data: bytes))
        let remote = try ShopRevision(
            ownerID: 51, repositoryID: 75,
            revision: GitRevision(
                source: GitHubSource("https://github.com/example/Picks"), branch: "main",
                commit: String(repeating: "b", count: 40)))
        let xml = """
            <shop format="1"><id>qa.pads</id><name>Controller Picks</name><publisher>Examples</publisher>
            <description>A selection of controllers</description><version>1.0</version>
            <collection name="Featured"><controller id="local.orbit-arcade.pad">
            <repository>\(revision.source.url)</repository><commit>\(revision.commit)</commit>
            </controller></collection></shop>
            """
        let file = root.appendingPathComponent(ShopCatalog.manifest)
        try Data(xml.utf8).write(to: file)
        let catalog = try ShopCatalog(at: root).resolving(release, at: folder)
        let local = Storefront(try ShopSubscription(catalog))
        try await local.verifyCatalog(in: store.library, login: false)
        let sub = try ShopSubscription(catalog, reviewed: remote)
        let shop = Storefront(sub)
        try Data(xml.replacingOccurrences(of: "Featured", with: "Updated").utf8).write(to: file)
        let changed = try ShopCatalog(at: root)
        let cached = Storefront(saved: local.registration, cache: root)
        try require(cached.catalog?.manifestDigest == catalog.manifestDigest, "Lost offline browsing")
        let stale: Void? = try? await cached.verifyCatalog(in: store.library, login: false)
        try require(stale == nil, "Cached local catalog authorized a withdrawn pin")
        try require(
            (try? shop.checkCatalog(changed, revision: remote)) == nil, "Same-version edit bypassed consent")
        try shop.checkCatalog(catalog, revision: remote)
        let original = store.source
        store.shops.append(shop)
        store.browse(shop.id)
        store.showItem(store.focus.item)
        await store.artJob?.value
        guard let item = store.selected else { throw CartridgeError("Missing sample mapping") }
        try require(!store.padEnabled, "Controller permission on by default")
        c.usingPad = true
        c.navigationPriority = NavigationPriority()
        store.perform(.approve, pad: true)
        store.perform(.install, pad: true)
        try require(!c.software.reviewing && !store.approvedForPad, "Pad entered desktop review")
        store.controllerAccess.enable(remote)
        try require(store.savePermissions() && !store.approvedForPad, "Blanket approval")
        guard let review = store.controllerReview else { throw CartridgeError("Unable to review a pinned mapping") }
        try store.controllerAccess.approve(review)
        try require(store.savePermissions(), "Could not save test approval")
        let reopened = ShopStore(personal: c.personal, defaults: c.defaults, testing: true)
        let independent = ShopStore(personal: root, defaults: c.defaults, testing: true)
        try require(
            reopened.controllerAccess.allows(review) && !independent.controllerAccess.allows(review),
            "Approval lost or inherited by another library")
        c.displayMode(fullscreen: true)
        store.preferredAction = .install

        func press(_ button: Int, player: Int = 0, release: Bool = true) {
            var state = PadState()
            state.buttons[button] = 1
            c.hub.simulate(index: player, state)
            if release { c.hub.simulate(index: player, PadState()) }
        }
        func ready(line: Int = #line) async throws {
            try await wait("presented controller consent at \(line)", timeout: 4) {
                store.controllerPrompt?.armed == true
            }
            try require(!c.installing && store.controllerPrompt?.choseInstall == false, "Install preselected")
        }
        func canceled() throws {
            try require(
                store.controllerPrompt == nil && !c.software.reviewing && !c.installing && !store.installed(item),
                "Installation survived a cancel")
        }
        store.perform(.install, pad: false)
        store.perform(.install, pad: true)
        c.pad(.select, player: 0)
        press(9)
        try canceled()
        let origin = PhotoOrigin(screen: Panel.shops.captureLabel, version: Resources.version)
        c.gallery.capture(origin: origin, at: Date()) {
            throw CancellationError()
        }
        store.perform(.install, pad: true)
        try require(store.restriction(.install) != nil, "Pending capture bypassed")
        try await wait("pending test capture") { !c.gallery.writing }
        store.preferredAction = .install
        c.toast = nil
        press(1)
        press(15)
        press(1)
        try require(store.controllerPrompt?.armed == false && !c.installing, "Queued reports accepted")
        try await ready()
        try capture(host.homeView, "shops-profile-confirmation")
        c.hub.simulate(index: 1, PadState(), model: .horipad)
        press(15, player: 1)
        press(1, player: 1)
        try require(store.controllerPrompt?.choseInstall == false, "Another player took over consent")
        press(15, release: false)
        press(1)
        try require(store.controllerPrompt?.choseInstall == true && !c.installing, "Held direction confirmed")
        press(3)
        press(1)
        try require(store.controllerPrompt?.detailsPage == 0 && !c.installing, "Source page installed a package")
        press(3)
        try require(store.controllerPrompt?.choseInstall == false, "Reading sources left Install selected")
        press(15)
        press(9)
        try require(store.controllerPrompt != nil && !c.installing, "Start confirmed")
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36)
        else { throw CartridgeError("Unable to create Return event") }
        try require(host.routeKey(event), "Return leaked through")
        try canceled()
        press(1)
        try await ready()
        press(1)
        try canceled()
        press(1)
        try await ready()
        press(15)
        press(0)
        try canceled()
        press(1)
        try await ready()
        c.desktopInput(motion: true)
        try require(store.controllerPrompt != nil, "Pointer drift canceled the prompt")
        c.desktopInput()
        try canceled()
        press(1)
        try await ready()
        c.displayMode(fullscreen: false, changing: true)
        try canceled()
        c.displayMode(fullscreen: true)
        try require(store.preferredAction == .info, "Transition silently focused Install")
        press(14)
        try require(store.preferredAction == .install, "Could not return to Install")
        press(1)
        try await ready()
        let old = store.controllerPrompt?.connection
        c.hub.simulate(index: 0, nil)
        try canceled()
        c.hub.simulate(index: 0, PadState(), model: .horipad)
        c.hub.simulate(index: 1, nil)
        try require(c.hub.connection(for: 0) != old, "Reconnected device kept consent")
        c.navigationPriority = NavigationPriority()
        press(1)
        try await ready()
        // Simulate a permission disappearing during the review.
        store.controllerAccess.revoke(review)
        try require(store.savePermissions(), "Couldn't revoke approval")
        press(15)
        try canceled()
        store.perform(.approve, pad: true)
        store.perform(.permissions, pad: true)
        try require(!store.approvedForPad && store.padEnabled && !c.software.reviewing, "Pad changed permission")
        c.displayMode(fullscreen: false)
        c.usingPad = false
        try store.controllerAccess.approve(review)
        try require(store.savePermissions(), "Can't restore test approval")
        store.perform(.approve, pad: false)
        try require(!store.approvedForPad && store.padEnabled, "Individual revocation failed offline")
        store.selector()
        store.perform(.manage, pad: false)
        store.perform(.permissions, pad: false)
        try require(!store.padEnabled, "Offline shop revocation failed")
        store.shops.removeAll { $0.id == shop.id }
        store.source = original
        store.selector()
        c.navigationPriority = NavigationPriority()
        print(
            "PASS pinned mapping consent, same-version change, isolation, default decline, queued and held reports, mixed input, fullscreen, reconnect, revocation"
        )
    }
}
#endif
