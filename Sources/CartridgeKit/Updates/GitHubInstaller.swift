import Foundation

public struct UpdateResult: Sendable {
    public let receipt: InstallReceipt
    public let folder: URL
    public let backup: URL?
    public let application: SystemReplacement?
}

/// Inspect metadata before asking for approval. Only a confirmed release
/// reaches this installer. No package scripts run for games or controllers.
public struct GitHubInstaller: Sendable {
    public let gamesFolder: URL
    public let controllers: ControllerCatalog
    public let games: [Cartridge]
    public let application: URL?
    private let teleOSVersion: String?
    let client: GitHubClient
    var transfer: @Sendable (GitCheckout, GitRevision, GitHubClient, Bool) throws -> Void = {
        try $0.fetch($1, client: $2, shallow: $3)
    }

    public init(
        client: GitHubClient, personal: URL, games: [Cartridge], controllers: ControllerCatalog,
        application: URL? = nil, teleOSVersion: String? = nil
    ) {
        self.client = client
        self.games = games
        self.controllers = controllers
        self.application = application
        self.teleOSVersion = teleOSVersion
        gamesFolder = personal.appendingPathComponent("MyCartridges", isDirectory: true)
    }

    static func temporary(in folder: URL, prefix: String = "TeleOS") throws -> URL {
        let path = folder.appendingPathComponent("." + prefix + "-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return path
    }

    private func checkDestination(_ release: GitHubRelease, old: InstalledPackage?, pin: ShopPin?) throws {
        try release.info.checkCompatibility(with: teleOSVersion)
        if let pin {
            try pin.verify(release)
            let parent = release.info.kind == .game ? gamesFolder : controllers.personal
            guard parent.resolvingSymlinksInPath().path == parent.path,
                old == nil || old?.folder.deletingLastPathComponent().path == parent.standardizedFileURL.path
            else { throw CartridgeError("Install a pinned package only in its local personal library.") }
        }
        if let old {
            try old.checkChannel(pin)
            let file = old.folder.appendingPathComponent(old.kind.manifest)
            guard old.folder.resolvingSymlinksInPath().path == old.folder.path,
                file.resolvingSymlinksInPath().path == file.path,
                try ReleaseInfo.hash(LocalFile.read(file, limit: 8 * 1024 * 1024)) == old.digest
            else { throw CartridgeError("The installed manifest changed. Refresh and review the update again.") }
            guard try old.hasUpdate(release) else { throw CartridgeError("This copy is already up to date.") }
            if let previous = old.checkout {
                guard try GitCheckout(old.folder).revision(requireClean: true) == previous else {
                    throw CartridgeError("Local Git changes need review. Check for updates again.")
                }
            } else if FileManager.default.fileExists(atPath: old.folder.appendingPathComponent(".git").path) {
                throw CartridgeError("A checkout appeared during review. Check again.")
            }
        } else if release.info.kind == .system {
            throw CartridgeError("System updates must match a locally installed checkout.")
        } else if release.info.updatePolicy == .release && release.tag == nil {
            throw CartridgeError("Review a published release before installing this package.")
        }
        if release.info.kind == .game {
            if games.contains(where: {
                $0.id == release.info.id && $0.manifest.deletingLastPathComponent().path != old?.folder.path
            }) {
                throw CartridgeError(
                    "A different game already uses this ID. Its files and saves will stay separate.")
            }
        } else if release.info.kind == .controller {
            if let old {
                guard old.folder.deletingLastPathComponent().path == controllers.personal.standardizedFileURL.path
                else {
                    throw CartridgeError("Only personal controller profiles can be updated.")
                }
            } else if controllers.profiles.contains(where: { $0.id == release.info.id }) {
                throw CartridgeError("This controller is already installed. Check Updates for a newer version.")
            }
        }
    }

    private func checkSource(_ release: GitHubRelease, updating old: InstalledPackage?, pin: ShopPin?) async throws
    {
        let current: GitHubRelease
        if let old {
            current = try await client.candidate(for: old, pin: pin)
        } else if let pin {
            current = try await client.scoped(to: pin).pinnedPackage(
                source: release.revision.source, branch: release.revision.branch, commit: pin.commit,
                kind: release.info.kind, subdirectory: pin.subdirectory)
        } else if release.tag != nil {
            current = try await client.publishedRelease(
                source: release.revision.source, branch: release.revision.branch, kind: release.info.kind)
        } else {
            current = try await client.release(
                source: release.revision.source, branch: release.revision.branch, kind: release.info.kind)
        }
        try current.verify(release)
    }

    private func verifyFiles(_ release: GitHubRelease, in folder: URL, old: InstalledPackage?) throws {
        let info = release.info
        let manifest = try LocalFile.resolve(info.kind.manifest, under: folder)
        let data = try LocalFile.read(manifest, limit: 8 * 1024 * 1024)
        guard try ReleaseInfo(kind: info.kind, data: data) == info else {
            throw CartridgeError("The downloaded manifest differs from the one reviewed.")
        }
        switch info.kind {
        case .game:
            do {
                let game = try Cartridge(at: manifest)
                guard game.id == info.id, game.allowHTTPS == info.allowsHTTPS else {
                    throw CartridgeError("Package identity changed.")
                }
            } catch {
                throw CartridgeError(
                    "The repository needs a playable build. \(error.localizedDescription) Ask the author for a ready-to-play ZIP or have your agent review and build the game separately. No game scripts were run."
                )
            }
        case .controller:
            let catalog = ControllerCatalog(bundled: controllers.bundled, personal: controllers.personal)
            let prior = try old.map { try ControllerProfile(at: $0.folder) }
            if let prior {
                guard prior.id == info.id, catalog.profiles.contains(prior) else {
                    throw CartridgeError("The installed controller changed. Refresh controller types.")
                }
            }
            try catalog.check(ControllerProfile(at: manifest), replacing: prior)
        case .system:
            guard old?.checkout != nil, application != nil else {
                throw CartridgeError("Rebuild from the local TeleOS checkout.")
            }
        }
    }

    private func publishMapping(_ release: GitHubRelease, at folder: URL, old: InstalledPackage?, pin: ShopPin?)
        throws
        -> UpdateResult
    {
        let receipt = InstallReceipt(release, xmlOnly: true, pin: pin)
        let data = try ControllerProfile.read(folder)
        if let old {
            let file = old.folder.appendingPathComponent("Controller.xml")
            let backup = try Self.temporary(in: controllers.personal, prefix: "Mapping-Recovery")
                .appendingPathComponent("Controller.xml")
            try data.write(to: backup, options: .withoutOverwriting)
            do {
                try checkDestination(release, old: old, pin: pin)
                try SystemReplacement.exchange(file, backup)
            } catch {
                try? FileManager.default.removeItem(at: backup.deletingLastPathComponent())
                throw error
            }
            return UpdateResult(receipt: receipt, folder: old.folder, backup: backup, application: nil)
        }
        let installed = try controllers.install(folder)
        return UpdateResult(
            receipt: receipt, folder: controllers.personal.appendingPathComponent(installed.name), backup: nil,
            application: nil)
    }

    private func publishGame(_ release: GitHubRelease, at folder: URL, old: InstalledPackage?, pin: ShopPin?) throws
        -> UpdateResult
    {
        let fm = FileManager.default
        let receipt = InstallReceipt(release, pin: pin)
        if let old, old.folder.deletingLastPathComponent().path == gamesFolder.standardizedFileURL.path {
            // Swap only a direct, non-Git personal subfolder. Preserve all
            // original ZIP contents in a hidden sibling for recovery.
            let backup = try Self.temporary(in: gamesFolder, prefix: "Game-Recovery").appendingPathComponent(
                old.folder.lastPathComponent, isDirectory: true)
            try fm.moveItem(at: folder, to: backup)
            do {
                try checkDestination(release, old: old, pin: pin)
                try SystemReplacement.exchange(old.folder, backup)
            } catch {
                try? fm.removeItem(at: backup.deletingLastPathComponent())
                throw error
            }
            return UpdateResult(receipt: receipt, folder: old.folder, backup: backup, application: nil)
        }
        // Never exchange an arbitrary external directory, which may contain
        // unrelated documents. Install a new personal copy and keep the old one.
        let name = pin?.subdirectory.map { ($0 as NSString).lastPathComponent } ?? release.revision.source.folder
        let target = gamesFolder.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else {
            throw CartridgeError("A folder with this name already exists in MyCartridges.")
        }
        try fm.moveItem(at: folder, to: target)
        return UpdateResult(receipt: receipt, folder: target, backup: old?.folder, application: nil)
    }

    public func install(
        _ release: GitHubRelease, updating old: InstalledPackage? = nil,
        confirmedNativeBuild: Bool = false,
        pin: ShopPin? = nil,
        authorize: @Sendable () async throws -> Void = {},
        progress: @Sendable (String) -> Void = { _ in }
    ) async throws -> UpdateResult {
        let kind = release.info.kind
        guard kind != .system || (confirmedNativeBuild && application != nil && old?.checkout != nil) else {
            throw CartridgeError("Building TeleOS requires separate confirmation.")
        }
        let fm = FileManager.default
        try await authorize()
        try checkDestination(release, old: old, pin: pin)
        progress("Rechecking the reviewed GitHub revision…")
        try await checkSource(release, updating: old, pin: pin)
        let checkout = old?.checkout
        let clone = checkout == nil && kind == .game
        if clone {
            try fm.createDirectory(at: gamesFolder, withIntermediateDirectories: true)
            guard gamesFolder.resolvingSymlinksInPath().path == gamesFolder.path else {
                throw CartridgeError("Install into a local MyCartridges folder without redirected paths.")
            }
        }
        let temp = try Self.temporary(in: clone ? gamesFolder : fm.temporaryDirectory.resolvingSymlinksInPath())
        defer { try? fm.removeItem(at: temp) }
        let repo: GitCheckout
        if let old, checkout != nil {
            repo = GitCheckout(old.folder)
        } else {
            let dir = temp.appendingPathComponent("package", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            repo = try GitCheckout.initialize(dir, revision: release.revision)
        }
        progress("Fetching " + release.revision.short + " from GitHub…")
        try transfer(repo, release.revision, client, checkout == nil)
        if pin?.subdirectory == nil { try repo.checkTree(release) }
        progress("Checking files and package identity…")
        let branchTip = release.tag == nil && pin == nil
        let folder: URL
        if let directory = pin?.subdirectory {
            folder = try repo.exportPackage(release, subdirectory: directory, under: temp)
        } else if let checkout {
            try repo.checkForward(from: checkout, to: release.revision)
            folder = try repo.export(release.revision, under: temp)
        } else if clone {
            try repo.checkoutNew(release.revision, branchTip: branchTip)
            folder = repo.root
        } else {
            // Only extract Controller.xml, even if other files were published.
            folder = temp
            let bytes = try repo.git(["show", release.revision.commit + ":Controller.xml"], limit: 65_536)
            try bytes.write(to: temp.appendingPathComponent("Controller.xml"), options: .withoutOverwriting)
        }
        try verifyFiles(release, in: folder, old: old)
        try Task.checkCancellation()
        var swap: SystemReplacement?
        var committed = false
        defer { if !committed, let swap { try? fm.removeItem(at: swap.previous.deletingLastPathComponent()) } }
        if kind == .system, let application {
            progress("Building and verifying TeleOS. This may take a few minutes…")
            swap = try SystemReplacement.build(
                at: folder, application: application, checkout: repo.root, release: release)
        }
        // The owner, branch or manifest can change during any transfer,
        // including ordinary branch installs from a shop listing.
        try await checkSource(release, updating: old, pin: pin)
        try Task.checkCancellation()
        // Consent can be revoked while a package is downloading. Make this
        // the last suspension point before making anything visible.
        try await authorize()
        try Task.checkCancellation()
        progress("Finishing installation…")
        func activate() throws -> UpdateResult {
            try checkDestination(release, old: old, pin: pin)
            if kind != .system { try verifyFiles(release, in: folder, old: old) }
            try Task.checkCancellation()
            if let checkout {
                try repo.advance(from: checkout, to: release.revision, branchTip: branchTip)
                if let swap { try SystemReplacement.exchange(swap.application, swap.previous) }
                committed = true
                return UpdateResult(
                    receipt: InstallReceipt(release, pin: pin), folder: repo.root, backup: swap?.previous,
                    application: swap)
            }
            if clone { return try publishGame(release, at: folder, old: old, pin: pin) }
            return try publishMapping(release, at: folder, old: old, pin: pin)
        }
        if kind == .system { return try activate() }
        return try LocalShopInstall.withCheckedID(
            release.info.id, in: gamesFolder.deletingLastPathComponent(), excluding: old?.folder, activate)
    }
}
