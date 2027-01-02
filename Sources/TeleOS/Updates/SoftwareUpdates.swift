import AppKit
import CartridgeKit

/// Portable and checkout builds share one preferences domain. Package IDs
/// identify an installation only within its own personal library.
@MainActor
struct LibraryUpdatePreferences {
    private let defaults: UserDefaults
    private let scope: String
    private let personal: URL
    private(set) var receipts: [String: InstallReceipt]?

    /// A legacy receipt can legitimately omit its pin. For new records,
    /// remember which IDs require a pin so a damaged entry cannot silently
    /// become a direct branch installation.
    private struct Ledger: Codable {
        let records: [String: InstallReceipt]
        let pinned: Set<String>

        init(_ records: [String: InstallReceipt]) {
            self.records = records
            pinned = Set(records.compactMapValues(\.pin).keys)
        }
    }

    func key(_ name: String) -> String { name + "." + scope }

    init(defaults: UserDefaults, personal: URL) {
        self.defaults = defaults
        self.personal = personal
        scope = ReleaseInfo.hash(Data(personal.standardizedFileURL.resolvingSymlinksInPath().path.utf8))
        let registry = key("githubReceipts")
        if let stored = defaults.object(forKey: registry) {
            guard let data = stored as? Data, let ledger = try? JSONDecoder().decode(Ledger.self, from: data),
                ledger.pinned == Set(ledger.records.compactMapValues(\.pin).keys)
            else { return }
            do { try ShopMoveJournal.recover(personal: personal, receipts: ledger.records) } catch { return }
            receipts = ledger.records
            return
        }

        let related = [
            "githubObservations", "githubAvailable", "githubReminders", "githubRecovery", "githubLastChecked",
        ]
        // Missing data in a known library is damage. Do not fall back to
        // legacy records or silently recreate an empty registry.
        let marker = key("githubReceiptsInitialized")
        let owner = defaults.object(forKey: "githubLegacyLibrary")
        guard defaults.object(forKey: marker) == nil, owner as? String != scope,
            related.allSatisfy({ defaults.object(forKey: key($0)) == nil })
        else { return }

        // 1.9.1 has no library ID. The first library opened inherits its
        // snapshot once. Keep originals intact for recovery and older builds.
        let legacy = defaults.object(forKey: "githubReceipts")
        let migrate = owner == nil && (legacy != nil || related.contains { defaults.object(forKey: $0) != nil })
        var initial = [String: InstallReceipt]()
        if migrate, let legacy {
            guard let data = legacy as? Data,
                let decoded = try? JSONDecoder().decode([String: InstallReceipt].self, from: data)
            else { return }
            initial = decoded
        }
        guard save(initial) else { return }
        defaults.set(true, forKey: marker)
        if migrate {
            for name in related {
                if let value = defaults.object(forKey: name) { defaults.set(value, forKey: key(name)) }
            }
            defaults.set(scope, forKey: "githubLegacyLibrary")
        }
    }

    func matchesLedger() -> Bool {
        guard let data = defaults.data(forKey: key("githubReceipts")),
            let current = try? JSONDecoder().decode(Ledger.self, from: data)
        else { return false }
        return current.records == receipts && current.pinned == Set(current.records.compactMapValues(\.pin).keys)
    }

    /// Activation has already exchanged the two verified folders. A failed
    /// receipt write must not make a half-migrated game the new update source.
    mutating func storeMove(_ receipt: InstallReceipt, for id: String) -> Bool {
        guard let saved = receipts, matchesLedger(), saved[id]?.pin?.shopKey == receipt.pin?.shopKey else {
            receipts = nil
            return false
        }
        let success = store(receipt, for: id) && defaults.synchronize() && matchesLedger()
        if !success {
            guard save(saved), defaults.synchronize(), matchesLedger() else {
                receipts = nil
                return false
            }
        }
        guard let records = receipts else { return false }
        do { try ShopMoveJournal.recover(personal: personal, receipts: records) } catch {
            receipts = nil
            return false
        }
        return success
    }

    mutating func store(_ receipt: InstallReceipt, for id: String) -> Bool {
        guard var records = receipts else { return false }
        records[id] = receipt
        return save(records)
    }

