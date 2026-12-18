import Foundation

/// Stored only in local preferences. Controllers imported from GitHub keep
/// their reviewed XML and this receipt, never a package of executable files.
public struct InstallReceipt: Codable, Sendable, Equatable {
    public let repositoryID: Int64
    public let ownerID: Int64
    public let revision: GitRevision
    public let digest: String
    public let xmlOnly: Bool

    public init(_ release: GitHubRelease, xmlOnly: Bool = false) {
        repositoryID = release.repositoryID
        ownerID = release.ownerID
        revision = release.revision
        digest = release.info.digest
        self.xmlOnly = xmlOnly
    }
    public func accepts(_ release: GitHubRelease) -> Bool {
        release.repositoryID == repositoryID && release.ownerID == ownerID
            && revision.branch == release.revision.branch && revision.source.matches(release.revision.source)
    }
}

public struct InstalledPackage: Sendable, Equatable, Identifiable {
    public let folder: URL
    public let kind: PackageKind
    public let itemID: String
    public let title: String
    public let version: String?
    public let source: GitHubSource
    public let revision: GitRevision?
    public let checkout: GitRevision?
    public var branch: String? { revision?.branch }
    public let digest: String
    public let receipt: InstallReceipt?
    public var id: String { Self.key(kind, itemID) }
    public static func key(_ kind: PackageKind, _ id: String) -> String { kind.rawValue + "." + id }
    public var displayVersion: String {
        version.flatMap { $0.isEmpty ? nil : $0 } ?? revision?.short ?? "Local copy"
    }

    public init(
        folder: URL, kind: PackageKind, installed: GitRevision? = nil, version: String? = nil,
        receipt: InstallReceipt? = nil
    ) throws {
        // Directory enumeration on macOS may return /private/var while
        // Foundation resolves the same temporary folder to /var.
        let folder = folder.standardizedFileURL
        self.folder = folder
        self.kind = kind
        let file = folder.appendingPathComponent(kind.manifest)
        let info = try ReleaseInfo(kind: kind, data: LocalFile.read(file, limit: 8 * 1024 * 1024))
        digest = info.digest
        itemID = info.id
        title = info.title
        self.version = version ?? info.version
        let git = GitCheckout(folder)
        if git.isClone {
            let current = try git.revision()
            if let installed {
                guard current.source.matches(installed.source), current.branch == installed.branch else {
                    throw CartridgeError(
                        "The source or branch changed since installation. Rebuild from the intended checkout before updating."
                    )
                }
            }
            // A deliberate reinstall from a different clone follows its
            // actual origin. Keep the owner pin for the same repository.
            self.receipt = receipt.flatMap {
                $0.revision.source.matches(current.source) && $0.revision.branch == current.branch ? $0 : nil
            }
            checkout = current
            revision = installed ?? current
            source = current.source
        } else if kind == .controller, let receipt, receipt.xmlOnly {
            guard receipt.digest == digest else {
                throw CartridgeError(
                    "This controller mapping has local edits. Keep or back up your edits before importing it again."
                )
            }
            self.receipt = receipt
            revision = receipt.revision
            checkout = nil
            source = receipt.revision.source
        } else {
            guard kind != .system, let packaged = info.repository,
                !FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path)
            else { throw CartridgeError("This copy is managed locally.") }
            self.receipt = nil
            source = packaged
            checkout = nil
            revision = nil
        }
    }

    public func verify(_ release: GitHubRelease) throws {
        guard kind == release.info.kind, itemID == release.info.id else {
            throw CartridgeError("The package ID changed. Keep the existing installation and its saves separate.")
        }
        guard source.matches(release.revision.source), branch == nil || branch == release.revision.branch,
            receipt?.accepts(release) != false
        else {
            throw CartridgeError(
                "The GitHub owner, repository or tracked branch changed. Review the source again before trusting it."
            )
        }
    }
    public func hasUpdate(_ release: GitHubRelease) -> Bool {
        if let revision { return revision.commit != release.revision.commit }
        // A ZIP knows its published version, not its position in the Git graph.
        if let version, !version.isEmpty, let next = release.info.version, !next.isEmpty {
            return version.compare(next, options: [.numeric, .caseInsensitive]) == .orderedAscending
        }
        return digest != release.info.digest
    }
    public func available(_ release: GitHubRelease) throws -> Bool {
        try verify(release)
        guard hasUpdate(release) else { return false }
        if let checkout { return try GitCheckout(folder).isAhead(of: checkout, candidate: release.revision) }
        return true
    }
    public func reminderVersion(_ release: GitHubRelease) -> String {
        if let next = release.info.version, !next.isEmpty, next != version { return next }
        return release.revision.commit
    }
}

public struct UpdateInventory: Sendable {
    public private(set) var packages = [InstalledPackage]()
    public private(set) var issues = [String]()
    public init(
        checkout: URL?, installed: GitRevision?, systemVersion: String,
        games: [Cartridge], controllers: ControllerCatalog, receipts: [String: InstallReceipt]
    ) {
        func append(_ folder: URL, _ kind: PackageKind, _ id: String, _ name: String, _ shared: Bool = false) {
            let key = InstalledPackage.key(kind, id)
            let receipt = receipts[key]
            guard shared || GitCheckout(folder).isClone || (kind == .controller && receipt?.xmlOnly == true) else {
                return
            }
            do {
                let p = try InstalledPackage(
                    folder: folder, kind: kind, installed: kind == .system ? installed : nil,
                    version: kind == .system ? systemVersion : nil, receipt: receipt)
                guard p.itemID == id else { throw CartridgeError("The installed ID changed. Refresh the library.") }
                packages.append(p)
            } catch { issues.append("\(name)  ·  \(error.localizedDescription)") }
        }
        if let checkout { append(checkout, .system, PackageKind.systemID, "TeleOS") }
        for game in games.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
            append(game.manifest.deletingLastPathComponent(), .game, game.id, game.title, game.repository != nil)
        }
        let fm = FileManager.default
        for folder
            in (try? fm.contentsOfDirectory(
                at: controllers.personal, includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: .skipsHiddenFiles)) ?? []
        {
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                let profile = try? ControllerProfile(at: folder), controllers.profiles.contains(profile)
            else { continue }
            append(folder, .controller, profile.id, profile.name, profile.repository != nil)
        }
    }
}
