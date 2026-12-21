import Foundation

/// A shop preference is separate from approval of a specific package. No URL,
/// login, package bytes or personal path needs to go into the preference.
public struct ShopControllerAccess: Sendable, Codable {
    public struct Review: Sendable, Encodable, Equatable {
        public let shop: ShopRevision
        public let catalog: String
        public let item: String
        public let kind: PackageKind
        public let identifier: String
        public let version: String
        public let network: Bool
        public let receipt: InstallReceipt

        /// Resolve the entry again from the accepted subscription. A caller
        /// cannot pass a different catalog's apparently identical preview.
        public init(
            subscription: ShopSubscription, entry: ShopEntry, release: GitHubRelease, runningVersion: String
        ) throws {
            guard let shop = subscription.reviewed,
                let listing = subscription.catalog.entries.first(where: { $0.id == entry.id }),
                listing.previewKey == entry.previewKey, listing.release == release, entry.release == release,
                listing.note == entry.note, listing.label == entry.label,
                listing.presentation == entry.presentation,
                entry.access == nil,
                entry.package?.info == release.info,
                listing.expectedID == nil || listing.expectedID == release.info.id,
                listing.package?.info == release.info, listing.access == nil,
                listing.kind == release.info.kind, listing.kind != .system, listing.packageID == release.info.id,
                let pin = try subscription.pin(for: listing), release.ownerID > 0, release.repositoryID > 0,
                case .repository(let source) = listing.source, source.matches(release.revision.source),
                listing.identity?.matches(release) != false
            else { throw CartridgeError("Review a pinned game or controller from this GitHub shop in a window.") }
            try pin.verify(release)
            try release.info.checkCompatibility(with: runningVersion)
            self.shop = shop
            catalog = subscription.catalog.manifestDigest
            item = ShopPreview.boundKey(listing, id: release.info.id)
            kind = listing.kind
            identifier = release.info.id
            version = try ShopPin.version(of: release.info)
            network = release.info.allowsHTTPS
            receipt = InstallReceipt(release, xmlOnly: listing.kind == .controller, pin: pin)
        }

        fileprivate var fingerprint: String? {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(self)).map(ReleaseInfo.hash)
        }
    }

    private var permissions: [String: [String: String]] = [:]

    public init() {}

    public func enabled(for source: ShopRevision) -> Bool {
        permissions[source.sourceKey] != nil
    }

    /// A fresh opt-in starts with zero approved packages.
    public mutating func enable(_ source: ShopRevision) { permissions[source.sourceKey] = [:] }
    public mutating func revoke(_ source: ShopRevision) { permissions[source.sourceKey] = nil }
    public mutating func forgetReviews(for source: ShopRevision) {
        if enabled(for: source) { permissions[source.sourceKey] = [:] }
    }

    public mutating func approve(_ review: Review) throws {
        guard enabled(for: review.shop), let value = review.fingerprint else {
            throw CartridgeError("Allow controller installations for this shop first.")
        }
        permissions[review.shop.sourceKey]?[review.item] = value
    }

    public mutating func revoke(_ review: Review) {
        permissions[review.shop.sourceKey]?[review.item] = nil
    }

    public func allows(_ review: Review) -> Bool {
        guard let approved = permissions[review.shop.sourceKey]?[review.item] else { return false }
        return review.fingerprint == approved
    }
}
