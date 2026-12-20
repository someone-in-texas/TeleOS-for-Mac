import CryptoKit
import Foundation

extension XMLElement {
    /// An attribute, a second declaration or a nested field could silently
    /// bypass the minimum. Both schemas use a single root child.
    func minimumTeleOSRequirement() throws -> String? {
        let declarations = try nodes(
            forXPath: ".//*[local-name()='minimumTeleOSVersion'] | .//@*[local-name()='minimumTeleOSVersion']")
        guard !declarations.isEmpty else { return nil }
        guard declarations.count == 1, let item = try single("minimumTeleOSVersion"), item.uri == nil,
            (item.namespaces ?? []).isEmpty, (item.attributes ?? []).isEmpty,
            (item.children ?? []).allSatisfy({ $0.kind == .text }),
            let value = item.stringValue?.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n")),
            (try? PackageVersion(value)) != nil
        else {
            throw CartridgeError(
                "Use one plain <minimumTeleOSVersion>2.0.0</minimumTeleOSVersion> inside the package root.")
        }
        return value
    }

    /// Cartridge review and local play must interpret the same declaration.
    func packageUpdatePolicy(version: String?) throws -> UpdatePolicy? {
        guard attribute(forName: "updatePolicy") == nil else {
            throw CartridgeError("Use a single <updatePolicy> element inside <cartridge>.")
        }
        guard let item = try single("updatePolicy") else { return nil }
        guard (item.attributes ?? []).isEmpty, (item.children ?? []).allSatisfy({ $0.kind == .text }) else {
            throw CartridgeError("Use plain text inside <updatePolicy>.")
        }
        let policy = try UpdatePolicy(
            declaration: (item.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        if policy != .commit, let value = try single("version") {
            guard (value.attributes ?? []).isEmpty, (value.children ?? []).allSatisfy({ $0.kind == .text }) else {
                throw CartridgeError("Use a plain numeric <version> such as 1.4.0 for this update policy.")
            }
        }
        try policy.validate(version: version)
        return policy
    }

    func repositorySource() throws -> GitHubSource? {
        guard let item = try single("repository") else { return nil }
        guard (item.attributes ?? []).isEmpty,
            (item.children ?? []).allSatisfy({ $0.kind == .text }), let address = item.stringValue
        else { throw CartridgeError("Use a single GitHub URL as plain text inside <repository>.") }
        return try GitHubSource(address)
    }
}

/// The same canonical HTTPS name is displayed, reviewed, fetched and saved.
/// Reconstruct it from two ASCII labels rather than passing a submitted URL
/// to a command, web view, redirect handler or Git credential helper.
public struct GitHubSource: Hashable, Codable, Sendable {
    public let slug: String
    public var url: String { "https://github.com/" + slug }
    var cloneURL: String { url + ".git" }
    var folder: String { String(slug.split(separator: "/")[1]) }

    public init(_ input: String, existingClone: Bool = false) throws {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes =
            ["https://github.com/"] + (existingClone ? ["git@github.com:", "ssh://git@github.com/"] : [])
        let error = CartridgeError(
            "Use https://github.com/OWNER/REPOSITORY with no credentials, port, query or extra path.")
        guard value.utf8.count <= 240, value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
            let prefix = prefixes.first(where: { value.lowercased().hasPrefix($0) })
        else { throw error }
        value.removeFirst(prefix.count)
        if value.hasSuffix("/") { value.removeLast() }
        if value.lowercased().hasSuffix(".git") { value.removeLast(4) }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].count <= 39, !parts[0].hasPrefix("-"),
            !parts[0].hasSuffix("-"),
            !parts[0].contains("--"), parts[0].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
            !parts[1].isEmpty, parts[1].count <= 100, !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
            !parts[1].lowercased().hasSuffix(".git"),
            parts[1].allSatisfy({ $0.isLetter || $0.isNumber || "-._".contains($0) })
        else { throw error }
        slug = value
    }

    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        try single.encode(url)
    }
    public init(from decoder: Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }
    public func matches(_ other: Self) -> Bool { slug.lowercased() == other.slug.lowercased() }
}

public enum PackageKind: String, Codable, Sendable, CaseIterable {
    case game, controller, system
    public var label: String {
        switch self {
        case .game: return "Game"
        case .controller: return "Controller"
        case .system: return "TeleOS"
        }
    }
    public var manifest: String {
        switch self {
        case .game: return "cartridge.xml"
        case .controller: return "Controller.xml"
        case .system: return "Resources/Info.plist"
        }
    }
    public static let systemID = "com.someoneintexas.TeleOS"
}

public struct GitRevision: Codable, Equatable, Sendable {
    public let source: GitHubSource
    public let branch: String
    public let commit: String
    public var short: String { String(commit.prefix(10)) }
    public init(source: GitHubSource, branch: String, commit: String) throws {
        guard Self.validBranch(branch), Self.validCommit(commit) else {
            throw CartridgeError("Use a named GitHub branch with a full commit ID.")
        }
        self.source = source
        self.branch = branch
        self.commit = commit
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            source: values.decode(GitHubSource.self, forKey: .source),
            branch: values.decode(String.self, forKey: .branch),
            commit: values.decode(String.self, forKey: .commit))
    }

    static func validCommit(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    }
    static func validBranch(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 220 && !value.hasPrefix("-") && !value.contains("..")
            && value != "HEAD" && !validCommit(value.lowercased())
            && value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._/+".contains($0)) })
            && value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".") && !$0.hasSuffix(".lock")
            }
    }
}

