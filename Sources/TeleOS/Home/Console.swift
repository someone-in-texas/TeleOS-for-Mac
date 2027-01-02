import AppKit
import CartridgeKit
import SwiftUI
import WebKit

enum HomeTool: Int {
    case controllers, gallery, stats, shops, settings, fullScreen, allGames, power
    static let shortcuts: [Self] = [.controllers, .gallery, .stats, .shops, .settings, .fullScreen]
    var name: String {
        switch self {
        case .controllers: return "Controllers"
        case .gallery: return "Gallery"
        case .stats: return "Play Stats"
        case .shops: return ShortcutAction.shops.title
        case .settings: return "Settings"
        case .fullScreen: return "Full Screen"
        case .allGames: return "All Games"
        case .power: return "Power Off TeleOS"
        }
    }
    var icon: String {
        switch self {
        case .controllers: return "gamecontroller.fill"
        case .gallery: return "photo.on.rectangle.angled"
        case .stats: return "chart.bar.fill"
        case .shops: return "safari.fill"
        case .settings: return "gearshape.fill"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        case .allGames: return "square.grid.2x2.fill"
        case .power: return "power"
        }
    }
}

enum Panel {
    case library, details, controllers, controllerTypes
    case saveData
    case addGame(fromLibrary: Bool)
    case profile(String)
    case controllerProblem(String)
    case libraryGame(String)
    case gameStats(String, fromLibrary: Bool)
    case player(Int)
    case testPad(Int)
    case order(moving: Int?)
    case updates, packageChecks
    case updateItem(String)
    case paired, settings, keyboardMouse, help, teleOSLog, about, stats, gallery, shops
    case power(UUID, controller: Bool)
    case closeGame(launch: Cartridge?, fragment: String?)
    case problem(String, String)
}

enum PlayState { case home, loading, playing, stopping }

@MainActor
final class Console: ObservableObject {
    @Published private(set) var games: [Cartridge] = []
    @Published private(set) var unread = Set<String>()
    private let updates: GameUpdates
    let software: SoftwareUpdates
    let shops: ShopStore
    private var scannedFiles: [URL: Date] = [:]
    private(set) var images: [String: NSImage] = [:]
    static let homeLimit = 20
    // Go To and a suspended game must still be able to select a cover
    // outside the usual first twenty. Keep that exception local to Home.
    private var lastCoverIndex: Int?
    @Published var card = 0
    @Published var tool: HomeTool? {
        didSet {
            if tool == .allGames && oldValue != tool { lastShortcut = oldValue ?? .controllers }
        }
    }
    private(set) var lastShortcut: HomeTool = .controllers
    @Published var settingsCategory: SettingsCategory = .sound
    @Published var settingsRail = true
    var settingsPath: [SettingsReturn] = []
    var settingsRows: [SettingsCategory: String] = [:]
    var settingsInputRevision = 0
    #if DEBUG
    @Published var settingsLabelSamples: [String: String] = [:]
    #endif
    var settingsHover: String?
    var settingsOffsets: [SettingsScroll: NSRect] = [:]
    @Published var panel: Panel? {
        didSet {
            // A key held across a panel transition must be released first.
            settingsInputRevision &+= 1
            if panel == nil { settingsPath.removeAll() }
            cancelRecording()
            if case .closeGame = panel {
                if case .shops = oldValue { returnToShop = true } else { returnToShop = false }
            } else {
                returnToShop = false
            }
            if case .shops = oldValue, !browsingShops {
                shops.leave(preservingVisit: inSettings && settingsPath.first?.shop != nil)
            }
            host?.placeBatteryHint()
        }
    }
    private(set) var returnToShop = false
    @Published var recording: ShortcutAction?
    @Published var shortcutError: String?
    @Published var shortcuts: KeyboardShortcuts {
        didSet {
            guard shortcuts != oldValue else { return }
            shortcuts.save(to: defaults)
            shortcutsChanged?()
        }
    }
    var shortcutsChanged: (() -> Void)?
    @Published var hostPower: HostPower = .unknown
    @Published var row = 0
    @Published var releaseIndex = 0
    @Published var libraryOrder: LibraryOrder = .home
    var calendarReturn: Panel?
    private var logReturn: (Panel, Int)?
    @Published var orderFeedback: String?
    @Published var state: PlayState = .home {
        didSet {
            if state != oldValue { navigationPriority = NavigationPriority() }
            if state != .home { shops.stopNetwork() }
            hub.inGame = state == .playing
            host?.stateChanged()
            updateTracking()
            updateAudio()
        }
    }
    @Published var reader: LogReader?
    @Published private(set) var isFullscreen = false
    @Published private(set) var changingMode = false
    @Published private(set) var shutdownMessage: String?
    private(set) var shutdownComplete = false
    private var powerSelectAfter: TimeInterval = 0

