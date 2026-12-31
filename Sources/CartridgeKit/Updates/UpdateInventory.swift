import Darwin
import Foundation

/// Stored only in local preferences. Controllers imported from GitHub keep
/// their reviewed XML and this receipt, never a package of executable files.
public struct InstallReceipt: Codable, Sendable, Equatable {
    public let repositoryID: Int64
    public let ownerID: Int64
    public let revision: GitRevision
    public let digest: String
    public let xmlOnly: Bool
    public let tag: PublishedTag?
    public let pin: ShopPin?

    public init(_ release: GitHubRelease, xmlOnly: Bool = false, pin: ShopPin? = nil) {
        repositoryID = release.repositoryID
        ownerID = release.ownerID
        revision = release.revision
        digest = release.info.digest
        self.xmlOnly = xmlOnly
        tag = release.tag
        self.pin = pin
    }
    public func accepts(_ release: GitHubRelease) -> Bool {
        release.repositoryID == repositoryID && release.ownerID == ownerID
            && revision.branch == release.revision.branch && revision.source.matches(release.revision.source)
    }
}

/// A moved library can outlive its receipts. An empty marker can only
/// prevent fallback to a direct update. It never supplies a source or pin.
enum ShopPinMarker {
    private static let file = ".git/teleos-shop-pin"
    private static let attribute = "com.someoneintexas.TeleOS.shop-pin"

