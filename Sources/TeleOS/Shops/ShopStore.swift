import AppKit
import CartridgeKit
import SwiftUI

/// A shop subscription is independent of both the Home library and its
/// running game. Browsing never loads an HTML entry or registers a package.
struct Storefront: Identifiable, Sendable {
    var registration: ShopRegistration
    var subscription: ShopSubscription?
    var sample = false
    var error: String?
    var id: String { registration.id }
    var name: String { registration.record.name }
    var catalog: ShopCatalog? { subscription?.catalog }
    var reviewed: ShopRevision? { registration.record.reviewed }
    var gallerySource: Bool { GameGallery.recognizes(reviewed) }
    var official: Bool { gallerySource && subscription != nil && error == nil }
    var source: String {
        if sample { return "Test example" }
        return reviewed?.revision.source.slug ?? "Local folder"
    }

    init(_ shop: ShopSubscription, sample: Bool = false, checked: Date? = nil, etag: String? = nil) {
        self.sample = sample
        subscription = shop
        registration = ShopRegistration(shop, checked: checked, etag: etag)
    }

    init(saved: ShopRegistration, cache: URL) {
        registration = saved
        do {
            subscription = try saved.reopen(in: cache)
            sync()
        } catch {
            self.error = "Saved catalog unavailable. Refresh to try again."
        }
    }

    mutating func sync() {
        if let subscription {
            registration = ShopRegistration(subscription, checked: registration.checked, etag: registration.etag)
        }
    }
}

struct ShopFocus {
    var shelf = ""
    var item = ""
    var choices: [String: String] = [:]
}

struct ShopRow: Identifiable {
    let id: String
    let title: String
    let entries: [ShopEntry]
}

enum ShopPage: Equatable {
    case selector, manage, browse, detail, picture, text, wishlist
}

enum ShopAction: Equatable {
    case browse(String)
    case manage, refresh, add, addLocal, remove, switchShop, trust, permissions, approve
    case play, install, update, picture, info, log, access, retry
    case pendingSources, reviewSource, changeChannel
}

struct ShopButton: Identifiable {
    let title: String
    let symbol: String
    let action: ShopAction
    var id: String { title }
    init(_ title: String, _ symbol: String, _ action: ShopAction) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }
}

struct ShopText {
    let heading: String
    let lines: [String]
}

@MainActor
final class ShopStore: ObservableObject {
    weak var console: Console?
    let library: ShopLibrary
    let defaults: UserDefaults
    let testing: Bool
    @Published var shops: [Storefront] = []
    @Published var page = ShopPage.selector
    @Published var source = ""
    @Published var cursor = 0
    @Published var selectorFocus: ShopSelectorAction?
    @Published var tool: ShopTool?
    @Published var focus = ShopFocus()
    @Published var photo = 0
    @Published var preferredAction: ShopAction?
    @Published var textPage = 0
    @Published var text: ShopText?
    @Published var message: String?
    @Published var loading = true
    @Published var refreshing = Set<String>()
    @Published var working = Set<String>()
    @Published var mutedShops: Set<String>
    @Published private var quietShops: Set<String> {
        didSet { defaults.set(quietShops.sorted(), forKey: quietShopsKey) }
    }
    @Published private var reminders: Set<String> {
        didSet { defaults.set(reminders.sorted(), forKey: remindersKey) }
    }
    let lastShopKey: String
    let mutedKey: String
    private let quietShopsKey: String
    private let remindersKey: String
    let galleryRemovedKey: String
    let trustPrefix: String
    var returnToSettings = false
    let controllerKey: String
    let wishlistKey: String
    @Published var controllerAccess: ShopControllerAccess
    @Published var controllerPrompt: ControllerPrompt?
    var inputPlayer: Int?
    var controllerJob: Task<Void, Never>?
    #if DEBUG
    var simulatedSourceClient: GitHubClient?
    #endif
    @Published var wishlist: ShopWishlist
    var returnToWishlist: Int?
    @Published var errors: [String: String] = [:]
    @Published var previews: [String: ShopPreview] = [:]
    var visited: [String: ShopFocus] = [:]
    var firstLoad: Task<Void, Never>?
    var refreshJobs: [String: Task<Void, Never>] = [:]
    var artJob: Task<Void, Never>?
    var warmJob: Task<Void, Never>?
    var saveJob: Task<Bool, Never>?
    var saveSequence = 0
    var artGeneration = 0
    var serial = 0
    var captureAfter: TimeInterval = 0
    var messageSerial = 0
    var saveBlocked = false
    var lastWarm: Date?
    var client: GitHubClient?
    let images = NSCache<NSData, NSImage>()

