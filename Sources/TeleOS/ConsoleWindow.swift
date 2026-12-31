import AppKit
import CartridgeKit
import SwiftUI

#if DEBUG
/// Keep test sheets off the desktop too. The live window and every non-hidden
/// check retain AppKit's regular positioning and interaction.
private final class TestableWindow: NSWindow {
    override func beginSheet(_ sheetWindow: NSWindow,
                             completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        if alphaValue == 0 && ignoresMouseEvents {
            sheetWindow.alphaValue = 0
            sheetWindow.ignoresMouseEvents = true
            sheetWindow.animationBehavior = .none
        }
        super.beginSheet(sheetWindow, completionHandler: handler)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if alphaValue == 0 && ignoresMouseEvents {
            return NSRect(origin: NSPoint(x: -50_000, y: -50_000), size: frameRect.size)
        }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}
#else
private typealias TestableWindow = NSWindow
#endif

@MainActor
final class ConsoleWindow: NSWindowController, NSWindowDelegate {
    let console: Console
    let homeView: NSHostingView<HomeScreen>
    let playerHint = PlayerHint(frame: .zero)
    let captureNotice = CaptureNotice(frame: .zero)
    let batteryHint = PlayerHint(frame: .zero, battery: true)
    private var powerProvider: HostPowerProviding?
    private var hostWarnings = HostPowerWarnings()
    private let stage = NSView()
    private var pendingImport: Int?
    private let homeButton = NSButton()
    private var monitor: Any?
    private var hideToken = 0
    private var keyBlock = Set<UInt16>()
    private var directionRevision: [UInt16: Int] = [:]
    private var scrollDistance: CGFloat = 0

    init(console: Console) {
        self.console = console
        homeView = NSHostingView(rootView: HomeScreen(console: console, hub: console.hub))
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = floor(min(1440, visible.width * 0.88, visible.height * 1.51))
        let size = NSSize(width: width, height: ceil(width * 9 / 16))
        let win = TestableWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init(window: win)
        console.host = self
        win.title = "TeleOS Game Console"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.titlebarSeparatorStyle = .none
        win.backgroundColor = NSColor(red: 0.025, green: 0.038, blue: 0.145, alpha: 1)
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.fullScreenPrimary]
        win.minSize = NSSize(width: 850, height: 510)
        win.acceptsMouseMovedEvents = true
        win.contentView = stage
        homeView.sizingOptions = []
        homeView.frame = stage.bounds
        homeView.autoresizingMask = [.width, .height]
        stage.addSubview(homeView)
        homeButton.image = NSImage(systemSymbolName: "house.fill", accessibilityDescription: "Home")
        homeButton.imagePosition = .imageLeading
        refreshHomeShortcut()
        homeButton.bezelStyle = .rounded
        homeButton.controlSize = .large
        homeButton.appearance = NSAppearance(named: .darkAqua)
        homeButton.target = self
        homeButton.action = #selector(goHome)
        homeButton.isHidden = true
        stage.addSubview(homeButton)
        stage.addSubview(playerHint)
        stage.addSubview(batteryHint)
        stage.addSubview(captureNotice)
        console.gallery.feedback = { [weak self] text, image, success in
            self?.captureNotice.show(text, image, success)
        }
        console.hub.onBatteryChange = { [weak self] in self?.updateBatteryHint() }
        win.center()
        if !console.testing { win.setFrameAutosaveName("TeleOS Main Window") }
        win.delegate = self
        if console.interactive { installMonitor() }
        stateChanged()
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        if console.startFullscreen && !console.testing { toggleFullscreen() }
    }

    func attach(_ session: GameSession) {
        pendingImport = nil
        session.saves?.imported = { [weak self, weak session] count in
            guard let self, session?.view.superview === stage else { return }
            // Some cartridges read saves before WebKit finishes loading.
            // Start the four seconds when this game is actually on screen.
            if console.state == .playing { captureNotice.showImport(count) }
            else { pendingImport = count }
        }
        stage.addSubview(session.view, positioned: .below, relativeTo: homeView)
        resizeContent()
    }

