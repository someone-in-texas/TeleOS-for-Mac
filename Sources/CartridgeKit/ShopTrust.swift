import Foundation

extension ShopSubscription.Record {
    /// A decision follows this subscription across catalog versions. A new
    /// GitHub owner, repository, branch, local path, shop ID or policy has
    /// a different key. Never write a personal path to preferences.
    public var trustKey: String {
        ReleaseInfo.hash(Data([id, shopID, policy.rawValue].joined(separator: "\n").utf8))
    }

    public var trustedByDefault: Bool {
        GameGallery.recognizes(reviewed) && shopID == "org.teleos.game-gallery" && policy == .version
    }
}

/// The exact game behind a trusted shop's Install or Update button. Trust
/// replaces the manual source review, never the installer's file, identity,
/// compatibility, history and live catalog checks.
public struct ShopGameOffer: Equatable, Sendable {
    public let info: ReleaseInfo
    public let release: GitHubRelease?
    public let pin: ShopPin?
    public let previous: InstalledPackage?

    public init?(
        subscription: ShopSubscription, listing: String, updating previous: InstalledPackage?,
        runningVersion: String
    ) {
        guard let entry = subscription.catalog.entries.first(where: { $0.id == listing }),
            entry.kind == .game, entry.access == nil, let info = entry.package?.info,
            info.kind == .game, entry.expectedID == nil || entry.expectedID == info.id,
            !info.requiresUpgrade(from: runningVersion)
        else { return nil }
        self.info = info
        self.previous = previous
        switch entry.source {
        case .folder:
            guard previous == nil, entry.release == nil else { return nil }
            release = nil
            pin = nil
        case .repository(let source):
            guard let package = entry.release, package.info == info,
                package.repositoryID > 0, package.ownerID > 0, source.matches(package.revision.source),
                entry.identity?.matches(package) != false
            else { return nil }
            do {
                let next = try subscription.pin(for: entry)
                try next?.verify(package)
                if let previous {
                    // Never turn a direct checkout into a shop pin or move
                    // an existing installation to a different shop.
                    guard previous.receipt != nil, try previous.canReviewUpdate(package) else { return nil }
                    try previous.checkChannel(next)
                    if let next, try subscription.updatedPin(for: previous) != next { return nil }
                }
                release = package
                pin = next
            } catch {
                return nil
            }
        }
    }

    public func verify(_ fresh: GitHubRelease, pin: ShopPin?) throws {
        guard let release, self.pin == pin else { throw CancellationError() }
        if let previous, pin != nil {
            try previous.verifyPinnedUpdate(fresh, preview: release)
        } else {
            try fresh.verify(release)
        }
    }
}