    init(personal: URL, defaults: UserDefaults, testing: Bool) {
        self.testing = testing
        self.defaults = defaults
        let base = testing ? personal : FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let scope = ReleaseInfo.hash(Data(personal.standardizedFileURL.resolvingSymlinksInPath().path.utf8))
        let cache = base.appendingPathComponent("com.someoneintexas.TeleOS/Shops", isDirectory: true)
            .appendingPathComponent(scope, isDirectory: true)
        library = ShopLibrary(personal: personal, cache: cache)
        lastShopKey = "lastShop." + scope
        mutedKey = "mutedShops." + scope
        quietShopsKey = "quietShops." + scope
        remindersKey = "shopReminders." + scope
        galleryRemovedKey = "galleryRemoved." + scope
        trustPrefix = "shopTrust." + scope + "."
        source = defaults.string(forKey: lastShopKey) ?? ""
        mutedShops = Set(defaults.stringArray(forKey: mutedKey) ?? [])
        quietShops = Set(defaults.stringArray(forKey: quietShopsKey) ?? [])
        reminders = Set(defaults.stringArray(forKey: remindersKey) ?? [])
        controllerKey = "shopController." + scope
        wishlistKey = "wishlist." + scope
        controllerAccess =
            defaults.data(forKey: controllerKey).flatMap {
                try? JSONDecoder().decode(ShopControllerAccess.self, from: $0)
            }
            ?? ShopControllerAccess()
        wishlist =
            defaults.data(forKey: wishlistKey).flatMap { try? JSONDecoder().decode(ShopWishlist.self, from: $0) }
            ?? ShopWishlist()
        images.totalCostLimit = 70 * 1_048_576
        images.countLimit = 64
    }

    var music: Data? {
        guard page != .wishlist, page != .manage, !mutedShops.contains(source), controllerPrompt == nil else {
            return nil
        }
        return catalog?.theme?.music
    }

    func toggleMusic() {
        guard let console, active, console.atHome, !console.software.reviewing, page != .wishlist, page != .manage,
            catalog?.theme?.music != nil
        else { return }
        guard console.music > 0 else {
            tell("Music is muted on Home. Raise the volume in Settings to hear this shop.")
            return
        }
        if !mutedShops.insert(source).inserted { mutedShops.remove(source) }
        defaults.set(mutedShops.sorted(), forKey: mutedKey)
        console.updateAudio()
        tell(music == nil ? "Music off for this shop" : "Music on for this shop")
    }

    var active: Bool { console?.browsingShops == true }
    var current: Storefront? { shops.first { $0.id == source } }
    var catalog: ShopCatalog? { current?.catalog }
    var notificationsEnabled: Bool { !quietShops.contains(source) }

    /// Muting a shop only hides automatic alerts on Home. A player's explicit
    /// reminder is independent of which individual listings are new.
    var homeNotice: String? {
        if shops.contains(where: { !quietShops.contains($0.id) && $0.subscription?.hasArrivals == true }) {
            return "New arrivals"
        }
        return shops.contains(where: { reminders.contains($0.id) }) ? "Shop marked as unread" : nil
    }

    func unread(_ shop: Storefront) -> Bool {
        reminders.contains(shop.id) || shop.subscription?.hasArrivals == true
    }