    func resizeContent() {
        let bounds = stage.bounds
        let fullscreen = window?.styleMask.contains(.fullScreen) == true
        let top: CGFloat = fullscreen ? 0 : 28
        let gameFrame = NSRect(x: 0, y: 0, width: bounds.width, height: max(1, bounds.height - top))
        if let live = console.session {
            live.view.frame = gameFrame
            live.resize(to: gameFrame.size, tvScale: console.tvScale)
        }
        let width = max(142, homeButton.intrinsicContentSize.width + 10)
        homeButton.frame = CGRect(x: bounds.midX - width / 2, y: bounds.height - top - 46, width: width, height: 42)
        playerHint.place(in: gameFrame)
        placeBatteryHint()
        captureNotice.place(in: gameFrame)
        console.reader?.resize(to: bounds.size)
    }

    func placeBatteryHint() {
        // Leave the status cluster and clock visible on the bare Home screen.
        // In play, keep the same corner as controller warnings.
        if console.atHome && console.panel == nil {
            batteryHint.place(in: stage.bounds, belowHeader: true)
        } else {
            let top: CGFloat = window?.styleMask.contains(.fullScreen) == true ? 0 : 28
            var area = stage.bounds
            area.size.height = max(0, area.height - top)
            batteryHint.place(in: area)
        }
    }

    func monitorPower(_ provider: HostPowerProviding) {
        powerProvider?.stop()
        powerProvider = provider
        provider.start { [weak self] power in
            guard let self else { return }
            if console.hostPower != power { console.hostPower = power }
            hostWarnings.update(power)
            updateBatteryHint()
        }
    }

    // Both sources wait for the same four-second, click-through card. Only
    // the visible source can cancel it. Recheck queued readings on dismissal.
    private func updateBatteryHint() {
        let hub = console.hub
        guard hub.active else {
            batteryHint.clear()
            return
        }
        if let current = batteryHint.content {
            switch current {
            case .controllerBattery(let player) where hub.players[player]?.battery?.needsCharge == true: return
            case .macBattery where console.hostPower.severity == .red: return
            default: batteryHint.clear()
            }
        }
        let next =
            hub.nextBatteryWarning().map(HintContent.controllerBattery)
            ?? hostWarnings.nextWarning().map(HintContent.macBattery)
        guard let next else { return }
        batteryHint.show(next, reduced: console.reducedMotion) { [weak self] in
            self?.updateBatteryHint()
        }
    }

    func refreshHomeShortcut() {
        let key = console.shortcuts[.home]?.display ?? "⌘↩"
        homeButton.title = " Home   \(key)"
        homeButton.toolTip = "Suspend this game and open Home (\(key))"
        homeButton.setAccessibilityLabel("Suspend game and open Home")
    }

    func stateChanged() {
        let playing = console.state == .playing
        playerHint.clear()
        if !playing { captureNotice.dismissImport() }
        else if let count = pendingImport {
            pendingImport = nil
            captureNotice.showImport(count)
        }
        homeView.isHidden = playing
        window?.isMovableByWindowBackground = !playing && console.reader == nil
        window?.title = playing ? (console.session?.game.title ?? "TeleOS") : "TeleOS Game Console"
        homeButton.isHidden = true
        if playing, let live = console.session {
            window?.makeFirstResponder(live.view)
            if !console.usingPad { showHomeButton(seconds: 2.3) }
        } else if console.reader == nil {
            window?.makeFirstResponder(nil)
        }
        resizeContent()
    }

