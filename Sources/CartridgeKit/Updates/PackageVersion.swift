/// SemVer precedence for packages. Short forms supply zeroes for the missing
/// components. Keep the original manifest string for display, including +build.
public struct PackageVersion: Comparable, Hashable, Sendable {
    private let core: [String]
    private let prerelease: [String]

    public var isPrerelease: Bool { !prerelease.isEmpty }

    /// A stable reminder key. Build metadata never changes precedence.
    public var normalized: String {
        core.joined(separator: ".") + (isPrerelease ? "-" + prerelease.joined(separator: ".") : "")
    }

    public init(_ text: String) throws {
        let invalid = CartridgeError(
            "Use a numeric version such as 1.4.0 or 1.4.0-rc.1 with no leading v, spaces or leading zeros. Use at most 32 ASCII characters."
        )
        guard (1...32).contains(text.utf8.count) else { throw invalid }

        func identifiers(_ list: Substring, build: Bool = false) throws -> [String] {
            let parts = list.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            for part in parts {
                guard !part.isEmpty,
                    part.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                    build || !Self.numeric(part) || !part.hasPrefix("0") || part == "0"
                else { throw invalid }
            }
            return parts
        }

        let metadata = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if metadata.count == 2 { _ = try identifiers(metadata[1], build: true) }
        let version = metadata[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        prerelease = version.count == 2 ? try identifiers(version[1]) : []
        var numbers = try identifiers(version[0])
        guard (1...3).contains(numbers.count), numbers.allSatisfy(Self.numeric) else { throw invalid }
        while numbers.count < 3 { numbers.append("0") }
        core = numbers
    }

    private static func numeric(_ part: String) -> Bool {
        part.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        let number = numeric(lhs)
        if number != numeric(rhs) { return number }
        // Without leading zeroes, digit count gives magnitude without an Int
        // overflow. Equal-length digits and text identifiers use ASCII order.
        if number && lhs.utf8.count != rhs.utf8.count { return lhs.utf8.count < rhs.utf8.count }
        return lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core, by: precedes) }
        if lhs.isPrerelease != rhs.isPrerelease { return lhs.isPrerelease }
        return lhs.prerelease.lexicographicallyPrecedes(rhs.prerelease, by: precedes)
    }
}

/// Omission stays nil so each existing installation keeps its original rules.
public enum UpdatePolicy: String, Codable, Sendable, CaseIterable {
    case commit, version, release

    public init(declaration: String) throws {
        guard let policy = Self(rawValue: declaration) else {
            throw CartridgeError("Set updatePolicy to commit, version or release, or omit it for legacy updates.")
        }
        self = policy
    }

    public func validate(version: String?) throws {
        guard self != .commit else { return }
        guard let version, !version.isEmpty else {
            throw CartridgeError("Add a version such as 1.4.0 to use the \(rawValue) update policy.")
        }
        _ = try PackageVersion(version)
    }
}
