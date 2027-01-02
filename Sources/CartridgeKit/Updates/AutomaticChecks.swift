import Foundation

/// A manual check chooses its own scope. A background check can only visit
/// the sources the player enabled, even when both share one local inventory.
public struct CheckScope: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let console = Self(rawValue: 1)
    public static let packages = Self(rawValue: 2)
    public static let all: Self = [.console, .packages]

    public func includes(_ kind: PackageKind) -> Bool {
        contains(kind == .system ? .console : .packages)
    }
}

/// Preserve the old combined choice as a fallback for each independent
/// setting. Do not register false defaults or rewrite a prior installation.
public struct AutomaticChecks {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    private var legacy: Bool? { defaults.object(forKey: "checkGitHub") as? Bool }
    private var selectedConsole: Bool? { defaults.object(forKey: "checkTeleOS") as? Bool ?? legacy }
    private var selectedPackages: Bool? { defaults.object(forKey: "checkPackageUpdates") as? Bool ?? legacy }

    public var consoleChosen: Bool { selectedConsole != nil }
    public var console: Bool { selectedConsole ?? true }
    public var packages: Bool { selectedPackages ?? false }
    public var shops: Bool { defaults.object(forKey: "checkShopUpdates") as? Bool ?? legacy ?? false }

    public func setConsole(_ enabled: Bool) { defaults.set(enabled, forKey: "checkTeleOS") }
    public func setShops(_ enabled: Bool) { defaults.set(enabled, forKey: "checkShopUpdates") }

    public func setPackages(_ enabled: Bool) {
        defaults.set(enabled, forKey: "checkPackageUpdates")
        defaults.removeObject(forKey: "packageChecksDeferred")
    }

    public func shouldAsk(version: String) -> Bool {
        guard selectedPackages == nil, let current = try? PackageVersion(version) else { return false }
        guard let stored = defaults.object(forKey: "packageChecksDeferred") else { return true }
        guard let value = stored as? String, let previous = try? PackageVersion(value) else { return false }
        return current > previous
    }

    public func deferPackages(version: String) {
        guard shouldAsk(version: version) else { return }
        defaults.set(version, forKey: "packageChecksDeferred")
    }

    // Silent first-run checks must never reveal a local fork or branch.
    // Existing opt-ins and explicit checks keep the linked checkout behavior.
    public func allowsConsole(source: GitHubSource, branch: String?) -> Bool {
        selectedConsole ?? (source.slug.lowercased() == "someone-in-texas/teleos-for-mac" && branch == "main")
    }

    public func due(now: Date, lastConsole: Date?, lastPackages: Date?) -> CheckScope {
        func ready(_ last: Date?) -> Bool {
            guard let last else { return true }
            return now.timeIntervalSince(last) >= 86_400
        }
        var scope: CheckScope = []
        if console && ready(lastConsole) { scope.insert(.console) }
        if packages && ready(lastPackages) { scope.insert(.packages) }
        return scope
    }
}