    private mutating func save(_ records: [String: InstallReceipt]) -> Bool {
        guard let data = try? JSONEncoder().encode(Ledger(records)) else {
            receipts = nil
            return false
        }
        defaults.set(data, forKey: key("githubReceipts"))
        receipts = records
        return true
    }
}

/// Only a pointer to an available version survives quitting. Installation
/// always requires a new, complete metadata check and an explicit review.
private struct PendingVersion: Codable {
    let source: GitHubSource
    let branch: String?
    let installed: String
    let version: String
    let display: String
    let commit: String
    let policy: UpdatePolicy?
    let installedManifest: String?
    let installedPin: ShopPin?
    let offeredPin: ShopPin?
    let minimum: String?

    init(_ package: InstalledPackage, _ release: GitHubRelease, pin: ShopPin?) {
        source = package.source
        branch = package.branch
        installed = package.revision?.commit ?? package.digest
        version = package.reminderVersion(release)
        display = release.displayVersion
        commit = release.revision.short
        policy = package.updatePolicy
        installedManifest = package.digest
        installedPin = package.pin
        offeredPin = pin
        minimum = release.info.minimumTeleOSVersion
    }
    func applies(to package: InstalledPackage) -> Bool {
        source.matches(package.source) && branch == package.branch
            && installed == (package.revision?.commit ?? package.digest)
            && policy == package.updatePolicy && (installedManifest == nil || installedManifest == package.digest)
            && installedPin == package.pin && (installedPin == nil) == (offeredPin == nil)
    }

    func label(for package: InstalledPackage) -> String {
        display == package.displayVersion ? commit : display
    }

    var requiredUpgrade: String? {
        ReleaseInfo.requiresUpgrade(from: Resources.version, minimum: minimum) ? minimum : nil
    }
}

@MainActor
final class SoftwareUpdates {
    weak var console: Console?
    private let defaults: UserDefaults
    private var library: LibraryUpdatePreferences
    var receiptsValid: Bool { library.receipts != nil }
    private static let receiptIssue =
        "Can’t read the GitHub installation records. Restore your TeleOS preferences from a backup and restart before installing or updating."
    private var observations: [String: UpdateObservation]
    private var pending: [String: PendingVersion]
    private var checked = Set<String>()
    private var explanations = [String: String]()
    private var backups: [String: String]
    private(set) var reminders: UpdateReminders
    private(set) var packages = [InstalledPackage]()
    private(set) var issues = [String]()
    private(set) var checking: String?
    private var checkMessage: String?
    var message: String? { receiptsValid ? checkMessage : Self.receiptIssue }
    private var scan: Task<Void, Never>?
    private var serial = 0
    private var reschedule = false
    private var scheduled: CheckScope = []
    private var unavailableHere: CheckScope = []
    var installing: String? { didSet { changed() } }
    var reviewing = false { didSet { changed() } }
    #if DEBUG
    var fixture: GitHubRelease?
    #endif

    var checks: AutomaticChecks { AutomaticChecks(defaults: defaults) }
    var automatic: Bool { checks.packages }
    var consoleAutomatic: Bool { checks.console }
    var automaticShops: Bool { checks.shops }
    var useLogin: Bool { defaults.bool(forKey: "useGitHubCLI") }
    private func last(_ key: String) -> Date? {
        defaults.object(forKey: library.key(key)) as? Date
            ?? defaults.object(forKey: library.key("githubLastChecked")) as? Date
    }
    private var lastConsole: Date? { last("githubConsoleChecked") }
    private var lastPackages: Date? { last("githubPackagesChecked") }
    var lastCheck: Date? { [lastConsole, lastPackages].compactMap { $0 }.max() }
    var count: Int {
        packages.filter { item in
            guard let notice = notice(for: item) else { return false }
            return reminders.shows(item.id, version: notice.version)
        }.count
    }
    var badge: String { count == 1 ? "1 update" : "\(count) updates" }