    /// Mark only a new, private stage. Directory metadata leaves XML imports
    /// and exported game files untouched. Copies that strip metadata lose it.
    static func mark(_ stage: URL, checkout: Bool) throws {
        let root = try ShopResources(root: stage).root
        let failed = CartridgeError("Couldn’t preserve the shop update channel on this volume.")
        if checkout {
            let fd = open(
                root.appendingPathComponent(file).path,
                O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
            guard fd >= 0, close(fd) == 0 else { throw failed }
        } else {
            let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard fd >= 0 else { throw failed }
            defer { close(fd) }
            guard fsetxattr(fd, attribute, nil, 0, 0, XATTR_CREATE) == 0,
                fgetxattr(fd, attribute, nil, 0, 0, 0) == 0
            else { throw failed }
        }
    }

    static func require(_ folder: URL, checkout: Bool) throws {
        if checkout {
            var status = stat()
            guard lstat(folder.appendingPathComponent(file).path, &status) == 0,
                status.st_mode & S_IFMT == S_IFREG, status.st_nlink == 1, status.st_size == 0
            else { throw ShopSourceError.ineligible }
        } else {
            guard getxattr(folder.path, attribute, nil, 0, 0, XATTR_NOFOLLOW) == 0 else {
                throw ShopSourceError.ineligible
            }
        }
    }

    static func checkDirect(_ folder: URL, checkout: Bool) throws {
        let missing = CartridgeError("This copy needs its original shop receipt for updates.")
        let unreadable = CartridgeError("Couldn’t verify this copy’s update channel on this volume.")
        if checkout {
            var status = stat()
            if lstat(folder.appendingPathComponent(file).path, &status) == 0 { throw missing }
            guard errno == ENOENT else { throw unreadable }
        }
        if getxattr(folder.path, attribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0 { throw missing }
        guard errno == ENOATTR else { throw unreadable }
    }
}

/// A check is never installation consent. Remember a shared copy's first
/// matching commit or a seen release tag separately from accepted receipts.
public struct UpdateObservation: Codable, Equatable, Sendable {
    let installedDigest: String
    let installedRevision: GitRevision?
    let revision: GitRevision
    let repositoryID: Int64
    let ownerID: Int64
    let tag: PublishedTag?

    public init?(_ release: GitHubRelease, for package: InstalledPackage) {
        let shared = package.updatePolicy == .commit && package.revision == nil
        guard (shared && release.info.digest == package.digest) || release.tag != nil else { return nil }
        installedDigest = package.digest
        installedRevision = package.revision
        revision = release.revision
        ownerID = release.ownerID
        repositoryID = release.repositoryID
        tag = release.tag
    }

    public func applies(to item: InstalledPackage) -> Bool {
        installedDigest == item.digest && installedRevision == item.revision
            && revision.source.matches(item.source)
    }

    public func verify(_ release: GitHubRelease) throws {
        guard repositoryID == release.repositoryID, ownerID == release.ownerID,
            revision.source.matches(release.revision.source), revision.branch == release.revision.branch
        else {
            throw CartridgeError("The GitHub source changed since the last check. Review the repository again.")
        }
        if let tag, tag.name == release.tag?.name, tag.commit != release.revision.commit {
            throw CartridgeError("A previously seen release tag moved. Ask the author for a new version.")
        }
    }
}

public struct InstalledPackage: Sendable, Equatable, Identifiable {
    public let folder: URL
    public let kind: PackageKind
    public let itemID: String
    public let title: String
    public let version: String?
    public let updatePolicy: UpdatePolicy?
    public private(set) var observation: UpdateObservation?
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
        receipt: InstallReceipt? = nil, observation: UpdateObservation? = nil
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
        self.version = receipt?.pin == nil ? version ?? info.version : info.version
        updatePolicy = info.updatePolicy
        let git = GitCheckout(folder)
        if kind != .system, receipt?.pin == nil {
            try ShopPinMarker.checkDirect(folder, checkout: git.isClone)
        }
        if let receipt, let pin = receipt.pin {
            // A curated package must never fall through to a branch check,
            // even after a local edit, a replaced clone or a missing .git.
            let changed = CartridgeError("The pinned installation changed. Review its files and source again.")
            guard kind != .system, receipt.ownerID > 0, receipt.repositoryID > 0,
                receipt.revision.commit == pin.commit, receipt.digest == digest,
                receipt.xmlOnly == (kind == .controller),
                info.updatePolicy != .release || receipt.tag != nil,
                receipt.tag == nil
                    || (receipt.tag?.commit == pin.commit && receipt.tag?.matches(version: info.version) == true)
            else { throw changed }
            if kind == .game && pin.subdirectory == nil {
                guard git.isClone, try git.revision() == receipt.revision else { throw changed }
                checkout = receipt.revision
            } else {
                guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path)
                else { throw changed }
                checkout = nil
            }
            self.receipt = receipt
            revision = receipt.revision
            source = receipt.revision.source
        } else if git.isClone {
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
        if let observation, observation.applies(to: self) { self.observation = observation }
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
        try observation?.verify(release)
        if let tag = receipt?.tag, tag.name == release.tag?.name, tag.commit != release.revision.commit {
            throw CartridgeError("The installed release tag moved. Ask the author for a new version.")
        }
    }
    private var resolver: PackageUpdateResolver {
        PackageUpdateResolver(
            policy: pin == nil ? updatePolicy : .version, version: version,
            commit: revision?.commit ?? (updatePolicy == .commit ? observation?.revision.commit : nil),
            digest: digest)
    }
    /// A catalog preview only knows the incoming policy. When leaving the
    /// release channel, invite a fresh tag check before desktop approval.
    private func needsReleaseCheck(_ preview: GitHubRelease) -> Bool {
        pin != nil && updatePolicy == .release && preview.info.updatePolicy != .release && preview.tag == nil
    }

    public func canReviewUpdate(_ preview: GitHubRelease) throws -> Bool {
        guard needsReleaseCheck(preview) else { return try hasUpdate(preview) }
        try verify(preview)
        return try resolver.offers(
            version: preview.info.version, commit: preview.revision.commit, digest: preview.info.digest)
    }

    /// Only the missing evidence required by the installed release policy
    /// can be added to the preview. The installer rechecks the complete result.
    public func verifyPinnedUpdate(_ fresh: GitHubRelease, preview: GitHubRelease) throws {
        guard pin != nil, try hasUpdate(fresh) else {
            throw CartridgeError("Review a newer pin from the original shop.")
        }
        guard needsReleaseCheck(preview) else { return try fresh.verify(preview) }
        try fresh.verify(
            GitHubRelease(
                repositoryID: preview.repositoryID, ownerID: preview.ownerID, revision: preview.revision,
                info: preview.info, tag: fresh.tag))
    }

    public func hasUpdate(_ release: GitHubRelease) throws -> Bool {
        try verify(release)
        if pin != nil {
            // A curated revision must also be a newer software version, even
            // for developers who normally alert on every branch commit.
            if updatePolicy == .release || release.info.updatePolicy == .release {
                guard let tag = release.tag, tag.commit == release.revision.commit,
                    tag.matches(version: release.info.version)
                else { throw CartridgeError("Review the published release matching this shop pin.") }
            }
            return try resolver.offers(
                version: release.info.version, commit: release.revision.commit, digest: release.info.digest)
        }
        return try resolver.offers(
            version: release.info.version, commit: release.revision.commit, digest: release.info.digest,
            tag: release.tag)
    }
    public func available(_ release: GitHubRelease) throws -> Bool {
        guard try hasUpdate(release) else { return false }
        if let checkout { return try GitCheckout(folder).isAhead(of: checkout, candidate: release.revision) }
        return true
    }
    public func reminderVersion(_ release: GitHubRelease) -> String {
        resolver.reminder(version: release.info.version, commit: release.revision.commit)
    }
}

public struct UpdateInventory: Sendable {
    public private(set) var packages = [InstalledPackage]()
    public private(set) var issues = [String]()
    public init(
        checkout: URL?, installed: GitRevision?, systemVersion: String,
        games: [Cartridge], controllers: ControllerCatalog, receipts: [String: InstallReceipt],
        observations: [String: UpdateObservation] = [:]
    ) {
        func append(_ folder: URL, _ kind: PackageKind, _ id: String, _ name: String, _ shared: Bool = false) {
            let key = InstalledPackage.key(kind, id)
            let receipt = receipts[key]
            guard
                shared || GitCheckout(folder).isClone || receipt?.pin != nil
                    || (kind == .controller && receipt?.xmlOnly == true)
            else {
                return
            }
            do {
                let p = try InstalledPackage(
                    folder: folder, kind: kind, installed: kind == .system ? installed : nil,
                    version: kind == .system ? systemVersion : nil, receipt: receipt,
                    observation: observations[key])
                guard p.itemID == id else { throw CartridgeError("The installed ID changed. Refresh the library.") }
                packages.append(p)
            } catch { issues.append("\(name)  ·  \(error.localizedDescription)") }
        }
        if let checkout { append(checkout, .system, PackageKind.systemID, "TeleOS") }
        for game in games.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
            append(game.manifest.deletingLastPathComponent(), .game, game.id, game.title, game.repository != nil)
        }
        let fm = FileManager.default
        let folders =
            (try? fm.contentsOfDirectory(
                at: controllers.personal, includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: .skipsHiddenFiles)) ?? []
        var seen = Set<String>()
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                let profile = try? ControllerProfile(at: folder), controllers.profiles.contains(profile),
                seen.insert(profile.id).inserted
            else { continue }
            append(folder, .controller, profile.id, profile.name, profile.repository != nil)
        }
    }
}
