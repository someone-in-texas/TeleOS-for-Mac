import AppKit
import CartridgeKit

/// A second gate belongs at activation, since a download spans many UI
/// events. A stored receipt or a catalog's self-description is never consent.
struct ShopDecision: Sendable, Equatable {
    let serial: Int
    let shop: String
    let entry: String
    let revision: ShopRevision?
    let digest: String
    let update: Bool
    let fullscreen: Bool
    let controller: Bool
    let trustedGame: ShopGameOffer?
    var sourceReview: SourceRequest?
}

extension Storefront {
    /// Reopen local XML from disk. A saved manifest is for browsing only.
    /// Ask GitHub about the verified source, including its current visibility,
    /// ancestry and catalog policy. Ignore a README-only change if the shop's
    /// policy still offers exactly the approved catalog.
    func verifyCatalog(in library: ShopLibrary, login: Bool, client: GitHubClient? = nil) async throws {
        guard let subscription else { throw CancellationError() }
        guard let reviewed else {
            guard let root = registration.record.local, root == subscription.catalog.root else {
                throw CartridgeError("Check the original shop folder.")
            }
            let live = try ShopCatalog(at: root)
            if !matchesCatalog(live) {
                guard try registration.record.offers(live, reviewed: nil) else { throw UnpublishedChange() }
                throw CartridgeError("The local shop changed. Refresh it and review the listing again.")
            }
            return
        }
        let transfer = try ShopTransfer(
            cache: library.catalogs(), client: client ?? GitHubClient(useGitHubCLI: login))
        let next = try await transfer.fetch(
            source: reviewed.revision.source, previous: reviewed, policy: registration.record.policy,
            reusing: subscription)
        defer {
            if next.revision != reviewed { try? ShopTransfer.prune(next.revision, in: library.catalogs()) }
        }
        try Task.checkCancellation()
        try checkCatalog(next.catalog, revision: next.revision)
    }

    /// Compare before normal update filtering. Even a same-version change to
    /// a pin or access requirement invalidates the current confirmation.
    func checkCatalog(_ latest: ShopCatalog, revision: ShopRevision) throws {
        guard let reviewed, reviewed.accepts(revision) else {
            throw CartridgeError("Check the original shop source and owner.")
        }
        if matchesCatalog(latest), reviewed == revision || registration.record.policy == .version { return }
        guard try registration.record.offers(latest, reviewed: revision) else { throw UnpublishedChange() }
        throw CartridgeError("The shop changed. Refresh it and review the new version.")
    }
}

@MainActor
extension ShopStore {
    func approvedPin(_ item: InstalledPackage, afterAccessReview: Bool = false) -> ShopPin? {
        guard let accepted = item.pin, let installed = shops.first(where: { $0.id == accepted.shopKey }) else {
            return nil
        }
        return try? installed.subscription?.updatedPin(for: item, afterAccessReview: afterAccessReview)
    }

    /// A Settings update follows the exact same shop pin as its detail page.
    /// Check the live catalog and make sure the saved selection didn't change
    /// while the request was in flight.
    func checkPinnedUpdate(_ item: InstalledPackage, pin: ShopPin) async throws {
        guard let console, !loading, let shop = shops.first(where: { $0.id == pin.shopKey }),
            approvedPin(item) == pin
        else { throw CancellationError() }
        try await shop.verifyCatalog(in: library, login: console.software.useLogin)
        try Task.checkCancellation()
        guard !loading, approvedPin(item) == pin, let current = shops.first(where: { $0.id == pin.shopKey }),
            current.reviewed == shop.reviewed, current.catalog?.manifestDigest == shop.catalog?.manifestDigest
        else { throw CancellationError() }
    }

    func decision(updating: Bool, pad: Bool) -> ShopDecision? {
        guard let selected, let catalog, let console else { return nil }
        return ShopDecision(
            serial: serial, shop: source, entry: selected.previewKey, revision: current?.reviewed,
            digest: catalog.manifestDigest, update: updating, fullscreen: console.isFullscreen, controller: pad,
            trustedGame: trustedOffer(updating: updating))
    }

