import AppKit
import CartridgeKit
import SwiftUI

@MainActor
final class ConsoleWindow: NSWindowController, NSWindowDelegate {
    let console: Console
    let homeView: NSHostingView<HomeScreen>
    let playerHint = PlayerHint(frame: .zero)
    let captureNotice = CaptureNotice(frame: .zero)
    let batteryHint = PlayerHint(frame: .zero, battery: true)
    private let stage = NSView()
    private let homeButton = NSButton()
    private var monitor: Any?
    private var hideToken = 0
    private var keyBlock = Set<UInt16>()
    private var scrollDistance: CGFloat = 0

    init(console: Console) {
        self.console = console
        homeView = NSHostingView(rootView: HomeScreen(console: console, hub: console.hub))
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = floor(min(1440, visible.width * 0.88, visible.height * 1.51))
        let size = NSSize(width: width, height: ceil(width * 9 / 16))
        let win = NSWindow(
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
        homeButton.title = " Home   ⌘↩"
        homeButton.bezelStyle = .rounded
        homeButton.controlSize = .large
        homeButton.appearance = NSAppearance(named: .darkAqua)
        homeButton.toolTip = "Suspend this game and open Home"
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
        if !console.testing || CommandLine.arguments.contains("--preview") { installMonitor() }
        stateChanged()
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        if console.startFullscreen && !console.testing { toggleFullscreen() }
    }

    func attach(_ session: GameSession) {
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
        homeButton.frame = CGRect(x: bounds.midX - 71, y: bounds.height - top - 46, width: 142, height: 42)
        playerHint.place(in: gameFrame)
        batteryHint.place(in: gameFrame)
        captureNotice.place(in: gameFrame)
        console.reader?.resize(to: bounds.size)
    }

    // Battery alerts have a separate position and never arm the Change
    // Order shortcut. Show simultaneous low batteries one at a time.
    private func updateBatteryHint() {
        let hub = console.hub
        if let player = batteryHint.player {
            if hub.active && hub.players[player]?.battery?.needsCharge == true { return }
            batteryHint.clear()
        }
        if let index = hub.nextBatteryWarning() {
            batteryHint.show(index, reduced: console.reducedMotion) { [weak self] in
                self?.updateBatteryHint()
            }
        }
    }

    func stateChanged() {
        let playing = console.state == .playing
        playerHint.clear()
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
        // Scripted checks use simulated input only. They must not depend
        // on keyboard focus while AppKit switches Spaces.
        guard !console.testing else { return }
        console.hub.active = false
        console.stats.track(nil)
    }
    func windowDidMiniaturize(_ notification: Notification) {
        if console.state == .playing { console.home() }
        console.updateAudio()
    }
    func windowDidDeminiaturize(_ notification: Notification) { console.updateAudio() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if console.poweringOff || console.installing { return false }
        if console.session != nil {
            console.requestClose()
            return false
        }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        console.closeLog()
    }

    private func installMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel,
        ]) {
            [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil,
                event.window == window
            else { return event }
            if self.console.installing { return nil }
            switch event.type {
            case .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel:
                self.console.desktopInput(motion: event.type == .mouseMoved)
                if event.type == .mouseMoved { self.console.pointerNavigation = true }
                if event.type == .scrollWheel && self.console.atHome {
                    if case .gallery = self.console.panel {
                        self.scrollSelection(event, gallery: true)
                        return nil
                    } else if self.console.panel == nil {
                        self.scrollSelection(event, gallery: false)
                        return nil
                    }
                }
                if event.type == .mouseMoved && event.locationInWindow.y >= self.stage.bounds.height - 80 {
                    self.showHomeButton(seconds: 2)
                }
            case .keyUp:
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
            if gallery {
                console.handle(amount < 0 ? .right : .left)
            } else {
                console.focusCard(console.card + (amount < 0 ? 1 : -1))
            }
            scrollDistance = 0
        }
    }

    func routeKey(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        if keyBlock.contains(code) && event.isARepeat { return true }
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
            case 48: action = console.tool == nil ? .down : .up
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "p" where console.panel == nil:
                    if !event.isARepeat { console.requestPowerOff() }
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
        }
        console.handle(action)
        return true
    }
}
