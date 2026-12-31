#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    /// Drive the same native consent view as a player. Restrict transport to
    /// these three synthetic repositories. Never open a link or install a game.
    static func checkSourceMoves(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, !store.canUseNetwork, c.session == nil, store.active, !store.loading else {
            throw CartridgeError("Use an isolated offline library.")
        }
        let prior = store.source
        let root = c.personal.appendingPathComponent("Source review")
        let game = root.appendingPathComponent("Package")
        let fm = FileManager.default
        try fm.createDirectory(at: game, withIntermediateDirectories: true)
        let a = String(repeating: "a", count: 40)
        let b = String(repeating: "b", count: 40)
        let published = String(repeating: "c", count: 40)
        let first = String(repeating: "d", count: 40)
        let manifest = Data(
            """
            <cartridge schema="1" id="qa.stars"><title>Winter Stars</title><version>2.0</version>
            <runtime type="web" network="https"/></cartridge>
            """.utf8)
        let original = Data(
            String(decoding: manifest, as: UTF8.self)
                .replacingOccurrences(of: "2.0", with: "1.0")
                .replacingOccurrences(of: "https", with: "offline").utf8)
        try manifest.write(to: game.appendingPathComponent("cartridge.xml"))
        try Data("Synthetic page".utf8).write(to: game.appendingPathComponent("index.html"))
        func revision(_ commit: String) throws -> ShopRevision {
            try ShopRevision(
                ownerID: 17, repositoryID: 22,
                revision: GitRevision(
                    source: GitHubSource("https://github.com/studio/shop"), branch: "main", commit: commit))
        }
        func catalog(_ url: String, _ repo: Int, _ commit: String, _ version: Int) throws -> ShopCatalog {
            let body = """
                <shop format="1"><id>qa.games</id><name>Lantern Arcade</name><publisher>Studio</publisher>
                <description>Tests</description><version>\(version)</version>
                <collection name="Featured"><cartridge id="qa.stars"><repository>https://github.com/studio/\(url)</repository>
                <identity owner="17" repository="\(repo)"/><commit>\(commit)</commit></cartridge>
                <cartridge id="qa.sky"><repository>https://github.com/studio/sky</repository>
                <identity owner="17" repository="23"/><commit>\(a)</commit></cartridge></collection></shop>
                """
            try Data(body.utf8).write(to: root.appendingPathComponent(ShopCatalog.manifest))
            return try ShopCatalog(at: root)
        }
        var sub = try ShopSubscription(catalog("winter", 20, a, 1), reviewed: revision(first))
        let moves = """
            <sourceMoves format="1" shop="qa.games"><move kind="cartridge" id="qa.stars">
            <from url="https://github.com/studio/winter" owner="17" repository="20"/>
            <to url="https://github.com/studio/stars" owner="17" repository="21"/>
            <reason>Winter Stars now has a dedicated home for game updates.</reason></move></sourceMoves>
            """
        try Data(moves.utf8).write(to: root.appendingPathComponent("TeleOS-Source-Moves.xml"))
        let next = try GitHubRelease(
            repositoryID: 21, ownerID: 17,
            revision: GitRevision(
                source: GitHubSource("https://github.com/studio/stars"), branch: "main", commit: b),
            info: ReleaseInfo(kind: .game, data: manifest))
        let candidate = try catalog("stars", 21, b, 2).resolving(next, at: game)
        try sub.refresh(candidate, reviewed: revision(published))
        let sky = Data(
            String(decoding: manifest, as: UTF8.self).replacingOccurrences(
                of: "qa.stars", with: "qa.sky"
            ).utf8)
        let skyRelease = try GitHubRelease(
            repositoryID: 23, ownerID: 17,
            revision: GitRevision(source: GitHubSource("https://github.com/studio/sky"), branch: "main", commit: a),
            info: ReleaseInfo(kind: .game, data: sky))
        try sky.write(to: game.appendingPathComponent("cartridge.xml"))
        let resolved = try candidate.resolving(skyRelease, at: game)
        guard let skyEntry = resolved.entries.last, let skyPackage = skyEntry.package else {
            throw ShopSourceError.invalid
        }
        try sub.attach(skyPackage, release: skyRelease, to: skyEntry.id)
        let unrelated = try ShopControllerAccess.Review(
            subscription: sub, entry: skyEntry, release: skyRelease, runningVersion: Resources.version)
        store.controllerAccess.enable(unrelated.shop)
        try store.controllerAccess.approve(unrelated)
        try require(store.savePermissions(), "Could not save a different game’s controller review")
        let shop = Storefront(sub)
        // Use precomputed Git object IDs from the same canonical blob encoding.
        let oldBlob = GitHubClient.simulatedBlobID(original)
        let newBlob = GitHubClient.simulatedBlobID(manifest)
        store.simulatedSourceClient = GitHubClient(simulated: { request in
            guard let url = request.url else { throw ShopSourceError.invalid }
            if url.host == "raw.githubusercontent.com" {
                if url.path == "/studio/winter/" + a + "/cartridge.xml" { return original }
                if url.path == "/studio/stars/" + b + "/cartridge.xml" { return manifest }
                throw ShopSourceError.invalid
            }
            guard url.host == "api.github.com" else { throw ShopSourceError.invalid }
            for (repo, id, sha, bytes, blob) in [
                ("winter", 20, a, original, oldBlob), ("stars", 21, b, manifest, newBlob),
                ("shop", 22, published, Data(), ""),
            ] {
                let base = "/repos/studio/" + repo
                switch url.path {
                case base:
                    return Data(
                        """
                        {"id":\(id),"owner":{"id":17},"disabled":false,"private":false,
                        "full_name":"studio/\(repo)","default_branch":"main"}
                        """.utf8)
                case base + "/git/ref/heads/main":
                    return Data(#"{"ref":"refs/heads/main","object":{"type":"commit","sha":"\#(sha)"}}"#.utf8)
                case base + "/git/commits/" + sha:
                    return Data(#"{"sha":"\#(sha)","tree":{"sha":"\#(sha)"}}"#.utf8)
                case base + "/git/trees/" + sha:
                    return Data(
                        """
                        {"sha":"\(sha)","truncated":false,"tree":[{"type":"blob","mode":"100644",
                        "path":"cartridge.xml","sha":"\(blob)","size":\(bytes.count)}]}
                        """.utf8)
                default: continue
                }
            }
            throw CartridgeError("Unexpected route during simulated review")
        })
        defer { store.simulatedSourceClient = nil }
        store.shops.append(shop)
        let saved = await store.persist().value
        try require(saved, "Could not save a pending move")
        store.browse(shop.id)
        store.page = .manage
        try require(store.manageButtons.contains { $0.action == .pendingSources }, "Missing source management")
        try await pause(0.16)
        try capture(host.homeView, "source-management")
        store.perform(.pendingSources, pad: false)
        await store.artJob?.value
        guard let item = store.selected, let window = host.window else { throw ShopSourceError.invalid }
        try require(
            store.page == .detail && store.detailButtons.first?.action == .reviewSource,
            "The affected game did not offer a review")
        c.usingPad = true
        c.navigationPriority = NavigationPriority()
        c.displayMode(fullscreen: true)
        func press(_ button: Int, _ player: Int = 0, held: Bool = false) {
            var state = PadState()
            state.buttons[button] = 1
            c.hub.simulate(index: player, state)
            if !held { c.hub.simulate(index: player, PadState()) }
        }
        store.perform(.reviewSource, pad: true)
        try require(
            !c.software.reviewing && store.restriction(.reviewSource) != nil,
            "An untrusted shop opened a controller review")
        store.setTrust(true, for: shop)
        try require(store.status(item) == "Source Change Pending", "The new source has no pending label")
        store.message = nil
        store.preferredAction = .reviewSource
        try await pause(0.16)
        try capture(host.homeView, "source-pending")
        func begin() async throws {
            c.usingPad = true
            c.navigationPriority = NavigationPriority()
            store.preferredAction = .reviewSource
            press(1)
            press(15)
            press(1)
            try await wait("armed source consent") {
                store.controllerPrompt?.armed == true || !c.software.reviewing
            }
            try require(store.controllerPrompt?.armed == true, store.message ?? "Source review stopped")
            try require(
                window.attachedSheet == nil && store.controllerPrompt?.move != nil
                    && store.controllerPrompt?.choseInstall == false && !c.installing, "Unsafe initial focus")
        }
        func pending() throws {
            try require(
                store.controllerPrompt == nil && !c.software.reviewing
                    && store.catalog?.pendingSource(for: item) != nil && !store.installed(item),
                "Consent survived cancellation")
        }
        try await begin()
        try capture(host.homeView, "source-move")
        try require(store.controllerPrompt?.move?.commitURL.lastPathComponent == b, "Wrong destination link")
        press(15, held: true)
        press(1)
        try require(store.controllerPrompt?.choseInstall == true && !c.installing, "Held button confirmed")
        press(3)
        try require(store.controllerPrompt?.detailsPage == 0, "No detailed source view")
        press(15)
        try await pause(0.16)
        try capture(host.homeView, "source-move-details")
        press(3)
        try require(store.controllerPrompt?.choseInstall == false, "Details preserved Accept")
        press(0)
        try pending()
        try await begin()
        c.hub.simulate(index: 1, PadState(), model: .horipad)
        press(15, 1)
        try pending()
        c.hub.simulate(index: 1, nil)
        try await begin()
        press(15)
        c.hub.simulate(index: 0, nil)
        try pending()
        c.hub.simulate(index: 0, PadState(), model: .horipad)
        try await begin()
        c.desktopInput()
        try pending()
        try await begin()
        c.displayMode(fullscreen: false, changing: true)
        try pending()
        c.displayMode(fullscreen: true)
        try await begin()
        let other = ShopStore(personal: c.personal, defaults: c.defaults, testing: true)
        other.setTrust(false, for: shop)
        press(15)
        try pending()
        store.setTrust(true, for: shop)
        try await begin()
        press(15)
        press(1)
        try await wait("source change persisted") { !c.software.reviewing && store.controllerPrompt == nil }
        let record = try store.library.registrations().first { $0.id == shop.id }
        let savedSub = try record?.record.restoring(ShopCatalog(at: root))
        try require(
            savedSub?.catalog.pendingSources.isEmpty == true && !store.installed(item)
                && store.catalog?.pendingSources.isEmpty == true, "Listing consent installed or was lost")
        c.displayMode(fullscreen: false)
        c.usingPad = false
        // Replay the same proposal as a second, untrusted player. Exercise
        // the AppKit sheet, including consent loss and explicit acknowledgement.
        guard let index = store.shops.firstIndex(where: { $0.id == shop.id }) else { throw ShopSourceError.stale }
        store.shops[index] = shop
        store.setTrust(false, for: shop)
        let replay = await store.persist().value
        try require(replay, "Could not restore the synthetic pending state")
        func openReview() async throws -> NSWindow {
            store.perform(.reviewSource, pad: false)
            try await wait("desktop source sheet") {
                shopButton("Accept New Source", in: window.attachedSheet?.contentView) != nil
            }
            guard let sheet = window.attachedSheet, let view = sheet.contentView,
                let accept = shopButton("Accept New Source", in: view),
                let acknowledgement = shopButton(SourceReviewWindow.acknowledgement, in: view)
            else { throw CartridgeError("Incomplete source review") }
            try require(
                acknowledgement.state == .off && !accept.isEnabled && accept.keyEquivalent == "",
                "A desktop review defaulted to accept")
            try require(
                ["Previous repository", "New repository", "Proposed commit", "Cancel"].allSatisfy {
                    shopButton($0, in: view) != nil
                }, "Missing independently built links or cancel")
            try await pause(0.24)
            try capture(view, "source-window")
            acknowledgement.performClick(nil)
            try require(accept.isEnabled, "Acknowledgement did not enable confirmation")
            return sheet
        }
        let canceled = try await openReview()
        window.endSheet(canceled, returnCode: .alertFirstButtonReturn)
        try await wait("canceled desktop review") { !c.software.reviewing && window.attachedSheet == nil }
        try pending()
        let stale = try await openReview()
        store.invalidateConsent()
        window.endSheet(stale, returnCode: .alertSecondButtonReturn)
        try await wait("stale desktop review") { !c.software.reviewing && window.attachedSheet == nil }
        try pending()
        let current = try await openReview()
        window.endSheet(current, returnCode: .alertSecondButtonReturn)
        try await wait("accepted desktop review") { !c.software.reviewing && window.attachedSheet == nil }
        try require(
            store.catalog?.pendingSources.isEmpty == true && !store.installed(item) && !store.trusted,
            "Desktop listing acceptance changed trust or installed software")
        try require(store.controllerAccess.allows(unrelated), "Consent cleared an unrelated game’s approval")
        store.controllerAccess.revoke(unrelated.shop)
        try require(store.savePermissions(), "Could not clean up the synthetic approval")
        print("PASS windowed source review, repository and commit links, lost consent, Cancel and acknowledgement")
        store.selector()
        store.shops.removeAll { $0.id == shop.id }
        store.source = prior
        _ = await store.persist().value
        print(
            "PASS source review, verified details, default Cancel, held input, device switch, disconnect, revocation and listing only"
        )
    }
}
#endif