    // InputGate requires a release. Also absorb a burst of taps carried
    // across the transition so the player can read the warning.
    func acceptPowerSelection() -> Bool {
        guard case .power(_, true) = panel else { return true }
        let now = ProcessInfo.processInfo.systemUptime
        guard now < powerSelectAfter else { return true }
        powerSelectAfter = now + 0.3
        return false
    }
    var quitRequested: (() -> Void)?
    var restartingForUpdate = false
    var poweringOff: Bool { shutdownMessage != nil }
    var installing: Bool { software.installing != nil }
    var allowsDesktop: Bool { !isFullscreen && !changingMode && !poweringOff && !installing }
    @Published var usingPad = false {
        willSet { if newValue != usingPad { shops.rememberAction() } }
        didSet { if oldValue != usingPad { shops.rememberAction() } }
    }
    var navigationPriority = NavigationPriority()
    var pointerNavigation = false
    private var hoverCandidate: Int?
    @Published var toast: String?
    @Published var music: Int {
        didSet {
            defaults.set(music, forKey: "music")
            updateAudio()
        }
    }
    @Published var chimes: Bool {
        didSet {
            defaults.set(chimes, forKey: "chimes")
            audio.effectsEnabled = chimes
        }
    }
    @Published var menuHaptics: Bool {
        didSet {
            defaults.set(menuHaptics, forKey: "menuHaptics")
            if !menuHaptics { hub.stopMenuHaptics() }
        }
    }
    @Published var restoreLights: Bool {
        didSet {
            defaults.set(restoreLights, forKey: "restoreLights")
            hub.autoLights = restoreLights
            if restoreLights {
                for i in hub.players.indices where hub.players[i] != nil { hub.identify(i) }
            }
        }
    }
    @Published var reducedMotion: Bool { didSet { defaults.set(reducedMotion, forKey: "motion") } }
    @Published var tvScale: Bool {
        didSet {
            defaults.set(tvScale, forKey: "tvScale")
            host?.resizeContent()
        }
    }
    @Published var startFullscreen: Bool { didSet { defaults.set(startFullscreen, forKey: "fullscreen") } }

    let hub: ControllerHub
    let personal: URL
    let paired = PairedControllers()
    let audio: MenuAudio
    let stats: PlayStats
    let gallery: Gallery
    let saveProfile: SaveProfile
    lazy var saves = SaveCenter(console: self)
    @Published var savePage: SavePage?
    var duplicateGameIDs = Set<String>()
    let defaults: UserDefaults
    let testing: Bool
    // Only scripted checks without interactive input can run behind other
    // windows. The isolated preview uses the same focus rules as the app.
    var interactive: Bool {
        #if DEBUG
        if testing {
            let arguments = CommandLine.arguments
            return arguments.contains("--preview")
                || (arguments.contains("--shortcuts") && !arguments.contains("--offscreen"))
        }
        #endif
        return true
    }
    private(set) var lastPlayed: [String: Date]
    private(set) var session: GameSession?
    weak var host: ConsoleWindow?
    private var libraryIssues = [String]()
    private var toastNumber = 0
    private var loadNumber = 0
    private var callbacksAfterClose: [() -> Void] = []
    private var previousVolume = 2
    private var external: [String] {
        get { defaults.stringArray(forKey: "cartridges") ?? [] }
        set { defaults.set(newValue, forKey: "cartridges") }
    }

