import Foundation

/// The player's accepted catalog channel. The receipt separately records the
/// package's verified GitHub owner, repository, branch and manifest digest.
public struct ShopPin: Codable, Sendable, Equatable {
    public let shopKey: String
    public let commit: String
    public let subdirectory: String?

    public init(shopKey: String, commit: String, subdirectory: String? = nil) throws {
        guard (1...1024).contains(shopKey.utf8.count),
            shopKey == shopKey.trimmingCharacters(in: .whitespacesAndNewlines),
            shopKey.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                    && !$0.properties.isBidiControl
            }),
            GitRevision.validCommit(commit), commit.contains(where: { $0 != "0" })
        else { throw CartridgeError("Review the shop source and its full pinned commit again.") }
        if let subdirectory { try ShopResources.validate(subdirectory) }
        self.shopKey = shopKey
        self.commit = commit
        self.subdirectory = subdirectory
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            shopKey: values.decode(String.self, forKey: .shopKey),
            commit: values.decode(String.self, forKey: .commit),
            subdirectory: values.decodeIfPresent(String.self, forKey: .subdirectory))
    }

    func verify(_ release: GitHubRelease) throws {
        guard release.info.kind != .system, release.repositoryID > 0, release.ownerID > 0,
            release.revision.commit == commit
        else { throw CartridgeError("The package differs from the reviewed shop pin.") }
        _ = try Self.version(of: release.info)
    }

    /// Every curated update must increase the version, so even a first pin
    /// needs a comparable version regardless of its developer's branch policy.
    static func version(of info: ReleaseInfo) throws -> String {
        guard let version = info.version, (try? PackageVersion(version)) != nil else {
            throw CartridgeError("Shop pins need a numeric package version such as 1.4.0 to check for updates.")
        }
        return version
    }
}

extension InstalledPackage {
    public var pin: ShopPin? { receipt?.pin }

    /// A shop may neither take over a direct installation nor move a pinned
    /// installation to another source. An absent catalog leaves its pin in place.
    func checkChannel(_ next: ShopPin?) throws {
        if pin == nil && next == nil { return }
        guard let pin, let next, pin.shopKey == next.shopKey, pin.subdirectory == next.subdirectory else {
            throw CartridgeError("Check for updates through the original source of this installation.")
        }
        guard pin.commit != next.commit else {
            throw CartridgeError("This package is already at the shop’s reviewed commit.")
        }
    }
}

extension GitCheckout {
    /// The repository lives in disposable staging. Validate and check out only
    /// the selected subtree, so the installation never contains the parent
    /// repository, its Git metadata, or files from sibling packages.
    func exportPackage(_ release: GitHubRelease, subdirectory: String, under temporary: URL) throws -> URL {
        try ShopResources.validate(subdirectory)
        let tree = release.revision.commit + ":" + subdirectory
        let files = try git(["ls-tree", "-r", "-l", "-z", tree], limit: 16 * 1024 * 1024)
        try Self.validateTree(files, kind: release.info.kind)
        let target = temporary.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        if release.info.kind == .controller {
            let bytes = try git(["show", tree + "/Controller.xml"], limit: 65_536)
            try bytes.write(to: target.appendingPathComponent("Controller.xml"), options: .withoutOverwriting)
        } else {
            let env = ["GIT_INDEX_FILE": temporary.appendingPathComponent("index").path]
            try git(["read-tree", tree], env: env)
            try git(["checkout-index", "--all", "--prefix=" + target.path + "/"], env: env, timeout: 240)
        }
        return target
    }
}
