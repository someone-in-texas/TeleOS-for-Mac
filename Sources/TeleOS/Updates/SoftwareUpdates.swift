import AppKit
import CartridgeKit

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

    init(_ package: InstalledPackage, _ release: GitHubRelease) {
        source = package.source
        branch = package.branch
        installed = package.revision?.commit ?? package.digest
        version = package.reminderVersion(release)
        display = release.displayVersion
        commit = release.revision.short
        policy = package.updatePolicy
        installedManifest = package.digest
    }
    func applies(to package: InstalledPackage) -> Bool {
        source.matches(package.source) && branch == package.branch
            && installed == (package.revision?.commit ?? package.digest)
            && policy == package.updatePolicy && (installedManifest == nil || installedManifest == package.digest)
    }
}

@MainActor
final class SoftwareUpdates {
    weak var console: Console?
    private let defaults: UserDefaults
    private var receipts: [String: InstallReceipt]
    private var observations: [String: UpdateObservation]
    private var pending: [String: PendingVersion]
    private var checked = Set<String>()
    private var explanations = [String: String]()
    private var backups: [String: String]
    private(set) var reminders: UpdateReminders
    private(set) var packages = [InstalledPackage]()
    private(set) var issues = [String]()
    private(set) var checking: String?
    private(set) var message: String?
    private var scan: Task<Void, Never>?
    private var serial = 0
    var installing: String? { didSet { changed() } }
    var reviewing = false
    #if DEBUG
    var fixture: GitHubRelease?
    #endif

    var automatic: Bool { defaults.bool(forKey: "checkGitHub") }
    var useLogin: Bool { defaults.bool(forKey: "useGitHubCLI") }
    var lastCheck: Date? { defaults.object(forKey: "githubLastChecked") as? Date }
    var count: Int {
        packages.filter { item in
            guard let notice = pending[item.id] else { return false }
            return reminders.shows(item.id, version: notice.version)
        }.count
    }
    var badge: String { count == 1 ? "1 update" : "\(count) updates" }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        func read<T: Decodable>(_ key: String, _ fallback: T) -> T {
            guard let data = defaults.data(forKey: key) else { return fallback }
            return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
        }
        receipts = read("githubReceipts", [:])
        observations = read("githubObservations", [:])
        pending = read("githubAvailable", [:])
        reminders = read("githubReminders", UpdateReminders())
        backups = defaults.dictionary(forKey: "githubRecovery") as? [String: String] ?? [:]
    }

    private func changed() {
        console?.objectWillChange.send()
    }

    func setAutomatic(_ enabled: Bool) {
        defaults.set(enabled, forKey: "checkGitHub")
        if enabled { refresh(online: true) } else { stop() }
        changed()
    }

    func setLogin(_ enabled: Bool) {
        stop()
        defaults.set(enabled, forKey: "useGitHubCLI")
        explanations.removeAll()
        message = nil
        changed()
    }

    func version(_ item: InstalledPackage) -> String? { pending[item.id]?.version }
    func display(_ item: InstalledPackage) -> String? {
        guard let notice = pending[item.id] else { return nil }
        return notice.display == item.displayVersion ? notice.commit : notice.display
    }
    func status(_ item: InstalledPackage) -> String {
        if let next = display(item) { return "Update to " + next }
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
        defaults.set(try? JSONEncoder().encode(reminders), forKey: "githubReminders")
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
        let due = automatic && (lastCheck.map { Date().timeIntervalSince($0) >= 86400 } ?? true)
        if due || (!pending.isEmpty && packages.isEmpty) { refresh(online: due) }
    }

    func stop() {
        serial += 1
        scan?.cancel()
        scan = nil
        checking = nil
        changed()
    }

    /// Always refresh the local inventory before a network check. Switching
    /// a library or changing a clone cannot reuse another source's reminder.
    func refresh(online: Bool) {
        guard let c = console, !c.testing, !reviewing, installing == nil, checking == nil else { return }
        stop()
        let ticket = serial
        let games = c.games
        let catalog = c.hub.catalog
        let source = Resources.checkout
        let revision = Resources.installedRevision
        let version = Resources.versionLabel.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(
            of: "  ·  ", with: " · ")
        let saved = receipts
        let observed = observations
        let login = useLogin
        if online {
            checking = "Reading installed versions…"
            message = nil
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
                    self.changed()
                }
            }
            guard online, !list.packages.isEmpty else { return }
            do {
                let client = try await Task.detached(priority: .utility) { try GitHubClient(useGitHubCLI: login) }
                    .value
                for item in list.packages {
                    guard self.serial == ticket, self.console?.atHome == true else { return }
                    self.checking = "Checking " + item.title + "…"
                    self.changed()
                    do {
                        let release = try await client.candidate(for: item)
                        guard self.serial == ticket else { return }
                        let available = try await Task.detached(priority: .utility) { try item.available(release) }
                            .value
                        guard self.serial == ticket else { return }
                        try self.record(release, for: item, available: available)
                    } catch {
                        guard self.serial == ticket else { return }
                        self.unavailable(item, error: error)
                    }
                }
            } catch {
                guard self.serial == ticket else { return }
                self.message = error.localizedDescription
            }
            self.defaults.set(Date(), forKey: "githubLastChecked")
        }
    }

    func replace(with list: UpdateInventory) {
        let previous = packages
        packages = list.packages
        issues = list.issues
        let same = Set(packages.filter { previous.contains($0) }.map(\.id))
        checked.formIntersection(same)
        explanations = explanations.filter { same.contains($0.key) }
        pending = pending.filter { key, notice in packages.contains { $0.id == key && notice.applies(to: $0) } }
        savePending()
        if let console {
            if case .updateItem(let id) = console.panel, !packages.contains(where: { $0.id == id }) {
                console.panel = .updates
                console.row = 0
            }
            switch console.panel {
            case .updates, .updateItem: console.row = min(console.row, max(0, console.choices.count - 1))
            default: break
            }
        }
    }

    private func savePending() {
        defaults.set(try? JSONEncoder().encode(pending), forKey: "githubAvailable")
        changed()
    }

    func record(_ release: GitHubRelease, for item: InstalledPackage, available: Bool = true) throws {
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
        checked.insert(item.id)
        explanations[item.id] = nil
        pending[item.id] = available && newer ? PendingVersion(item, release) : nil
        savePending()
    }

    private func saveObservations() {
        defaults.set(try? JSONEncoder().encode(observations), forKey: "githubObservations")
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

    func installed(_ result: UpdateResult, release: GitHubRelease) {
        let key = InstalledPackage.key(release.info.kind, release.info.id)
        receipts[key] = result.receipt
        observations[key] = nil
        saveObservations()
        defaults.set(try? JSONEncoder().encode(receipts), forKey: "githubReceipts")
        backups[key] = result.backup?.path
        defaults.set(backups, forKey: "githubRecovery")
        pending[key] = nil
        explanations[key] = nil
        reminders.hide(key, version: nil)
        saveReminders()
        savePending()
    }
}