    init(defaults: UserDefaults = .standard, testing: Bool = false) {
        self.testing = testing
        personal =
            testing
            ? Resources.project.appendingPathComponent(".build/test-" + UUID().uuidString) : Resources.personal
        if testing {
            do { try StarterLibrary(personal: personal, resources: Resources.root).install() }
            catch { assertionFailure("Cannot prepare the isolated starter game: \(error)") }
        }
        hub = ControllerHub(personal: personal)
        let profile = SaveProfile.directory(testing: testing, personal: personal)
        saveProfile = SaveProfile(root: profile)
        let photos = testing ? profile : personal
        gallery = Gallery(store: PhotoStore(folder: photos.appendingPathComponent("MyPhotos", isDirectory: true)))
        self.defaults = defaults
        shortcuts = KeyboardShortcuts(defaults: defaults)
        updates = GameUpdates(defaults: defaults)
        software = SoftwareUpdates(defaults: defaults, personal: personal)
        shops = ShopStore(personal: personal, defaults: defaults, testing: testing)
        stats = PlayStats(defaults: defaults)
        audio = MenuAudio(
            enabled: !testing
                || CommandLine.arguments.contains("--preview") && !CommandLine.arguments.contains("--offscreen"))
        defaults.register(defaults: [
            "music": 2, "chimes": true, "menuHaptics": true, "restoreLights": true, "tvScale": true,
        ])
        music = min(5, max(0, defaults.integer(forKey: "music")))
        chimes = defaults.bool(forKey: "chimes")
        menuHaptics = defaults.bool(forKey: "menuHaptics")
        tvScale = defaults.bool(forKey: "tvScale")
        startFullscreen = defaults.bool(forKey: "fullscreen")
        restoreLights = defaults.bool(forKey: "restoreLights")
        reducedMotion = defaults.bool(forKey: "motion")
        lastPlayed = defaults.dictionary(forKey: "lastPlayed") as? [String: Date] ?? [:]
        software.console = self
        shops.console = self
        audio.effectsEnabled = chimes
        gallery.shutter = { [weak audio] in audio?.play(.capture) }
        hub.autoLights = restoreLights
        hub.onAction = { [weak self] action, index in
            guard let self else { return }
            self.shops.inputPlayer = index
            defer { self.shops.inputPlayer = nil }
            if self.shops.controllerPrompt != nil {
                self.shops.confirmInput(action, player: index)
            } else {
                self.pad(action, player: index)
            }
        }
        hub.onGameInput = { [weak self] index in
            guard let self, self.state == .playing, let live = self.session, index >= live.access.count
            else { return }
            self.host?.playerHint.show(index, reduced: self.reducedMotion)
        }
        hub.onFrames = { [weak self] frames in self?.session?.input(frames) }
        hub.onConnection = { [weak self] message in
            guard let self else { return }
            if let prompt = self.shops.controllerPrompt,
                self.hub.connection(for: prompt.player) != prompt.connection
            {
                self.shops.cancelControllerConsent()
            }
            if let player = self.host?.playerHint.player, self.hub.players[player] == nil {
                self.host?.playerHint.clear()
            }
            if case .order = self.panel {
                self.panel = .order(moving: nil)
                self.orderFeedback = message
                self.row = 0
            }
            if !self.hub.players.contains(where: { $0 != nil }) { self.usingPad = false }
            if !self.settingsPath.isEmpty {
                if case .testPad(let index) = self.panel, self.hub.players[index] == nil {
                    self.dismissPanel()
                }
                self.restoreSettingsFocus()
            }
            if self.state == .home && self.panel == nil && self.reader == nil { self.notify(message) }
        }
        reloadLibrary()
    }

    var allGamesCard: Int? { games.count > Self.homeLimit ? Self.homeLimit : nil }
    var addGameCard: Int { allGamesCard.map { $0 + 1 } ?? games.count }
    var selected: Cartridge? { gameOnShelf(at: card) }

    func gameOnShelf(at index: Int) -> Cartridge? {
        guard index < Self.homeLimit, games.indices.contains(index) else { return nil }
        if index == Self.homeLimit - 1, let lastCoverIndex, games.indices.contains(lastCoverIndex) {
            return games[lastCoverIndex]
        }
        return games[index]
    }