/// Plain text for a consent screen. The full cartridge validator runs on
/// the staged tree before any replacement can enter a library.
public struct ReleaseInfo: Equatable, Sendable {
    public let kind: PackageKind
    public let id: String
    public let title: String
    public let version: String?
    public let minimumTeleOSVersion: String?
    public let updatePolicy: UpdatePolicy?
    public let shopListing: PackageListing?
    public let allowsHTTPS: Bool
    public let repository: GitHubSource?
    public let digest: String
    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// An incompatible package remains visible. Check the running console's
    /// short version independently of the package version or notification rule.
    public func requiresUpgrade(from version: String) -> Bool {
        Self.requiresUpgrade(from: version, minimum: minimumTeleOSVersion)
    }

    public static func requiresUpgrade(from version: String, minimum: String?) -> Bool {
        guard let minimum else { return false }
        guard let current = try? PackageVersion(version), let minimum = try? PackageVersion(minimum)
        else { return true }
        return current < minimum
    }

    public func checkCompatibility(with version: String?) throws {
        if let minimumTeleOSVersion, requiresUpgrade(from: version ?? "") {
            throw CartridgeError(
                "Requires TeleOS \(minimumTeleOSVersion) or later. Update TeleOS in Settings → Updates before installing."
            )
        }
    }

    public init(kind: PackageKind, data: Data) throws {
        self.kind = kind
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw CartridgeError("This manifest is empty or too large.")
        }
        digest = Self.hash(data)
        switch kind {
        case .controller:
            let p = try ControllerProfile(data: data, bundled: false)
            repository = p.repository
            title = p.name
            version = p.version
            minimumTeleOSVersion = p.minimumTeleOSVersion
            updatePolicy = p.updatePolicy
            shopListing = p.shopListing
            id = p.id
            allowsHTTPS = false
        case .system:
            guard data.count <= 131072,
                let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                plist["CFBundleIdentifier"] as? String == PackageKind.systemID,
                plist["CFBundleExecutable"] as? String == "TeleOS",
                let v = plist["CFBundleShortVersionString"] as? String, !v.isEmpty,
                let build = plist["CFBundleVersion"] as? String, !build.isEmpty
            else { throw CartridgeError("This source doesn’t have a compatible TeleOS Info.plist.") }
            title = "TeleOS"
            minimumTeleOSVersion = nil
            updatePolicy = nil
            shopListing = nil
            repository = nil
            version = "\(v) · Build \(build)"
            id = PackageKind.systemID
            allowsHTTPS = false
        case .game:
            guard let xml = String(data: data, encoding: .utf8), !xml.contains("\0"),
                !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY"),
                let root = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]).rootElement(),
                root.name == "cartridge", root.value("schema") == "1",
                let gameID = root.value("id"), Cartridge.validIdentifier(gameID),
                let name = try root.single("title")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                !name.isEmpty, name.count <= 80,
                let runtime = try root.single("runtime"), runtime.value("type") == "web",
                ["offline", "https"].contains(runtime.value("network") ?? "offline")
            else { throw CartridgeError("Use a repository with a valid cartridge.xml at its root.") }
            try LocalFile.validate(runtime.value("root") ?? ".", folder: true)
            let entry = runtime.value("entry") ?? "index.html"
            try LocalFile.validate(entry)
            guard ["html", "htm"].contains((entry as NSString).pathExtension.lowercased()) else {
                throw CartridgeError("The cartridge needs a local HTML entry.")
            }
            allowsHTTPS = runtime.value("network") == "https"
            repository = try root.repositorySource()
            title = name
            id = gameID
            let label = try root.single("version")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            version = label?.isEmpty == true ? nil : label
            minimumTeleOSVersion = try root.minimumTeleOSRequirement()
            updatePolicy = try root.packageUpdatePolicy(version: version)
            shopListing = try PackageListing(package: root)
        }
        guard (version?.count ?? 0) <= (kind == .system ? 64 : 32) else {
            throw CartridgeError("The version is too long to display safely.")
        }
        for text in [title, id, version ?? ""] {
            guard text.utf8.count <= 512,
                text.unicodeScalars.allSatisfy({
                    !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                        && !$0.properties.isBidiControl
                })
            else { throw CartridgeError("The repository has unsafe or oversized display text.") }
        }
    }
}

/// The GitHub ID catches deletion and recreation under the same URL. Re-read
/// all of these fields immediately before accepting a reviewed revision.
public struct GitHubRelease: Equatable, Sendable {
    public let repositoryID: Int64
    public let ownerID: Int64
    public let revision: GitRevision
    public let info: ReleaseInfo
    public let tag: PublishedTag?
    public init(
        repositoryID: Int64, ownerID: Int64, revision: GitRevision, info: ReleaseInfo,
        tag: PublishedTag? = nil
    ) {
        self.repositoryID = repositoryID
        self.ownerID = ownerID
        self.revision = revision
        self.info = info
        self.tag = tag
    }
    public var displayVersion: String {
        if let version = info.version, !version.isEmpty { return version }
        return revision.short
    }
    public func verify(_ expected: Self) throws {
        guard self == expected else {
            throw CartridgeError(
                "GitHub’s repository, branch or content changed. Check again and review the new source before installing."
            )
        }
    }
}

// Hiding a version is separate from muting a whole item. When publishers
// omit version bumps, each newly reviewed commit is independently dismissible.
public struct UpdateReminders: Codable, Equatable, Sendable {
    public private(set) var muted = Set<String>()
    private var hidden = [String: String]()
    public init() {}
    public func isHidden(_ key: String, version: String) -> Bool {
        hidden[key] == version
    }
    public func shows(_ key: String, version: String) -> Bool {
        !muted.contains(key) && !isHidden(key, version: version)
    }
    public mutating func hide(_ key: String, version: String?) { hidden[key] = version }
    public mutating func mute(_ key: String, enabled: Bool) {
        if enabled { muted.insert(key) } else { muted.remove(key) }
    }
}