    init(defaults: UserDefaults, personal: URL) {
        self.defaults = defaults
        let library = LibraryUpdatePreferences(defaults: defaults, personal: personal)
        self.library = library
        func read<T: Decodable>(_ key: String, _ fallback: T) -> T {
            guard let data = defaults.data(forKey: library.key(key)) else { return fallback }
            return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
        }
        observations = read("githubObservations", [:])
        pending = read("githubAvailable", [:])
        reminders = read("githubReminders", UpdateReminders())
        backups = defaults.dictionary(forKey: library.key("githubRecovery")) as? [String: String] ?? [:]
    }

    private func changed() {
        console?.objectWillChange.send()
    }

    func setAutomatic(_ enabled: Bool) {
        checks.setPackages(enabled)
        preferenceChanged(.packages, enabled: enabled)
    }

    func setConsoleAutomatic(_ enabled: Bool) {
        checks.setConsole(enabled)
        preferenceChanged(.console, enabled: enabled)
    }

    private func preferenceChanged(_ scope: CheckScope, enabled: Bool) {
        unavailableHere.remove(scope)
        if !enabled && scheduled.contains(scope) { stop() }
        // An answer may arrive while the initial console check is in flight.
        // Re-evaluate both clocks when that check finishes.
        if scan == nil { startup() } else if enabled { reschedule = true }
        changed()
    }

    func setAutomaticShops(_ enabled: Bool) {
        checks.setShops(enabled)
        console?.shops.lastWarm = nil
        if enabled { console?.shops.warm() } else { console?.shops.stopNetwork() }
        changed()
    }

    func setLogin(_ enabled: Bool) {
        stop()
        console?.shops.stopNetwork()
        defaults.set(enabled, forKey: "useGitHubCLI")
        explanations.removeAll()
        checkMessage = nil
        changed()
    }

    private func notice(for item: InstalledPackage) -> PendingVersion? {
        guard receiptsValid, let notice = pending[item.id], notice.applies(to: item) else { return nil }
        if item.pin != nil {
            guard let shops = console?.shops, !shops.loading, shops.approvedPin(item) == notice.offeredPin else {
                return nil
            }
        }
        return notice
    }
    func version(_ item: InstalledPackage) -> String? { notice(for: item)?.version }
    func display(_ item: InstalledPackage) -> String? { notice(for: item)?.label(for: item) }
    func requiredUpgrade(_ item: InstalledPackage) -> String? { notice(for: item)?.requiredUpgrade }
    func status(_ item: InstalledPackage) -> String {
        if let notice = notice(for: item) {
            let next = notice.label(for: item)
            if let minimum = notice.requiredUpgrade { return "\(next) needs TeleOS \(minimum)" }
            return "Update to " + next
        }
        if explanations[item.id] != nil { return "Local copy" }
        return checked.contains(item.id) ? "Up to date" : "Installed"
    }
    func detail(_ item: InstalledPackage) -> String? { explanations[item.id] }
    func backup(_ item: InstalledPackage) -> URL? {
        guard let path = backups[item.id], path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }
    func hidden(_ item: InstalledPackage) -> Bool {
        guard let v = version(item) else { return false }
        return reminders.isHidden(item.id, version: v)
    }
    func muted(_ item: InstalledPackage) -> Bool { reminders.muted.contains(item.id) }
    private func saveReminders() {
        defaults.set(try? JSONEncoder().encode(reminders), forKey: library.key("githubReminders"))
        changed()
    }
    func toggleVersion(_ item: InstalledPackage) {
        reminders.hide(item.id, version: hidden(item) ? nil : version(item))
        saveReminders()
    }
    func toggleMute(_ item: InstalledPackage) {
        reminders.mute(item.id, enabled: !muted(item))
        saveReminders()
    }

    func startup() {
        guard let console, !console.testing, console.atHome, scan == nil else { return }
        var due = checks.due(now: Date(), lastConsole: lastConsole, lastPackages: lastPackages)
        if ProcessInfo.processInfo.environment["TELEOS_OFFLINE"] == "1" { due = [] }
        due.subtract(unavailableHere)
        if Resources.updateCheckout == nil { due.remove(.console) }
        if !due.isEmpty { refresh(online: true, background: due) }
        else if !pending.isEmpty && packages.isEmpty { refresh(online: false) }
    }

    func stop() {
        serial += 1
        scan?.cancel()
        scheduled = []
        reschedule = false
        scan = nil
        checking = nil
        changed()
    }