    func selectCover(_ id: String?) {
        let index = games.firstIndex { $0.id == id } ?? 0
        lastCoverIndex = index >= Self.homeLimit ? index : nil
        card = min(index, Self.homeLimit - 1)
    }
    var suspended: Bool { state == .home && session?.suspended == true }
    var atHome: Bool { state == .home && reader == nil && !poweringOff && !installing }
    func isToolEnabled(_ item: HomeTool, fromController: Bool = false) -> Bool {
        switch item {
        case .fullScreen: return !changingMode && !fromController
        case .power: return canPowerOff
        default: return true
        }
    }
    var issues: [String] { libraryIssues }

    func displayMode(fullscreen: Bool, changing: Bool = false) {
        shops.rememberAction()
        if changing || isFullscreen != fullscreen { shops.invalidateConsent() }
        isFullscreen = fullscreen
        changingMode = changing
        shops.rememberAction()
        resetPointer()
        if changing, case .power = panel { panel = nil }
        if !allowsDesktop && hub.scanning { hub.stopDiscovery() }
        if !settingsPath.isEmpty {
            restoreSettingsFocus()
        } else if panel != nil {
            let rows = choices
            if !rows.indices.contains(row) || !rows[row].enabled {
                row = rows.firstIndex(where: \.enabled) ?? 0
            }
        }
        session?.setImmersive(!allowsDesktop)
    }

    var canPowerOff: Bool {
        !changingMode && !poweringOff && !installing && !software.reviewing &&
            host?.window?.attachedSheet == nil && NSApp.modalWindow == nil
    }

    func requestPowerOff(fromController: Bool = false) {
        guard atHome, canPowerOff, panel == nil else { return }
        if fromController || session != nil {
            if fromController { powerSelectAfter = ProcessInfo.processInfo.systemUptime + 0.3 }
            present(.power(UUID(), controller: fromController))
        } else {
            shutDown()
        }
    }

    // Window close and Quit must leave the window alive for the shutdown screen.
    // Preserve Close Game as a separate action that returns to the shelf.
    func requestQuit() {
        guard canPowerOff else { return }
        if case .power = panel { return }
        if reader != nil { closeLog() }
        if case .saveData = panel { saves.cancel() }
        if state == .playing { home() }
        if state == .loading { closeGame() }
        if suspended {
            present(.power(UUID(), controller: false))
        } else {
            shutDown()
        }
    }

    func confirmPowerOff(_ request: UUID) {
        guard atHome, canPowerOff, case .power(let current, _) = panel, current == request else { return }
        shutDown()
    }

    private func shutDown() {
        guard canPowerOff else { return }
        shops.stopNetwork()
        shops.invalidateConsent()
        shutdownMessage = "Disconnecting supported controllers…"
        panel = nil
        toast = nil
        hub.active = false
        updateAudio()
        stats.track(nil)
        Task {
            let remaining = await hub.powerDown()
            if remaining > 0 {
                shutdownMessage =
                    remaining == 1
                    ? "One controller may need to be turned off manually."
                    : "\(remaining) controllers may need to be turned off manually."
                try? await Task.sleep(for: .seconds(2))
            } else {
                shutdownMessage = session == nil ? "Quitting TeleOS…" : "Closing the suspended game…"
                // A quick Bluetooth disconnect can otherwise make the power
                // screen look like the app simply disappeared.
                try? await Task.sleep(for: .milliseconds(1800))
            }
            // Use the ordinary game lifecycle and let AppKit terminate only
            // after the document's synchronous save handlers have run.
            closeGame {
                self.shutdownComplete = true
                self.quitRequested?()
            }
        }
    }