    func toggleNotifications() {
        guard active, page == .selector, !loading, current != nil else { return }
        if notificationsEnabled { quietShops.insert(source) } else { quietShops.remove(source) }
    }

    func toggleUnread() {
        guard active, page == .selector, !loading, let current else { return }
        if current.subscription?.hasArrivals == true {
            markVisited()
        } else if reminders.contains(source) {
            clearReminder(source)
        } else {
            reminders.insert(source)
        }
    }

    func clearReminder(_ id: String) {
        if reminders.contains(id) { reminders.remove(id) }
    }

    func forgetNotifications(_ id: String) {
        clearReminder(id)
        if quietShops.contains(id) { quietShops.remove(id) }
    }

    var arrivals: Set<String> { Set(current?.subscription?.arrivals.map(\.id) ?? []) }
    var selected: ShopEntry? { catalog?.entries.first { $0.id == focus.item } }
    var preview: ShopPreview? { selected.flatMap { previews[key($0)] } }
    var game: Cartridge? {
        guard let item = selected, item.kind == .game else { return nil }
        return console?.games.first { $0.id == item.packageID }
    }
    var canUseNetwork: Bool {
        #if DEBUG
        if testing {
            return CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--shop-live")
        }
        #endif
        return true
    }

    func key(_ entry: ShopEntry, in shop: String? = nil) -> String { (shop ?? source) + "/" + entry.previewKey }

    func installed(_ entry: ShopEntry) -> Bool {
        guard let id = entry.packageID, let console else { return false }
        switch entry.kind {
        case .game: return console.games.contains { $0.id == id }
        case .controller: return console.hub.catalog.profiles.contains { $0.id == id }
        case .system: return false
        }
    }

    func package(_ entry: ShopEntry) -> InstalledPackage? {
        console?.software.packages.first { $0.itemID == entry.packageID && $0.kind == entry.kind }
    }

    func title(_ entry: ShopEntry) -> String {
        if let name = entry.package?.info.title ?? entry.label { return name }
        if case .repository(let repo) = entry.source { return String(repo.slug.split(separator: "/").last ?? "") }
        return entry.packageID ?? entry.kind.label
    }

    func update(_ entry: ShopEntry) -> String? {
        guard catalog?.pendingSource(for: entry) == nil,
            case .repository(let repo) = entry.source, let item = package(entry),
            repo.matches(item.source), let software = console?.software,
            let release = entry.release, (try? item.verify(release)) != nil
        else { return nil }
        if let pin = item.pin {
            guard pin.shopKey == source, pin.subdirectory == entry.subdirectory,
                release.revision.commit == entry.commit, entry.commit != pin.commit,
                (try? item.canReviewUpdate(release)) == true
            else { return nil }
            return release.displayVersion
        }
        guard entry.subdirectory == nil else { return nil }
        if let version = software.display(item) { return version }
        // A matching direct checkout stays on the channel chosen by its
        // owner. A newer verified version can invite a fresh desktop check.
        guard release.revision.branch == item.branch || item.branch == nil,
            let current = try? PackageVersion(item.version ?? ""),
            let other = try? PackageVersion(release.info.version ?? ""), current < other
        else { return nil }
        return release.displayVersion
    }

    /// The requirement belongs to the offered release. Keep an earlier
    /// working installation available, including Resume for a running game.
    func requiredUpgrade(_ entry: ShopEntry) -> String? {
        if installed(entry) {
            guard update(entry) != nil else { return nil }
            // A verified direct offer can differ from the shop's curated
            // version. No minimum on that offer means the update is compatible.
            if let item = package(entry), item.pin == nil,
                let software = console?.software, software.display(item) != nil
            {
                return software.requiredUpgrade(item)
            }
        }
        guard let info = entry.package?.info, info.requiresUpgrade(from: Resources.version) else { return nil }
        return info.minimumTeleOSVersion
    }