    /// Always refresh the local inventory before a network check. Switching
    /// a library or changing a clone cannot reuse another source's reminder.
    func refresh(online: Bool, background: CheckScope = [], only: String? = nil) {
        guard let c = console, let saved = library.receipts, !reviewing, installing == nil, checking == nil else {
            return
        }
        if c.testing {
            #if DEBUG
            guard !online, CommandLine.arguments.contains("--shop-live") else { return }
            #else
            return
            #endif
        }
        stop()
        scheduled = background
        let ticket = serial
        let games = c.games
        let catalog = c.hub.catalog
        let source = c.testing ? nil : Resources.updateCheckout
        let revision = c.testing ? nil : Resources.installedRevision
        let version = Resources.versionLabel.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(
            of: "  ·  ", with: " · ")
        let observed = observations
        let login = useLogin
        if online {
            checking = "Reading installed versions…"
            checkMessage = nil
        }
        changed()
        scan = Task { [weak self] in
            let list = await Task.detached(priority: .utility) {
                UpdateInventory(
                    checkout: source, installed: revision, systemVersion: version, games: games,
                    controllers: catalog, receipts: saved, observations: observed)
            }.value
            guard let self, self.serial == ticket else { return }
            self.replace(with: list)
            defer {
                if self.serial == ticket {
                    self.scan = nil
                    self.checking = nil
                    self.scheduled = []
                    self.changed()
                    if self.reschedule {
                        self.reschedule = false
                        self.startup()
                    }
                }
            }
            guard online, self.console?.atHome == true else { return }
            let items = list.packages.filter { item in
                if background.isEmpty { return only == nil || item.id == only }
                return background.includes(item.kind)
                    && (item.kind != .system || self.checks.allowsConsole(source: item.source, branch: item.branch))
            }
            do {
                var client: GitHubClient?
                var authenticated = false
                for item in items {
                    guard self.serial == ticket, self.console?.atHome == true else { return }
                    let useCLI = login && (background.isEmpty || item.kind != .system || self.checks.consoleChosen)
                    if client == nil || useCLI != authenticated {
                        client = try await Task.detached(priority: .utility) { try GitHubClient(useGitHubCLI: useCLI) }
                            .value
                        authenticated = useCLI
                    }
                    guard let client, self.serial == ticket else { return }
                    if item.pin != nil {
                        await self.console?.shops.firstLoad?.value
                        guard self.console?.shops.loading == false else { continue }
                    }
                    guard self.serial == ticket, self.console?.atHome == true else { return }
                    let pin = self.console?.shops.approvedPin(item)
                    if item.pin != nil && pin == nil {
                        self.pending[item.id] = nil
                        self.explanations[item.id] =
                            "This copy follows its original shop. Check the shop for a newer reviewed version."
                        self.savePending()
                        continue
                    }
                    self.checking = "Checking " + item.title + "…"
                    self.changed()
                    do {
                        let (release, reminder) = try await client.checkedUpdate(for: item, pin: pin)
                        guard self.serial == ticket else { return }
                        let available = try await Task.detached(priority: .utility) {
                            try reminder != nil && item.available(release)
                        }.value
                        guard self.serial == ticket else { return }
                        guard pin == self.console?.shops.approvedPin(item) else { continue }
                        try self.record(reminder ?? release, for: item, available: available)
                    } catch {
                        guard self.serial == ticket else { return }
                        guard pin == self.console?.shops.approvedPin(item) else { continue }
                        self.unavailable(item, error: error)
                    }
                }
            } catch {
                guard self.serial == ticket else { return }
                self.checkMessage = error.localizedDescription
            }
            guard self.serial == ticket else { return }
            let now = Date()
            // A portable copy, a fork or an empty library did not make a
            // request. Skip another scan until the inventory changes.
            if items.contains(where: { $0.kind == .system }) {
                self.defaults.set(now, forKey: self.library.key("githubConsoleChecked"))
            } else if background.contains(.console) { self.unavailableHere.insert(.console) }
            if only == nil && items.contains(where: { $0.kind != .system }) {
                self.defaults.set(now, forKey: self.library.key("githubPackagesChecked"))
            } else if background.contains(.packages) { self.unavailableHere.insert(.packages) }
        }
    }