    private func showHomeButton(seconds: Double) {
        guard console.state == .playing else { return }
        hideToken += 1
        let token = hideToken
        homeButton.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.hideToken == token else { return }
            self.homeButton.isHidden = true
        }
    }

    func toggleFullscreen() {
        guard !console.changingMode, !console.poweringOff, !console.installing, !console.software.reviewing,
            window?.attachedSheet == nil
        else { return }
        window?.toggleFullScreen(nil)
    }
    @objc private func goHome() { console.home() }

    func windowDidResize(_ notification: Notification) { resizeContent() }
    func windowWillEnterFullScreen(_ notification: Notification) {
        console.displayMode(fullscreen: false, changing: true)
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        console.displayMode(fullscreen: true, changing: true)
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        console.displayMode(fullscreen: false)
        resizeContent()
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        console.displayMode(fullscreen: true)
        resizeContent()
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        console.displayMode(fullscreen: true)
        resizeContent()
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        console.displayMode(fullscreen: false)
        resizeContent()
    }
    func windowDidBecomeKey(_ notification: Notification) {
        console.hub.active = !console.poweringOff
        console.updateAudio()
        console.updateTracking()
    }
    func windowDidResignKey(_ notification: Notification) {
        keyBlock.removeAll()
        directionRevision.removeAll()
        console.cancelRecording()
        // Scripted checks use simulated input only. They must not depend
        // on keyboard focus while AppKit switches Spaces.
        guard console.interactive else { return }
        console.shops.cancelControllerConsent()
        console.hub.active = false
        console.stats.track(nil)
    }
    func windowDidMiniaturize(_ notification: Notification) {
        console.shops.invalidateConsent()
        if console.state == .playing { console.home() }
        console.updateAudio()
    }
    func windowDidDeminiaturize(_ notification: Notification) { console.updateAudio() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if console.shutdownComplete { return true }
        console.requestQuit()
        return false
    }
    func windowWillClose(_ notification: Notification) {
        console.shops.invalidateConsent()
        powerProvider?.stop()
        powerProvider = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        console.closeLog()
    }

    private func installMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
        ]) {
            [weak self] event in
            guard let self, let window = self.window, NSApp.isActive, window.isKeyWindow,
                window.attachedSheet == nil, NSApp.modalWindow == nil,
                event.window == window
            else { return event }
            if self.console.shops.controllerPrompt != nil {
                if event.type == .keyDown { self.keyBlock.insert(event.keyCode) }
                if event.type != .mouseMoved && event.type != .keyUp {
                    self.console.shops.cancelControllerConsent()
                }
                return nil
            }
            if self.console.installing { return nil }
            switch event.type {
            case .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel:
                self.console.desktopInput(motion: event.type == .mouseMoved)
                if event.type == .mouseMoved { self.console.pointerNavigation = true }
                if event.type == .scrollWheel && self.console.atHome {
                    if case .gallery = self.console.panel {
                        self.scrollSelection(event, gallery: true)
                        return nil
                    } else if self.console.browsingShops || self.console.panel == nil {
                        self.scrollSelection(event, gallery: false)
                        return nil
                    }
                }
                if event.type == .mouseMoved && event.locationInWindow.y >= self.stage.bounds.height - 80 {
                    self.showHomeButton(seconds: 2)
                }
            case .keyUp:
                self.directionRevision.removeValue(forKey: event.keyCode)
                if self.keyBlock.remove(event.keyCode) != nil { return nil }
            case .keyDown:
                if self.routeKey(event) { return nil }
            default: break
            }
            return event
        }
    }

    func scrollSelection(_ event: NSEvent, gallery: Bool) {
        guard event.momentumPhase.isEmpty else { return }
        console.resetPointer()
        let x = event.scrollingDeltaX
        let y = event.scrollingDeltaY
        let amount = abs(x) > abs(y) ? x : y
        if event.phase == .began || scrollDistance * amount < 0 { scrollDistance = 0 }
        if amount == 0 { return }
        scrollDistance += amount
        if !event.hasPreciseScrollingDeltas || abs(scrollDistance) >= 50 {
            if console.browsingShops {
                console.handle(abs(x) > abs(y) ? (x < 0 ? .right : .left) : (y < 0 ? .down : .up))
            } else if gallery {
                console.handle(amount < 0 ? .right : .left)
            } else {
                console.focusCard(console.card + (amount < 0 ? 1 : -1))
            }
            scrollDistance = 0
        }
    }

    var acceptsCommands: Bool {
        guard let window, !window.isMiniaturized, window.attachedSheet == nil, NSApp.modalWindow == nil,
            !console.interactive || (NSApp.isActive && window.isKeyWindow)
        else { return false }
        return !console.poweringOff && !console.installing && !console.software.reviewing && !console.changingMode
    }

    var editingText: Bool {
        if window?.firstResponder is NSText || window?.firstResponder is NSTextField { return true }
        if let reader = console.reader { return reader.textFocus.editing }
        return console.state == .playing && console.session?.textFocus.editing == true
    }

    /// The menu and local event monitor use the same actions. The monitor
    /// consumes handled presses (including repeats) before WebKit or AppKit
    /// can perform a second action for the same event.
    func performShortcut(_ action: ShortcutAction) {
        guard acceptsCommands, console.recording == nil else { return }
        console.desktopInput()
        switch action {
        case .home: console.handle(.home)
        case .hide: NSApp.hide(nil)
        case .shops: console.openShops()
        case .controllers, .settings:
            if !console.atHome { console.home() }
            console.present(action == .controllers ? .controllers : .settings)
        case .fullScreen: toggleFullscreen()
        }
    }

    func routeKey(_ event: NSEvent) -> Bool {
        if event.type == .keyDown, event.window == window, console.shops.controllerPrompt != nil {
            keyBlock.insert(event.keyCode)
            console.shops.cancelControllerConsent()
            return true
        }
        guard event.type == .keyDown, event.window == window, acceptsCommands, !editingText else { return false }
        let code = event.keyCode
        if event.isARepeat {
            if keyBlock.contains(code) { return true }
        } else {
            // macOS can omit a key-up while Command is held.
            keyBlock.remove(code)
        }
        if console.recording != nil {
            keyBlock.insert(code)
            if !event.isARepeat { console.recordShortcut(event) }
            return true
        }
        if let chord = KeyChord(event: event), let shortcut = console.shortcuts.action(for: chord) {
            keyBlock.insert(code)
            if !event.isARepeat { performShortcut(shortcut) }
            return true
        }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .shift],
            event.charactersIgnoringModifiers?.lowercased() == "s"
        {
            if !event.isARepeat { console.handle(.capture) }
            keyBlock.insert(code)
            return true
        }
        console.desktopInput()
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        var action: ConsoleAction?
        switch code {
        case 115 where console.reader == nil: action = .home
        case 53 where console.reader != nil: action = .back
        case 53 where console.state == .loading: action = .back
        default:
            guard console.atHome else { return false }
            switch code {
            case 123: action = .left
            case 124: action = .right
            case 125: action = .down
            case 126: action = .up
            case 116: if case .gallery = console.panel { action = .previous }
            case 121: if case .gallery = console.panel { action = .next }
            case 36, 76, 49: action = .select
            case 53: action = .back
            case 51: action = .close
            case 48 where console.inSettings: action = event.modifierFlags.contains(.shift) ? .up : .down
            case 48: action = console.tool == nil ? .down : .up
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "p" where console.panel == nil:
                    if !event.isARepeat { console.requestPowerOff() }
                    return true
                case "m" where console.browsingShops:
                    if !event.isARepeat { console.shops.toggleMusic() }
                    return true
                case "i": action = .details
                case "[": action = .previous
                case "]": action = .next
                case "v" where console.panel == nil:
                    if !event.isARepeat { console.perform(.gallery) }
                    return true
                case "s" where console.panel == nil:
                    if !event.isARepeat { console.perform(.stats) }
                    return true
                case "h":
                    guard case .gallery = console.panel else { return false }
                    action = .close
                case "t":
                    guard case .stats = console.panel else { return false }
                    action = .close
                case "g" where console.panel == nil:
                    if !event.isARepeat { console.present(.library) }
                    return true
                case "l" where console.panel == nil:
                    if !event.isARepeat { console.openLog() }
                    return true
                case "c" where console.panel == nil:
                    if !event.isARepeat { console.perform(.controllers) }
                    return true
                default: return false
                }
            }
        }
        guard let action else { return false }
        if ![.up, .down, .left, .right].contains(action) {
            if event.isARepeat { return true }
            keyBlock.insert(code)
        } else if event.isARepeat {
            let revision = directionRevision[code]
            if revision != console.settingsInputRevision && (revision != nil || !console.settingsPath.isEmpty) {
                return true
            }
        } else {
            directionRevision[code] = console.settingsInputRevision
        }
        console.handle(action)
        return true
    }
}
