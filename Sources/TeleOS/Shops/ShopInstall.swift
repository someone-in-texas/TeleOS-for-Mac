import AppKit
import CartridgeKit

/// A second gate belongs at activation, since a download spans many UI
/// events. A stored receipt or a catalog's self-description is never consent.
struct ShopDecision: Sendable {
    let serial: Int
    let shop: String
    let entry: String
    let revision: ShopRevision?
    let digest: String
    let update: Bool
    let fullscreen: Bool
    let controller: Bool
}

@MainActor
extension ShopStore {
    func approvedPin(_ item: InstalledPackage, afterAccessReview: Bool = false) -> ShopPin? {
        guard let accepted = item.pin, let installed = shops.first(where: { $0.id == accepted.shopKey }) else {
            return nil
        }
        return try? installed.subscription?.updatedPin(for: item, afterAccessReview: afterAccessReview)
    }

    func decision(updating: Bool, pad: Bool) -> ShopDecision? {
        guard let selected, let catalog, let console else { return nil }
        return ShopDecision(
            serial: serial, shop: source, entry: selected.previewKey, revision: current?.reviewed,
            digest: catalog.manifestDigest, update: updating, fullscreen: console.isFullscreen, controller: pad)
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
        try item.package?.info.checkCompatibility(with: Resources.version)
        guard !receipt.controller, !console.isFullscreen, !console.usingPad else { throw CancellationError() }
    }

    func requestInstall(_ action: ShopAction, pad: Bool) {
        guard page == .detail, let console, console.atHome, !console.software.reviewing, let item = selected,
            let catalog, !refreshing.contains(source), let receipt = decision(updating: action == .update, pad: pad)
        else {
            tell("Wait for the shop to finish refreshing.")
            return
        }
        guard !pad, let window = desktop else {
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
        decision: ShopDecision
    ) async throws {
        try authorize(decision)
        guard let console, release.info.kind != .system else { throw CancellationError() }
        try release.info.checkCompatibility(with: Resources.version)
        let installer = GitHubInstaller(
            client: client, personal: console.personal, games: console.games,
            controllers: console.hub.catalog, teleOSVersion: Resources.version)
        console.software.installing = "Preparing \(release.info.title)…"
        console.updateAudio()
        let result = try await installer.install(
            release, updating: previous, pin: pin,
            authorize: { try await self.authorize(decision) },
            progress: { [weak console] text in
                Task { @MainActor [weak console] in
                    if console?.installing == true { console?.software.installing = text }
                }
            })
        console.software.installed(result, release: release)
        installed(release.info, previous: previous)
    }

    private func installed(_ info: ReleaseInfo, previous: InstalledPackage?) {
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

    private func developerAccess(_ access: ShopAccess, window: NSWindow, receipt: ShopDecision) async -> Bool {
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