    func replace(with list: UpdateInventory) {
        guard receiptsValid else { return }
        let previous = packages
        packages = list.packages
        if packages != previous { unavailableHere = [] }
        issues = list.issues
        let same = Set(packages.filter { previous.contains($0) }.map(\.id))
        checked.formIntersection(same)
        explanations = explanations.filter { same.contains($0.key) }
        reconcilePending()
    }

    func shopsChanged() {
        // Shops and the inventory load independently. The first to finish
        // cannot discard a saved offer still awaiting its other half.
        guard receiptsValid, !packages.isEmpty, console?.shops.loading == false else { return }
        reconcilePending()
    }

    private func reconcilePending() {
        let before = pending.count
        pending = pending.filter { key, saved in
            guard let item = packages.first(where: { $0.id == key }), saved.applies(to: item) else { return false }
            if item.pin != nil, let shops = console?.shops, !shops.loading,
                shops.approvedPin(item) != saved.offeredPin
            {
                checked.remove(key)
                explanations[key] = nil
                return false
            }
            return true
        }
        if before != pending.count { savePending() } else { changed() }
        if let console {
            if case .updateItem(let id) = console.panel, !packages.contains(where: { $0.id == id }) {
                if !console.restoreSettingsParent() {
                    console.panel = .updates
                    console.row = 0
                }
            }
            switch console.panel {
            case .updates, .updateItem: console.restoreSettingsFocus()
            default: break
            }
        }
    }

    private func savePending() {
        defaults.set(try? JSONEncoder().encode(pending), forKey: library.key("githubAvailable"))
        changed()
    }

    func record(
        _ release: GitHubRelease, for item: InstalledPackage, available: Bool = true,
        afterAccessReview: Bool = false
    ) throws {
        guard receiptsValid else { throw CartridgeError(Self.receiptIssue) }
        let pin = console?.shops.approvedPin(item, afterAccessReview: afterAccessReview)
        if item.pin != nil {
            guard console?.shops.loading == false, pin?.commit == release.revision.commit else {
                throw CancellationError()
            }
        }
        let newer = try item.hasUpdate(release)
        // The item in an open panel may predate this check. A second
        // lookup for review must still detect a tag that moved in between.
        let previous = observations[item.id]
        let same = previous?.applies(to: item) == true
        if same { try previous?.verify(release) }
        if let observation = UpdateObservation(release, for: item), !same || release.tag != nil {
            observations[item.id] = observation
            saveObservations()
        }
        // Access review is for this visit only. Keep the evidence about a
        // published tag, but never create a route around the shop's gate.
        if afterAccessReview { checked.remove(item.id) } else { checked.insert(item.id) }
        explanations[item.id] = nil
        pending[item.id] = available && newer && !afterAccessReview ? PendingVersion(item, release, pin: pin) : nil
        savePending()
    }

    private func saveObservations() {
        defaults.set(try? JSONEncoder().encode(observations), forKey: library.key("githubObservations"))
    }

    func unavailable(_ item: InstalledPackage, error: Error) {
        checked.remove(item.id)
        pending[item.id] = nil
        if error is GitHubUnavailable {
            explanations[item.id] =
                "Your local copy is ready to use. The repository may be private or unavailable. If you have access, enable GitHub CLI and check again."
        } else {
            explanations[item.id] = error.localizedDescription
        }
        savePending()
    }

    func unchangedReceipts(for item: InstalledPackage?) -> Bool {
        guard library.matchesLedger() else { return false }
        guard let item else { return true }
        return library.receipts?[item.id] == item.receipt
    }

    @discardableResult
    func installed(_ result: UpdateResult, release: GitHubRelease) -> Bool {
        let key = InstalledPackage.key(release.info.kind, release.info.id)
        let stored =
            result.moved ? library.storeMove(result.receipt, for: key) : library.store(result.receipt, for: key)
        guard stored else {
            changed()
            return false
        }
        observations[key] = nil
        saveObservations()
        backups[key] = result.backup?.path
        defaults.set(backups, forKey: library.key("githubRecovery"))
        pending[key] = nil
        explanations[key] = nil
        reminders.hide(key, version: nil)
        saveReminders()
        savePending()
        return true
    }
}
