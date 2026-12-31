import Foundation

/// A curator can narrow an upstream source by its stable numeric GitHub
/// identifiers. These values are constraints only. They never convey trust.
public struct ShopIdentity: Sendable, Equatable, Codable {
    public let owner: Int64
    public let repository: Int64
    var key: String { "\(owner)/\(repository)" }

    init(owner: Int64, repository: Int64) {
        self.owner = owner
        self.repository = repository
    }

    init(_ node: XMLElement) throws {
        try node.check(["owner", "repository"])
        func number(_ name: String) throws -> Int64 {
            let raw = try node.field(name, limit: 19)
            guard let value = Int64(raw), value > 0, String(value) == raw else {
                throw CartridgeError("Use positive numeric GitHub owner and repository IDs.")
            }
            return value
        }
        owner = try number("owner")
        repository = try number("repository")
    }

    public func matches(_ release: GitHubRelease) -> Bool {
        release.ownerID == owner && release.repositoryID == repository
    }
}

/// A developer may direct a player to their own service. The console never
/// sends identity, handles a purchase, receives a callback or mints access.
/// The package host must enforce any entitlement independently.
public struct ShopAccess: Sendable, Equatable {
    public enum Purpose: String, Sendable {
        case purchase
        case ageCheck = "age-check"
        case account
        public var title: String {
            switch self {
            case .purchase: return "Purchase on developer site"
            case .ageCheck: return "Check age on developer site"
            case .account: return "Visit developer site"
            }
        }
    }
    public let purpose: Purpose
    public let destination: URL

    init(_ node: XMLElement) throws {
        try node.check(["type", "url"])
        let raw = try node.field("url", limit: 512)
        guard let purpose = try Purpose(rawValue: node.field("type")),
            raw.hasPrefix("https://"), raw.utf8.allSatisfy({ (33...126).contains($0) }),
            !raw.contains("\\"), !raw.contains("%"), !raw.contains("@"),
            let url = URL(string: raw, encodingInvalidCharacters: false),
            url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
            url.fragment == nil, url.query == nil, let host = url.host, host.count <= 253,
            raw.dropFirst("https://".count).prefix(while: { $0 != "/" }).lowercased() == host.lowercased(),
            !host.lowercased().hasSuffix(".localhost"),
            host.contains("."), host.last?.isLetter == true, !host.lowercased().hasSuffix(".local"),
            host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                (1...63).contains($0.count) && $0.first != "-" && $0.last != "-"
                    && $0.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
            })
        else { throw CartridgeError("Use purchase, age-check or account and a plain public HTTPS page.") }
        self.purpose = purpose
        destination = url
    }
}