    func status(_ entry: ShopEntry) -> String? {
        if catalog?.pendingSource(for: entry) != nil { return "Source Change Pending" }
        if let installed = package(entry), let shop = current?.reviewed,
            catalog?.installationChange(for: installed, entry: entry, shop: shop) != nil
        {
            return "Installed · Original update source"
        }
        if let version = requiredUpgrade(entry) {
            return installed(entry) ? "Installed · Needs \(version)" : "TeleOS \(version)+"
        }
        if let version = update(entry) { return "Update · " + version }
        if let id = entry.packageID, entry.kind == .game, console?.session?.game.id == id { return "Suspended" }
        if installed(entry) { return "Installed" }
        if entry.access != nil { return "Developer site" }
        if errors[key(entry)] != nil && entry.package == nil { return "Unavailable" }
        if arrivals.contains(entry.id) { return "New" }
        return nil
    }

    func caption(_ entry: ShopEntry) -> String {
        entry.summary ?? (entry.package == nil ? "Open for package details." : entry.kind.label)
    }

    func facts(_ entry: ShopEntry) -> String {
        var result = [String]()
        if let genre = entry.genre { result.append(genre) }
        if let count = entry.package?.players {
            let first = count.lowerBound
            let last = count.upperBound
            result.append(first == last ? "\(first) player" + (first == 1 ? "" : "s") : "\(first)–\(last) players")
        }
        if entry.kind == .controller { result.append("Controller profile") }
        if let age = entry.package?.info.shopListing?.minimumAge { result.append("Ages \(age)+") }
        return result.joined(separator: "  ·  ")
    }

    func art(_ item: ShopEntry, in shop: String? = nil) -> Data? {
        item.presentation.resolvedCover(
            previews[key(item, in: shop)]?.cover ?? item.package?.icon ?? installedCover(item))
    }

    private func installedCover(_ item: ShopEntry) -> Data? {
        if item.kind == .game, let game = console?.games.first(where: { $0.id == item.packageID }) {
            if case .repository(let repo) = item.source,
                game.repository?.matches(repo) == true
            {
                return game.icon
            }
        }
        return nil
    }

    var pictures: [Data] { selected?.pictures ?? [] }
    var captions: [String] { selected?.captions ?? [] }

    var rows: [ShopRow] {
        guard let catalog else { return [] }
        var result = [ShopRow]()
        let entries = catalog.entries
        let index = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        func add(_ title: String, _ items: [ShopEntry], _ key: String? = nil) {
            guard !items.isEmpty else { return }
            let id = key ?? "filter/" + title
            guard
                !result.contains(where: {
                    $0.id == id
                        || ($0.title.caseInsensitiveCompare(title) == .orderedSame
                            && $0.entries.map(\.id) == items.map(\.id))
                })
            else { return }
            result.append(ShopRow(id: id, title: title, entries: items))
        }
        for shelf in catalog.collections {
            add(shelf.name, shelf.members.compactMap { index[$0] }, "shelf/" + shelf.name)
        }
        let fresh = arrivals
        add("New arrivals", entries.filter { fresh.contains($0.id) })
        add("Source changes", entries.filter { catalog.pendingSource(for: $0) != nil }, "system/sources")
        add("Updates", entries.filter { update($0) != nil })
        add("Installed", entries.filter(installed))
        add("Multiplayer", entries.filter { ($0.package?.players?.upperBound ?? 0) > 1 })
        add("Controllers", entries.filter { $0.kind == .controller })
        let genres = Set(entries.compactMap(\.genre))
        for genre in genres.sorted() {
            add(genre, entries.filter { $0.genre == genre }, "genre/" + genre)
        }
        return result
    }

    var rowIndex: Int { rows.firstIndex(where: { $0.id == focus.shelf }) ?? 0 }
    var row: ShopRow? { rows.first(where: { $0.id == focus.shelf }) ?? rows.first }
    var itemIndex: Int { row?.entries.firstIndex(where: { $0.id == focus.item }) ?? 0 }

    func tell(_ text: String) {
        message = text
        messageSerial += 1
        let stamp = messageSerial
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.messageSerial == stamp { self?.message = nil }
        }
    }
}