    func authorize(_ receipt: ShopDecision) throws {
        guard !Task.isCancelled, serial == receipt.serial, source == receipt.shop,
            selected?.previewKey == receipt.entry, current?.reviewed == receipt.revision,
            catalog?.manifestDigest == receipt.digest, active, page == .detail, let console,
            console.state == .home, !console.changingMode, !console.poweringOff, console.reader == nil,
            console.isFullscreen == receipt.fullscreen, console.session == nil, !console.gallery.writing,
            let window = console.host?.window, window.attachedSheet == nil, !window.isMiniaturized,
            !console.interactive || (NSApp.isActive && window.isKeyWindow && NSApp.modalWindow == nil),
            let item = selected, item.kind != .system, installed(item) == receipt.update
        else { throw CancellationError() }
        if case .repository = item.source, !console.software.receiptsValid { throw CancellationError() }
        if let request = receipt.sourceReview {
            guard receipt.trustedGame == nil,
                request == (try? makeSourceRequest(replacing: request.offer.replacing)),
                !receipt.controller || request.offer.allowsController
            else { throw ShopSourceError.stale }
        } else if catalog?.pendingSource(for: item) != nil {
            throw ShopSourceError.pending
        }
        if let offer = receipt.trustedGame {
            guard !refreshing.contains(source), trustedOffer(updating: receipt.update) == offer else {
                throw CancellationError()
            }
        }
        // A direct update can target a different revision than this listing.
        // The installer validates the exact fresh release before activation.
        if receipt.sourceReview != nil {
            try item.package?.info.checkCompatibility(with: Resources.version)
        } else if receipt.update {
            if let minimum = requiredUpgrade(item) {
                throw CartridgeError("Update TeleOS to \(minimum) or later in Settings → Updates.")
            }
        } else {
            try item.package?.info.checkCompatibility(with: Resources.version)
        }
        if receipt.controller {
            try authorizeController(receipt)
        } else if console.isFullscreen || console.usingPad {
            throw CancellationError()
        }
    }

    /// Called by the standard installer both before transfer and immediately
    /// before activation. A new shop revision never inherits the approval.
    func checkActivation(_ decision: ShopDecision, release: GitHubRelease, pin: ShopPin?) async throws {
        try authorize(decision)
        guard let shop = current, let console else { throw CancellationError() }
        if let offer = decision.trustedGame { try offer.verify(release, pin: pin) }
        if let move = decision.sourceReview {
            guard move.offer.replacing, pin == move.offer.pin, release.info == move.offer.preview.info,
                release.revision == move.offer.preview.revision
            else { throw ShopSourceError.stale }
        }
        if decision.controller {
            guard let prompt = controllerPrompt, prompt.working, prompt.choseInstall,
                decision.trustedGame != nil || decision.sourceReview?.offer.replacing == true
                    || (selected?.release == release && pin != nil && pin == prompt.review?.receipt.pin)
            else { throw CancellationError() }
        }
        try await shop.verifyCatalog(in: library, login: console.software.useLogin)
        try authorize(decision)
    }

