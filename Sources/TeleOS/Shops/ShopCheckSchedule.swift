import CartridgeKit
import Foundation

/// Per-library scheduling metadata. A version stamp changes only the time of
/// an already enabled check. The saved subscription remains the authority.
@MainActor
extension ShopStore {
    private var checkedVersionsKey: String { "checkedVersions." + lastShopKey }

    func dueAfterUpgrade(_ shop: Storefront, automatic: Bool, version: String = Resources.version) -> Bool {
        guard automatic, !shop.sample, shop.reviewed != nil, !saveBlocked,
            let running = try? PackageVersion(version)
        else { return false }
        if let stamp = defaults.dictionary(forKey: checkedVersionsKey)?[shop.id] {
            guard let value = stamp as? String, let last = try? PackageVersion(value) else { return false }
            return running > last
        }
        // Previous readers recorded the check date but no console version.
        // They could also save an old included Gallery before going online.
        return shop.registration.checked != nil || (shop.gallerySource && shop.reviewed != GameGallery.seed)
    }

    func noteCheck(_ shop: Storefront, version: String = Resources.version) {
        guard !shop.sample, shop.reviewed != nil, let running = try? PackageVersion(version) else { return }
        var stamps = defaults.dictionary(forKey: checkedVersionsKey) as? [String: String] ?? [:]
        if let value = stamps[shop.id], let last = try? PackageVersion(value), last >= running { return }
        let known = Set(shops.map(\.id))
        stamps = stamps.filter { known.contains($0.key) }
        stamps[shop.id] = version
        defaults.set(stamps, forKey: checkedVersionsKey)
    }

    func forgetCheck(_ id: String) {
        guard var stamps = defaults.dictionary(forKey: checkedVersionsKey) else { return }
        stamps[id] = nil
        defaults.set(stamps, forKey: checkedVersionsKey)
    }

    func automaticChecks(target: Storefront, now: Date) -> [Storefront] {
        guard let console else { return [] }
        return scheduledChecks(
            shops, target: target, now: now, automatic: canUseNetwork && console.software.automaticShops,
            suspended: console.suspended)
    }

    func scheduledChecks(
        _ candidates: [Storefront], target: Storefront, now: Date, automatic: Bool, suspended: Bool
    ) -> [Storefront] {
        guard automatic, !saveBlocked else { return [] }
        return candidates.filter { !$0.sample && $0.reviewed != nil }.compactMap { shop -> (Storefront, Bool)? in
            let early = dueAfterUpgrade(shop, automatic: automatic)
            if early && suspended { return nil }
            let last = shop.registration.checked ?? .distantPast
            guard early || now.timeIntervalSince(last) >= 86400 else { return nil }
            return (shop, early)
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 }
            if (lhs.0.id == target.id) != (rhs.0.id == target.id) { return lhs.0.id == target.id }
            return (lhs.0.registration.checked ?? .distantPast) < (rhs.0.registration.checked ?? .distantPast)
        }.prefix(2).map(\.0)
    }
}
