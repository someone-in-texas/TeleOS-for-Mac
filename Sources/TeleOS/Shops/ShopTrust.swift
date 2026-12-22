import AppKit
import CartridgeKit

@MainActor
extension ShopStore {
    private func trustKey(_ shop: Storefront) -> String {
        trustPrefix + shop.registration.record.trustKey
    }

    /// Read through to the saved choice, including at final activation.
    /// Only a missing override can use the official Gallery default.
    func trusts(_ shop: Storefront) -> Bool {
        guard !shop.sample else { return false }
        let key = trustKey(shop)
        guard let value = defaults.object(forKey: key) else { return shop.registration.record.trustedByDefault }
        return value as? String == "trusted"
    }

    var trusted: Bool { current.map(trusts) == true }

    @discardableResult
    func setTrust(_ enabled: Bool, for shop: Storefront) -> Bool {
        guard !shop.sample else { return false }
        invalidateConsent()
        let key = trustKey(shop)
        let value = enabled ? "trusted" : "review"
        defaults.set(value, forKey: key)
        guard defaults.string(forKey: key) == value else {
            tell("Couldn’t save this shop’s setting. Check your preferences.")
            return false
        }
        objectWillChange.send()
        return true
    }

    func trustedOffer(updating: Bool) -> ShopGameOffer? {
        guard !loading, !saveBlocked, let shop = current, trusts(shop), let subscription = shop.subscription,
            let item = selected, installed(item) == updating else { return nil }
        let previous = updating ? package(item) : nil
        if updating && (previous == nil || update(item) == nil) { return nil }
        return ShopGameOffer(
            subscription: subscription, listing: item.id, updating: previous, runningVersion: Resources.version)
    }

    func acknowledgeTrust(_ shop: Storefront, in window: NSWindow) async -> Bool {
        let warning = NSAlert()
        warning.alertStyle = .warning
        warning.messageText = "Trust this shop for games?"
        let origin = shop.reviewed?.revision.source.url ?? shop.registration.record.local?.path ?? shop.name
        warning.informativeText = """
            \(shop.name)
            \(origin)

            Anyone with a controller can install and update games from this shop without reviewing each source. This includes future listings. Games run code and may access the internet.

            You can turn this off in Settings → Manage Shops.
            """
        warning.addButton(withTitle: "Cancel")
        warning.addButton(withTitle: "Trust Shop")
        return await warning.beginSheetModal(for: window) == .alertSecondButtonReturn
    }
}

extension ShopDecision {
    var progress: String? {
        guard let game = trustedGame else { return nil }
        return (update ? "Updating " : "Installing ") + game.info.title + "…"
    }

    var button: String { update ? "Update Game" : "Install Game" }
}

@MainActor
extension ShopStore {
    /// Keyboard and mouse use a short native confirmation. The controller
    /// uses the same frozen offer on a separate, full-screen prompt.
    func confirmTrustedGame(_ game: ShopGameOffer, decision: ShopDecision, in window: NSWindow) {
        guard let console, let shop = current else { return }
        console.software.stop()
        stopNetwork()
        console.software.reviewing = true
        console.hub.releaseInputs()
        Task {
            defer { endReview() }
            do {
                try authorize(decision)
                let alert = NSAlert()
                alert.messageText = (decision.update ? "Update " : "Install ") + game.info.title + "?"
                let version = game.info.version.map { "  ·  v" + $0 } ?? ""
                let access = game.info.allowsHTTPS ? "This game requests HTTPS access." : "Plays offline."
                alert.informativeText = shop.name + version + "\n\n" + access
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: decision.button)
                guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn else { return }
                try await installTrustedGame(game, decision: decision)
            } catch is CancellationError {
                tell("Installation canceled")
            } catch {
                tell("Couldn’t install this game. Refresh the shop and check the game’s source in About.")
            }
        }
    }

    func installTrustedGame(_ game: ShopGameOffer, decision: ShopDecision) async throws {
        try authorize(decision)
        guard decision.trustedGame == game, let console, let shop = current, let catalog, let item = selected
        else { throw CancellationError() }
        console.software.installing = decision.progress
        console.updateAudio()
        let login = console.software.useLogin
        let library = library
        if let preview = game.release {
            let base = try await Task.detached(priority: .userInitiated) {
                try GitHubClient(useGitHubCLI: login)
            }.value
            try authorize(decision)
            let client = shop.gallerySource ? base.requiringPublicSources() : base
            let release: GitHubRelease
            if let previous = game.previous {
                release = try await client.candidate(for: previous, pin: game.pin)
                try authorize(decision)
                try game.verify(release, pin: game.pin)
                try console.software.record(release, for: previous)
            } else {
                // The installer verifies this exact release before download
                // and again before activation, including unpinned listings.
                release = preview
            }
            try await activate(client, release: release, pin: game.pin, previous: game.previous, decision: decision)
        } else {
            let local = try await Task.detached(priority: .userInitiated) {
                try LocalShopInstall(catalog: catalog, entry: item, teleOSVersion: Resources.version)
            }.value
            try authorize(decision)
            _ = try await local.install(
                personal: console.personal, games: console.games, controllers: console.hub.catalog,
                authorize: {
                    try await self.authorize(decision)
                    try await shop.verifyCatalog(in: library, login: login)
                    try await self.authorize(decision)
                })
            installed(game.info, previous: nil)
        }
    }
}