    /// A resting pointer must not move the selection on wake, on returning
    /// Home or when the shelf slides underneath it. A brief dwell also lets
    /// the cursor cross other covers on the way to a shortcut.
    func hoverCard(_ index: Int, over: Bool) {
        guard over else {
            if hoverCandidate == index { hoverCandidate = nil }
            return
        }
        guard pointerNavigation, atHome, panel == nil else { return }
        hoverCandidate = index
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.hoverCandidate == index, self.pointerNavigation,
                self.atHome, self.panel == nil
            else { return }
            self.hoverCandidate = nil
            self.focusCard(index)
        }
    }

    func resetPointer() {
        pointerNavigation = false
        hoverCandidate = nil
        settingsHover = nil
    }

    func reloadLibrary(focus id: String? = nil) {
        let keep = id ?? selected?.id
        let library = Resources.library(
            external: external, lastPlayed: lastPlayed, testing: testing, testPersonal: personal)
        libraryIssues = library.issues
        duplicateGameIDs = library.duplicateIDs
        var all = library.games
        if let game = session?.game, !all.contains(where: { $0.id == game.id }) {
            all = Library.ordered(all + [game], lastPlayed: lastPlayed)
        }
        images = Dictionary(
            uniqueKeysWithValues: all.compactMap { game -> (String, NSImage)? in
                guard let data = game.icon, let image = NSImage(data: data) else { return nil }
                return (game.id, image)
            })
        games = all
        scannedFiles = fileDates()
        if !software.packages.isEmpty { software.refresh(online: false) }
        refreshUpdates()
        selectCover(keep)
        tool = nil
    }

    func refreshUpdates() {
        unread = Set(games.filter { updates.isUnread($0, lastPlayed: lastPlayed[$0.id]) }.map(\.id))
    }

    // Dates only decide whether to rescan. Copying a package or checking out
    // identical content must never, by itself, produce an update notification.
    private func fileDates() -> [URL: Date] {
        var dates: [URL: Date] = [:]
        for game in games {
            for url in [game.manifest, game.site.appendingPathComponent(game.entry)] {
                dates[url] = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
        }
        return dates
    }

    func checkForUpdates() {
        guard !installing else { return }
        if !testing { shops.warm() }
        software.startup()
        if atHome, panel == nil, fileDates() != scannedFiles {
            reloadLibrary()
        } else {
            refreshUpdates()
        }
    }

    func markUnread(_ game: Cartridge) {
        updates.markUnread(game)
        unread.insert(game.id)
        panel = nil
        notify("\(game.title) marked as unread")
    }

    func chooseCartridge(fromController: Bool = false) {
        guard atHome, !changingMode, !software.reviewing, host?.window?.attachedSheet == nil else { return }
        if fromController || shops.inputPlayer != nil {
            openShops()
            return
        }
        desktopInput()
        let fromLibrary = if case .library = panel { true } else { false }
        present(.addGame(fromLibrary: fromLibrary))
    }

    func addGameManually() {
        guard case .addGame = panel, atHome, allowsDesktop, !usingPad, shops.inputPlayer == nil,
            !software.reviewing, host?.window?.attachedSheet == nil
        else { return }
        chooseSource(.game) { [weak self] in self?.chooseLocalCartridge() }
    }

    func usePersonalCopy(of previous: InstalledPackage?) {
        guard let previous, previous.kind == .game, previous.checkout == nil else { return }
        let old = previous.folder.appendingPathComponent("cartridge.xml").path
        external = external.filter { $0 != old }
    }

    private func chooseLocalCartridge() {
        guard atHome, allowsDesktop, !usingPad, let window = host?.window, window.attachedSheet == nil else {
            return
        }
        let picker = NSOpenPanel()
        picker.title = "Add Game"
        picker.message = "Choose a trusted cartridge.xml or the folder containing it."
        picker.allowedContentTypes = [.xml]
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.prompt = "Add Game"
        picker.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = picker.url else { return }
            self?.add(url)
        }
    }

    func add(_ url: URL) {
        guard allowsDesktop, !software.reviewing else { return }
        if reader != nil { closeLog() }
        if state == .playing || state == .loading { home() }
        guard state == .home else { return }
        do {
            let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            let game = try Cartridge(at: isDirectory ? url.appendingPathComponent("cartridge.xml") : url)
            if let existing = games.first(where: { $0.id == game.id }), existing.manifest != game.manifest {
                throw CartridgeError(
                    "Another game uses this ID. Give the cartridge a unique ID to keep saves separate.")
            }
            if !games.contains(where: { $0.manifest == game.manifest }) {
                external = external.filter { FileManager.default.fileExists(atPath: $0) } + [game.manifest.path]
            }
            panel = nil
            reloadLibrary(focus: game.id)
            notify("\(game.title) is ready to play")
        } catch { present(.problem("Can’t add this game", error.localizedDescription)) }
    }

    private var starter: StarterLibrary { StarterLibrary(personal: personal, resources: Resources.root) }

    private func gamePin(_ game: Cartridge) -> ShopPin? {
        software.packages.first {
            $0.kind == .game && $0.itemID == game.id && $0.folder.path == game.manifest.deletingLastPathComponent().path
        }?.pin
    }

    func forgetSelected() {
        guard let game = selected, canForget(game) else { return }
        if starter.canRemove(game, pin: gamePin(game)) {
            do { try starter.remove(game, pin: gamePin(game)) }
            catch {
                present(.problem("Can’t remove this game", error.localizedDescription))
                return
            }
        }
        external = external.filter { $0 != game.manifest.path }
        panel = nil
        reloadLibrary()
        notify("Removed from the library. Game files and saves are unchanged.")
    }

    func canForget(_ game: Cartridge) -> Bool {
        guard session?.game.id != game.id, software.installing == nil, !software.reviewing else { return false }
        return external.contains(game.manifest.path) || starter.canRemove(game, pin: gamePin(game))
    }

    func startSelected(fromController: Bool = false) {
        guard state == .home else { return }
        if let selected {
            play(selected)
        } else if card == allGamesCard {
            present(.library)
            row = Self.homeLimit - 1
        } else {
            chooseCartridge(fromController: fromController)
        }
    }

    func play(_ game: Cartridge, fragment: String? = nil) {
        guard state == .home, !poweringOff, !installing, !software.reviewing else { return }
        if reader != nil { closeLog() }
        if let current = session {
            if current.game.id == game.id {
                resume()
            } else {
                present(.closeGame(launch: game, fragment: fragment))
            }
            return
        }
        panel = nil
        tool = nil
        toast = nil
        hub.releaseInputs()
        do {
            // Revalidate the site on every launch. A game may have been rebuilt
            // or moved since the library was opened.
            let cartridge = try Cartridge(at: game.manifest)
            guard cartridge.id == game.id else { throw CartridgeError("Cartridge ID changed. Refresh All Games.") }
            if cartridge.portableSaves != nil && duplicateGameIDs.contains(cartridge.id) {
                throw CartridgeError("Two games share this ID. Resolve the duplicate before using Save Data.")
            }
            let live = try GameSession(
                game: cartridge, frames: hub.frames, immersive: !allowsDesktop,
                store: testing ? .nonPersistent() : nil, profile: saveProfile)
            live.saves?.canConfirm = { [weak self] in
                guard let self else { return false }
                return self.allowsDesktop && self.host?.window?.attachedSheet == nil && NSApp.isActive
            }
            live.saves?.warning = { [weak self] in
                self?.toast = "Final save failed. Check Save Data before transferring."
            }
            session = live
            live.didLoad = { [weak self, weak live] in
                guard let self, let live, self.session === live, self.state == .loading else { return }
                if let index = self.games.firstIndex(where: { $0.id == game.id }) {
                    self.games[index] = cartridge
                    self.selectCover(game.id)
                }
                // The user can switch apps or minimize while WebKit loads.
                // In that case there was no playing game for resign to pause.
                if self.interactive, !NSApp.isActive || self.host?.window?.isMiniaturized == true {
                    live.suspend()
                    self.state = .home
                } else {
                    self.beginPlaying(cartridge)
                }
            }
            live.showHome = { [weak self] controllers in
                self?.home()
                if controllers { self?.present(.controllers) }
            }
            live.playerCountChanged = { [weak self] first in
                self?.host?.playerHint.clear()
                self?.hub.releaseInputs(startingAt: first)
            }
            live.playRumble = hub.rumble
            live.failed = { [weak self, weak live] detail in
                guard let self, self.session === live else { return }
                self.closeGame { self.present(.problem(game.title, detail)) }
            }
            host?.attach(live)
            audio.play(.launch)
            state = .loading
            live.load(fragment: fragment)
            loadNumber += 1
            let token = loadNumber
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self, self.state == .loading, self.loadNumber == token else { return }
                self.closeGame {
                    self.present(.problem("Launch timed out", "Check the game’s entry file and local assets."))
                }
            }
        } catch { present(.problem("Couldn’t open \(game.title)", error.localizedDescription)) }
    }

    /// Only foreground play counts. A load suspended in the background
    /// reaches this point for the first time when the player resumes it.
    private func beginPlaying(_ game: Cartridge) {
        lastPlayed[game.id] = Date()
        defaults.set(lastPlayed, forKey: "lastPlayed")
        games = Library.ordered(games, lastPlayed: lastPlayed)
        selectCover(game.id)
        // A suspended build can be older than the cartridge on the shelf.
        updates.played(game)
        refreshUpdates()
        state = .playing
    }

    func home() {
        guard !installing else { return }
        resetPointer()
        if reader != nil {
            closeLog()
            return
        }
        if state == .loading {
            closeGame()
            return
        }
        guard state == .playing, let session else {
            if atHome {
                panel = nil
                tool = nil
                // Closing a Home panel must leave A ready to resume, even
                // when new games sit to the left of the suspended title.
                selectCover(session?.game.id)
            }
            return
        }
        session.suspend()
        selectCover(session.game.id)
        tool = nil
        panel = nil
        state = .home
        checkForUpdates()
        audio.play(.home)
    }

    func resume() {
        guard let session, suspended, !poweringOff, !installing, !software.reviewing else { return }
        if reader != nil { closeLog() }
        panel = nil
        toast = nil
        beginPlaying(session.game)
        session.resume(frames: hub.frames)
        audio.play(.select)
    }

    func closeGame(completion: (() -> Void)? = nil) {
        if let completion { callbacksAfterClose.append(completion) }
        if state == .stopping { return }
        guard let live = session else {
            finishClose()
            return
        }
        panel = nil
        state = .stopping
        live.close { [weak self] in self?.finishClose() }
    }

    private func finishClose() {
        session = nil
        state = .home
        let callbacks = callbacksAfterClose
        callbacksAfterClose.removeAll()
        for callback in callbacks { callback() }
    }

    func openLog() {
        guard let game = logGame, game.logURL != nil, atHome else { return }
        logReturn = nil
        if let panel {
            switch panel {
            case .libraryGame: logReturn = (panel, 2)
            case .library, .gameStats, .shops: logReturn = (panel, row)
            default: break
            }
        }
        panel = nil
        toast = nil
        hub.releaseInputs()
        let log = LogReader(game: game)
        log.dismiss = { [weak self] in self?.closeLog() }
        log.play = { [weak self] fragment in self?.play(game, fragment: fragment) }
        reader = log
        updateAudio()
        host?.stateChanged()
        log.reload()
    }

    func closeLog() {
        guard let reader else { return }
        resetPointer()
        reader.close()
        self.reader = nil
        if let (origin, index) = logReturn {
            panel = origin
            row = index
            logReturn = nil
        }
        hub.releaseInputs()
        host?.stateChanged()
        updateAudio()
    }

    func updateAudio() {
        let active = NSApp.isActive && host?.window?.isMiniaturized != true && !poweringOff
        if state == .loading, active, music > 0 {
            audio.fadeOut()
            return
        }
        let track: MenuAudio.Track = browsingShops ? .shop(shops.music) : .home
        audio.update(atHome: atHome && active, level: music, track: track)
    }

    func updateTracking() {
        let focused = NSApp.isActive && host?.window?.isKeyWindow == true && host?.window?.isMiniaturized == false
        stats.track(state == .playing && (testing || focused) ? session?.game : nil)
    }

    func toggleMusic() {
        if music > 0 {
            previousVolume = music
            music = 0
        } else {
            music = previousVolume
        }
    }

    func notify(_ message: String) {
        toastNumber += 1
        let ticket = toastNumber
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.7) { [weak self] in
            if self?.toastNumber == ticket { self?.toast = nil }
        }
    }
}