    func requestInstall(_ action: ShopAction, pad: Bool) {
        guard page == .detail, let console, console.atHome, !console.software.reviewing, let item = selected,
            let catalog, !refreshing.contains(source), let receipt = decision(updating: action == .update, pad: pad)
        else {
            tell("Wait for the shop to finish refreshing.")
            return
        }
        if pad {
            beginControllerInstall(action, decision: receipt)
            return
        }
        guard inputPlayer == nil, let window = desktop else {
            tell("Use a keyboard or mouse in a normal window to install.")
            return
        }
        guard console.session == nil, !console.gallery.writing else {
            tell("Close your game and let screenshots finish saving before installing.")
            return
        }
        guard (action == .update) == installed(item) else {
            tell("Check the installation again.")
            return
        }
        if let problem = restriction(action) {
            tell(problem)
            return
        }
        if let offer = receipt.trustedGame, action == .install || action == .update {
            confirmTrustedGame(offer, decision: receipt, in: window)
            return
        }
        let old = action == .update ? package(item) : nil
        if action == .update && old == nil {
            tell("This copy is managed separately.")
            return
        }
        let login = console.software.useLogin
        console.software.stop()
        console.software.reviewing = true
        console.hub.releaseInputs()
        stopArt()
        Task {
            defer { endReview() }
            do {
                try authorize(receipt)
                if let access = item.access {
                    guard action == .access || old != nil,
                        await developerAccess(access, window: window, receipt: receipt)
                    else { return }
                    try authorize(receipt)
                    if item.package == nil {
                        client = nil
                        loadVisible(force: true)
                        tell("Checking your access. Review the package before installation.")
                        return
                    }
                } else if action == .access {
                    return
                }
                switch item.source {
                case .folder(let path):
                    guard old == nil, let info = item.package?.info else { return }
                    let local = try await lookup(in: window, title: "Checking local files…", subtitle: info.title) {
                        try LocalShopInstall(catalog: catalog, entry: item, teleOSVersion: Resources.version)
                    }
                    try authorize(receipt)
                    guard
                        await confirmLocal(
                            info, digest: local.digest, folder: catalog.root.appendingPathComponent(path),
                            in: window)
                    else { return }
                    try authorize(receipt)
                    console.software.installing = "Checking and copying \(info.title)…"
                    _ = try await local.install(
                        personal: console.personal, games: console.games,
                        controllers: console.hub.catalog, authorize: { try await self.authorize(receipt) })
                    installed(info, previous: nil)
                case .repository(let repo):
                    guard let approved = item.release, let sub = current?.subscription else {
                        loadVisible(force: true)
                        tell("Check the listing before installation.")
                        return
                    }
                    let pin: ShopPin?
                    if let old {
                        guard repo.matches(old.source), update(item) != nil else {
                            throw CartridgeError("Review the source of your installed copy in Settings → Updates.")
                        }
                        pin = try sub.updatedPin(for: old, afterAccessReview: item.access != nil)
                    } else {
                        pin = try sub.pin(for: item)
                    }
                    if let old, old.pin != nil && pin == nil {
                        throw CartridgeError("Updates follow the shop you originally chose.")
                    }
                    let official = GameGallery.recognizes(receipt.revision)
                    let (client, release) = try await lookup(
                        in: window, title: "Checking GitHub…", subtitle: repo.url
                    ) {
                        let base = try GitHubClient(useGitHubCLI: login)
                        let client = official ? base.requiringPublicSources() : base
                        let fresh: GitHubRelease
                        if let old {
                            fresh = try await client.candidate(for: old, pin: pin)
                            guard try old.available(fresh) else {
                                throw CartridgeError("Your installed version is current.")
                            }
                            if pin != nil { try old.verifyPinnedUpdate(fresh, preview: approved) }
                            if let tag = approved.tag, tag.name == fresh.tag?.name, tag != fresh.tag {
                                throw CartridgeError("The release tag moved. Review this game’s source again.")
                            }
                        } else {
                            if let pin {
                                fresh = try await client.pinnedPackage(
                                    source: repo, commit: pin.commit,
                                    kind: item.kind, subdirectory: pin.subdirectory)
                            } else {
                                fresh = try await client.newPackage(source: repo, kind: item.kind)
                            }
                            try fresh.verify(approved)
                        }
                        return (client, fresh)
                    }
                    try authorize(receipt)
                    if let old {
                        try console.software.record(
                            release, for: old, available: true, afterAccessReview: item.access != nil)
                    }
                    try release.info.checkCompatibility(with: Resources.version)
                    let review = RepositoryReview(release, updating: old, pin: pin)
                    guard await review.confirm(in: window) else { return }
                    try authorize(receipt)
                    try await activate(client, release: release, pin: pin, previous: old, decision: receipt)
                }
            } catch is CancellationError {
                tell("Installation canceled")
            } catch {
                let alert = NSAlert()
                alert.messageText = "Installation paused"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "OK")
                if active, window.attachedSheet == nil { _ = await alert.beginSheetModal(for: window) }
            }
        }
    }

    func activate(
        _ client: GitHubClient, release: GitHubRelease, pin: ShopPin?, previous: InstalledPackage?,
        decision: ShopDecision, migration: ShopSourceApproval? = nil
    ) async throws {
        try authorize(decision)
        guard (migration == nil) == (decision.sourceReview == nil),
            migration?.review.offer == decision.sourceReview?.offer,
            let console, release.info.kind != .system
        else { throw CancellationError() }
        try release.info.checkCompatibility(with: Resources.version)
        let installer = GitHubInstaller(
            client: client, personal: console.personal, games: console.games,
            controllers: console.hub.catalog, teleOSVersion: Resources.version)
        console.software.installing = decision.progress ?? "Preparing \(release.info.title)…"
        console.updateAudio()
        let result = try await installer.install(
            release, updating: previous, pin: pin, migration: migration,
            authorize: { try await self.checkActivation(decision, release: release, pin: pin) },
            progress: { [weak console] text in
                Task { @MainActor [weak console] in
                    if console?.installing == true && decision.trustedGame == nil {
                        console?.software.installing = text
                    }
                }
            })
        guard console.software.installed(result, release: release) else { throw ShopSourceError.ineligible }
        installed(release.info, previous: previous)
    }

    func installed(_ info: ReleaseInfo, previous: InstalledPackage?) {
        guard let console else { return }
        if info.kind == .game {
            console.usePersonalCopy(of: previous)
            console.reloadLibrary(focus: info.id)
            console.tool = .shops
        } else {
            console.hub.refreshProfiles()
        }
        preferredAction = nil
        rememberAction()
        tell(info.title + (previous == nil ? " installed" : " updated"))
        console.audio.play(.select)
    }

    func endReview() {
        guard let console else { return }
        console.software.installing = nil
        console.software.reviewing = false
        console.hub.releaseInputs()
        console.software.refresh(online: false)
        console.updateAudio()
    }

    func developerAccess(_ access: ShopAccess, window: NSWindow, receipt: ShopDecision) async -> Bool {
        let alert = NSAlert()
        alert.messageText = access.purpose.title + "?"
        alert.informativeText = """
            \(access.destination.absoluteString)

            This website is operated by the developer. TeleOS doesn’t process payments, check your age or send your information. After the developer grants access, use your own GitHub account to review the package here.
            """
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open in Browser")
        alert.addButton(withTitle: "Check GitHub Access")
        let result = await alert.beginSheetModal(for: window)
        guard (try? authorize(receipt)) != nil else { return false }
        if result == .alertSecondButtonReturn { NSWorkspace.shared.open(access.destination) }
        return result == .alertThirdButtonReturn
    }

    private func confirmLocal(_ info: ReleaseInfo, digest: String, folder: URL, in window: NSWindow) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Install an independent local copy?"
        var body = "\(info.title)  ·  \(info.id)\n"
        if let version = info.version { body += "Version \(version)\n" }
        if let minimum = info.minimumTeleOSVersion { body += "Requires TeleOS \(minimum) or later\n" }
        body += "\(folder.path)\n\nReviewed folder  ·  \(digest)\n\n"
        if info.kind == .controller {
            body += "Only Controller.xml will be copied. A mapping changes how your controller works."
        } else {
            body +=
                "The game runs HTML and JavaScript at launch. "
                + (info.allowsHTTPS ? "It requests HTTPS access." : "It plays offline.")
        }
        if let url = info.repository { body += "\nThe developer lists \(url.url) for updates." }
        alert.informativeText = body
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Install Copy")
        return await alert.beginSheetModal(for: window) == .alertSecondButtonReturn
    }
}
