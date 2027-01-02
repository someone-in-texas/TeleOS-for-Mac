#if DEBUG
import AppKit
import ApplicationServices
import CartridgeKit
import CryptoKit

private struct SettingsTrace: Decodable {
    let format: Int
    let categories: [String]
    let steps: [Step]
    struct Step: Decodable {
        let input: String
        let category: String?
        let pane: String
        let row: Int?
        let music: Int?
    }
}

extension ConsoleChecks {
    // TeleOS Platform saves-enabled variant. Both hosts run this same
    // trace without a network connection, checkout or resource dependency.
    private static func settingsTrace(_ c: Console) throws {
        let url = Resources.project.appendingPathComponent("Tests/Fixtures/settings-saves-v1.json")
        let bytes = try Data(contentsOf: url)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try require(hash == "a8d83b469bbca0eacc6e25ff1c2cce1e037dbe06c9986182f1fe5ae777d45d40", "Settings fixture drift")
        let trace = try JSONDecoder().decode(SettingsTrace.self, from: bytes)
        try require(trace.format == 1 && trace.categories == SettingsCategory.visible.map(\.rawValue), "Rail order")
        let actions: [String: ConsoleAction] = [
            "up": .up, "down": .down, "left": .left, "right": .right, "previous": .previous, "next": .next,
            "select": .select, "back": .back, "home": .home,
        ]
        for (index, step) in trace.steps.enumerated() {
            if step.input == "open" {
                c.perform(.settings)
            } else if let action = actions[step.input] {
                c.handle(action)
            } else { throw CartridgeError("Unknown Settings input") }
            let message = "Settings step \(index + 1) after \(step.input)"
            if step.pane == "home" {
                try require(c.panel == nil && c.settingsPath.isEmpty, message)
                continue
            }
            try require(c.inSettings && c.settingsCategory.rawValue == step.category, message)
            try require(c.settingsRail == (step.pane == "rail"), message)
            if let row = step.row { try require(c.row == row, message) }
            if let music = step.music { try require(c.music == music, message) }
        }
    }

    static func checkSettings(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard c.testing, !c.interactive, let window = host.window else { throw CartridgeError("Need test window") }
        let review = ["--preview", "--quick", "--settings"]
        try require(Application.settingsPreviewUsesControllers(review), "Interactive Settings has no controller input")
        for arguments in [["--preview"], ["--smoke", "--settings"], review + ["--smoke"],
                          review + ["--battery"], review + ["--offscreen"]] {
            try require(!Application.settingsPreviewUsesControllers(arguments), "Checks would access controllers")
        }
        try require(c.hub.powerOutputs == nil && c.quitRequested != nil,
            "Settings checks require isolated input and a working quit handler")
        if CommandLine.arguments.contains("--fullscreen") { return try await settingsWindow(host, window) }
        let mode = window.styleMask.contains(.fullScreen)
        try require(c.music == 2 && c.chimes && c.menuHaptics && c.restoreLights && c.tvScale
            && !c.reducedMotion && !c.startFullscreen, "Settings defaults changed")
        try settingsTrace(c)
        let ids = [
            ["music", "chimes"], ["tvScale", "fullscreen", "window"],
            ["controllers", "menuHaptics", "restoreLights", "controllerTypes", "importController", "bluetooth"],
            ["keyboardMouse"], ["motion"],
            ["saves-all","saves-import","saves-export","saves-backup","saves-history","saves-storage",
             "saves-gallery","saves-removed"],
            ["manageShops", "shopChecks"], ["updates"], ["about"], ["help", "teleOSLog", "website"],
        ]
        c.perform(.settings)
        try require(c.settingsCategory == .help && c.settingsRail, "Lost in-session category")
        for (category, expected) in zip(SettingsCategory.visible, ids) {
            c.chooseCategory(category, enter: false)
            try require(c.choices.map(\.id) == expected, "Missing action in " + category.title)
            for icon in [category.icon] + c.choices.map(\.icon) {
                try require(NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil, "Missing " + icon)
            }
        }
        c.chooseCategory(.saveData, enter: true)
        try require(c.settingsCategory == .saveData && !c.settingsRail, "Missing Save Data category")
        c.handle(.back)
        try require(c.music == 2 && c.chimes && c.menuHaptics && c.tvScale && !c.startFullscreen
            && !c.reducedMotion && !c.software.automatic, "Preview changed a preference")
        try require(window.styleMask.contains(.fullScreen) == mode, "Settings changed window mode")
        c.handle(.back)
        try require(c.tool == .settings, "Gear lost focus")
        c.home()
        c.present(.updates)
        try require(c.panel?.captureLabel == "Updates", "Update badge did not open the list")
        c.handle(.back)
        try require(c.inSettings && c.settingsCategory == .updates && !c.settingsRail
            && c.choices[c.row].id == "updates", "Update badge parent lost")
        c.present(.help)
        c.handle(.back)
        try require(c.settingsCategory == .help && c.choices[c.row].id == "help", "Help deep link")
        c.handle(.back)
        c.handle(.back)
        try require(c.panel == nil && c.tool == nil, "Deep links changed Home focus")
        print("PASS P01 shared input trace, ten pages, eleven original commands, badge, Help and window mode")
        try await settingsInput(host, window)
        try await settingsLayout(host)
        try settingsPersistence()
    }

    private static func settingsWindow(_ host: ConsoleWindow, _ window: NSWindow) async throws {
        let c = host.console
        guard !CommandLine.arguments.contains("--offscreen"), NSApp.isActive,
            window.isKeyWindow, !window.styleMask.contains(.fullScreen)
        else { throw CartridgeError("Need a foreground, windowed test app") }
        c.desktopInput()
        c.perform(.settings)
        c.chooseCategory(.display, enter: true)
        let preference = c.startFullscreen
        for target in [true, false] {
            c.activateSetting("window")
            try await wait("Settings display switch") { !c.changingMode && c.isFullscreen == target }
            try await pause(0.3)
            try require(window.styleMask.contains(.fullScreen) == target && c.inSettings && !c.settingsRail
                && c.settingsCategory == .display && c.choices[c.row].id == "window"
                && c.startFullscreen == preference, "Lost Settings on display change")
            try capture(host.homeView, target ? "settings-fullscreen" : "settings-windowed")
            if target {
                c.home()
                c.perform(.settings)
                try require(c.settingsRail && c.settingsCategory == .display && !c.allowsDesktop
                    && window.styleMask.contains(.fullScreen), "Opening Settings changed full screen")
                c.handle(.right)
            }
        }
        c.home()
        print("PASS native Settings display switch, full-screen re-entry and return to window")
    }

    private static func settingsInput(_ host: ConsoleWindow, _ window: NSWindow) async throws {
        let c = host.console
        func key(_ code: UInt16, _ text: String, held: Bool = false, flags: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: held, keyCode: code), host.routeKey(event)
            else { throw CartridgeError("Unhandled Settings key \(code)") }
        }
        c.present(.details)
        c.handle(.down)
        let start = c.choices[c.row].id
        try key(43, ",", flags: .command)
        c.chooseCategory(.sound, enter: true)
        c.focusSetting(0)
        c.handle(.back)
        try key(124, "\u{F703}", held: true)
        try require(c.settingsRail, "An unrelated held key entered Sound")
        try key(124, "\u{F703}")
        try key(124, "\u{F703}", held: true)
        try require(c.music == 2 && !c.settingsRail, "Held Right carried into music")
        try key(124, "\u{F703}")
        try require(c.music == 3, "Fresh Right did not adjust music")
        c.activateSetting("music", adjustment: -1)
        try key(48, "\t")
        try require(c.row == 1 && c.music == 2, "Tab or minus button")
        try key(48, "\t", flags: .shift)
        try require(c.row == 0, "Reverse tab")
        c.handle(.back)
        c.navigationPriority = NavigationPriority()
        var held = PadState()
        held.buttons[15] = 1
        c.hub.simulate(index: 0, PadState())
        c.hub.simulate(index: 0, held)
        try await pause(0.65)
        c.hub.simulate(index: 0, held)
        try require(c.usingPad && c.inSettings && !c.settingsRail && c.music == 2, "Held pad crossed panes")
        c.hub.simulate(index: 0, PadState())
        try await tap(15, c)
        try require(c.music == 3, "Pad failed to adjust volume")
        try await tap(14, c)
        try await tap(0, c)
        try require(c.settingsRail && c.music == 2, "B from music")
        c.desktopInput()
        c.chooseCategory(.display, enter: true)
        c.focusSetting(2)
        c.navigationPriority = NavigationPriority()
        try await tap(1, c)
        try require(!c.startFullscreen && !c.isFullscreen && c.row == 1, "Pad inherited a desktop control")
        c.chooseCategory(.controllers, enter: true)
        try await tap(1, c)
        c.handle(.down)
        c.handle(.select)
        c.handle(.select)
        guard case .testPad(0) = c.panel else { throw CartridgeError("Controller test route") }
        c.hub.simulate(index: 0, nil)
        try require(!c.usingPad && c.panel?.captureLabel == "Player", "Lost pad stranded the tester")
        c.hub.simulate(index: 0, PadState(), model: .horipad)
        c.handle(.back)
        try require(c.choices[c.row].lights == 0, "Player selection on Back")
        try require(c.choices.count == 7 && c.choices.last?.title == "Paired Controllers",
            "Unexpected actions in controller manager")
        c.handle(.back)
        try require(c.inSettings && c.choices[c.row].id == "controllers", "Direct controller parent")
        c.activateSetting("controllerTypes")
        guard case .controllerTypes = c.panel else { throw CartridgeError("Missing Controller Types") }
        c.handle(.back)
        try require(c.inSettings && c.choices[c.row].id == "controllerTypes", "Types selection on Back")
        c.focusSetting(2)
        c.navigationPriority = NavigationPriority()
        try await tap(1, c)
        try require(!c.restoreLights && !c.hub.autoLights, "Pad could not turn off player lights")
        try await tap(1, c)
        try require(c.restoreLights && c.hub.autoLights, "Player lights did not turn back on")
        try require(c.choices.suffix(2).allSatisfy { $0.enabled && !$0.available(toPad: true) },
            "Controller could open a desktop action")
        c.desktopInput()
        c.chooseCategory(.keyboard, enter: true)
        c.handle(.select)
        c.handle(.select)
        c.handle(.back)
        try require(c.recording == nil && c.panel?.captureLabel == "Keyboard & Mouse", "Recording stole Back")
        c.handle(.back)
        c.chooseCategory(.shops, enter: true)
        c.handle(.select)
        try require(c.browsingShops && c.shops.page == .manage && !host.canCapture, "Shop manager restrictions")
        c.handle(.back)
        try require(c.inSettings && c.choices[c.row].id == "manageShops", "Shop manager selection")
        c.chooseCategory(.help, enter: true)
        try require(Resources.copyright == "© \(Calendar(identifier: .gregorian).component(.year, from: Date()))",
            "Copyright year")
        let website = c.choices.last!
        try require(website.id == "website" && website.title == "www.teleos.games"
            && website.available(toPad: false) && !website.available(toPad: true), "Website input policy")
        c.activateSetting("teleOSLog")
        c.handle(.back)
        try require(c.inSettings && c.choices[c.row].id == "teleOSLog", "Offline log selection")
        c.handle(.back)
        c.handle(.back)
        try require(c.panel?.captureLabel == "Game Details" && c.choices[c.row].id == start, "Invoking panel lost")
        c.home()
        c.perform(.controllers)
        try await pause(0.25)
        try capture(host.homeView, "settings-manage-controllers")
        c.handle(.back)
        try require(c.panel == nil && c.tool == .controllers, "Direct Controllers route changed")
        c.home()
        let store = c.shops
        c.openShops()
        await store.firstLoad?.value
        guard let sample = store.shops.first(where: \.sample) else { throw CartridgeError("Missing offline sample") }
        store.browse(sample.id)
        let item = store.focus.item
        store.showItem(item)
        try require(store.page == .detail && store.visited[sample.id] == nil, "Offline shop detail")
        try key(43, ",", flags: .command)
        c.chooseCategory(.shops, enter: true)
        c.handle(.select)
        try require(store.page == .manage && store.visited[sample.id] == nil, "Manager cleared an interrupted visit")
        c.handle(.back)
        c.handle(.back)
        c.handle(.back)
        try require(c.browsingShops && c.tool == .shops && store.page == .detail && store.source == sample.id
            && store.focus.item == item && !store.returnToSettings && !host.canCapture, "Lost the invoking shop item")
        c.home()
        print("PASS P02 held keyboard and pad, pointer actions, disconnect, reconnect, nested Back and callers")
    }

    private static func settingsLayout(_ host: ConsoleWindow) async throws {
        let c = host.console
        let view = host.homeView
        let size = view.frame.size
        let mask = view.autoresizingMask
        let motion = c.reducedMotion
        view.autoresizingMask = []
        defer {
            view.setFrameSize(size)
            view.autoresizingMask = mask
            c.settingsLabelSamples = [:]
            c.reducedMotion = motion
            c.home()
        }
        c.perform(.settings)
        c.chooseCategory(.sound, enter: false)
        try await pause(0.25)
        try capture(view, "settings-sound")
        // Let the bitmap drawing transaction finish before querying SwiftUI.
        try await pause(0.1)
        try await settingsAccessibility(host)
        view.setFrameSize(CGSize(width: 850, height: 480))
        c.chooseCategory(.display, enter: true)
        c.focusSetting(1)
        c.usingPad = true
        try await pause(0.25)
        try require(view.bounds.size == CGSize(width: 850, height: 480), "Small content dimensions")
        try capture(view, "settings-display-small")
        c.usingPad = false
        c.focusSetting(2)
        c.displayMode(fullscreen: false, changing: true)
        c.handle(.select)
        try require(!c.choices[2].enabled && !host.canCapture && !c.startFullscreen, "Transition enabled desktop input")
        c.displayMode(fullscreen: true)
        try require(c.row == 2 && c.choices[2].title.contains("windowed"), "Display transition lost selection")
        c.displayMode(fullscreen: false)
        c.chooseCategory(.accessibility, enter: true)
        c.activateSetting("motion")
        try require(c.reducedMotion, "Motion control")
        c.chooseCategory(.help, enter: true)
        c.settingsLabelSamples = Dictionary(uniqueKeysWithValues: SettingsCategory.visible.map {
            ($0.title, $0.title + " with a longer translated category name")
        })
        c.settingsLabelSamples["Controls & AirPlay"] = "Controls & AirPlay"
            + String(repeating: " with extended instructions for a television display", count: 14)
        c.focusSetting(1)
        try await pause(0.3)
        func columns(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(columns)
        }
        let panes = columns(view)
        try require(panes.count == 2, "Expected two native Settings columns, got \(panes.count)")
        for pane in panes {
            let clip = pane.contentView
            let height = clip.documentRect.height - clip.bounds.height
            try require(height > 5 && clip.documentRect.width <= clip.bounds.width + 1, "Labels overflowed horizontally or did not wrap")
            clip.scroll(to: NSPoint(x: 0, y: height - 2))
            pane.reflectScrolledClipView(clip)
        }
        try await pause(0.2)
        let offsets = panes.map { $0.contentView.bounds.minY }
        try require(offsets.allSatisfy { $0 > 0 }, "Independent Settings scrolling")
        try capture(view, "settings-scroll-small")
        c.handle(.select)
        try await pause(0.2)
        try require(c.panel?.captureLabel == "TeleOS Developer Log", "Opened the wrong row after scrolling")
        c.handle(.back)
        try await pause(0.3)
        let restored = columns(view).map { $0.contentView.bounds.minY }
        try require(restored.count == 2 && zip(offsets, restored).allSatisfy { abs($0 - $1) < 1 },
            "Settings scroll offsets \(offsets) returned as \(restored)")
        c.settingsLabelSamples = [:]
        c.reducedMotion = motion
        for page in SettingsCategory.visible {
            c.chooseCategory(page, enter: true)
            c.focusSetting(0)
            try await pause(0.2)
            let panes = columns(view).map(\.contentView)
            try require(panes.count == 2 && panes.allSatisfy { $0.documentRect.width <= $0.bounds.width + 1 },
                "Small window overflow in " + page.title)
            try capture(view, "settings-page-" + page.rawValue)
            if page == .controllers {
                try require(panes.allSatisfy { $0.documentRect.height <= $0.bounds.height + 1 },
                    "Controller settings do not fit at minimum size")
            }
        }
        try await settingsList(c, scrollers: { columns(view) })
        c.chooseCategory(.system, enter: true)
        let scale = host.window?.backingScaleFactor ?? 1
        view.setFrameSize(CGSize(width: 3840 / scale, height: 2160 / scale))
        try await pause(0.25)
        try require(view.convertToBacking(view.bounds).size == CGSize(width: 3840, height: 2160), "TV size")
        try capture(view, "settings-system-tv")
        c.handle(.select)
        try require(c.panel?.captureLabel == "TeleOS for Mac", "System information")
        try require(c.choices.last?.id == "website" && !c.choices.last!.available(toPad: true), "About link")
        c.handle(.back)
        try require(c.inSettings && !c.settingsRail && c.choices[c.row].id == "about", "System return")
        print("PASS P03 850 × 480 and UHD, two scroll offsets, long labels, reduced motion and display state")
    }

    private static func settingsList(_ c: Console, scrollers: () -> [NSScrollView]) async throws {
        let folder = c.hub.catalog.personal
        guard c.testing, folder.standardizedFileURL.path == c.personal.appendingPathComponent("MyControllers").path,
            c.personal.lastPathComponent.hasPrefix("test-"),
            folder.resolvingSymlinksInPath().path == folder.path
        else { throw CartridgeError("Expected an isolated controller folder") }
        let stick = try String(contentsOf: Resources.project.appendingPathComponent(
            "Examples/Controllers/Arcade Stick/Controller.xml"), encoding: .utf8)
        for index in 10...22 {
            let file = folder.appendingPathComponent("Test \(index)/Controller.xml")
            try require(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path), "Reused test folder")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let xml = stick.replacingOccurrences(of: "arcade-stick", with: "stick-\(index)")
                .replacingOccurrences(of: "Arcade Stick", with: "Test \(index)")
            try xml.write(to: file, atomically: true, encoding: .utf8)
        }
        c.hub.refreshProfiles()
        c.chooseCategory(.controllers, enter: true)
        c.activateSetting("controllerTypes")
        try require(c.choices.count >= 15, "Missing synthetic profiles")
        c.row = 9
        let selected = c.choices[c.row].id
        try await pause(0.25)
        guard let scroll = scrollers().first else { throw CartridgeError("Missing profile list") }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 14))
        scroll.reflectScrolledClipView(clip)
        try await pause(0.15)
        let y = clip.bounds.minY
        try require(y > 0, "Profile list did not scroll")
        c.handle(.select)
        try await pause(0.2)
        guard case .profile(selected) = c.panel else { throw CartridgeError("Unexpected controller profile") }
        c.handle(.back)
        try await pause(0.25)
        let back = scrollers().first?.contentView.bounds.minY ?? -1
        try require(c.choices[c.row].id == selected && abs(y - back) < 1,
            "Profile list offset \(y) returned as \(back)")
        c.handle(.back)
        try require(c.inSettings && c.settingsCategory == .controllers && c.choices[c.row].id == "controllerTypes",
            "Profile stack return")
        print("PASS nested controller list position and selection")
    }

    private static func settingsAccessibility(_ host: ConsoleWindow) async throws {
        // Query only this test process. SwiftUI builds the accessibility
        // tree lazily, even after the hosting view has drawn its controls.
        func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
            return value
        }
        var buttons: [String: AXUIElement] = [:]
        func inspect(_ node: AXUIElement, depth: Int) {
            guard depth < 24 else { return }
            if attribute(node, kAXRoleAttribute) as? String == kAXButtonRole {
                if let name = attribute(node, kAXDescriptionAttribute) as? String
                    ?? attribute(node, kAXTitleAttribute) as? String
                {
                    buttons[name] = node
                }
                return
            }
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                inspect(child, depth: depth + 1)
            }
        }
        let app = AXUIElementCreateApplication(getpid())
        var match: AXUIElement?
        var result = AXError.success
        for _ in 0..<15 {
            var raw: CFTypeRef?
            result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
            let windows = raw as? [AXUIElement] ?? []
            match = windows.first { attribute($0, kAXTitleAttribute) as? String == host.window?.title }
            if windows.count == 1, attribute(windows[0], kAXRoleAttribute) as? String == kAXApplicationRole {
                // Some offscreen environments proxy AXWindows back to the
                // application. Do not misreport a recursive menu as a test.
                if CommandLine.arguments.contains("--offscreen") {
                    print("UNVERIFIED native AX button names and activation · no AXWindow from the offscreen host")
                    return
                }
            }
            if match != nil { break }
            try await pause(0.1)
        }
        guard let window = match else {
            throw CartridgeError("Missing accessibility window (AX result \(result.rawValue))")
        }
        // Inspect the hosted content, leaving AppKit's window controls alone.
        for child in attribute(window, kAXChildrenAttribute) as? [AXUIElement] ?? []
        where attribute(child, kAXRoleAttribute) as? String == kAXGroupRole {
            inspect(child, depth: 0)
        }
        let required = SettingsCategory.visible.map(\.title)
            + ["Close Settings", "Home music", "Menu sounds", "Quieter", "Louder"]
        let missing = required.filter { buttons[$0] == nil }
        try require(missing.isEmpty, "Settings accessibility names missing: \(missing)")
        guard let volume = buttons["Home music"], let sounds = buttons["Menu sounds"], let display = buttons["Display"]
        else { throw CartridgeError("Missing Settings controls") }
        try require(attribute(volume, kAXValueAttribute) as? String == "2 / 5"
            && attribute(sounds, kAXValueAttribute) as? String == "On", "Missing spoken Settings values")
        try require(AXUIElementPerformAction(display, kAXPressAction as CFString) == .success,
            "Cannot open Display from accessibility")
        try await wait("Opening Display with accessibility") {
            host.console.settingsCategory == .display && !host.console.settingsRail
        }
        print("PASS named Settings buttons, spoken values and native accessibility activation")
    }

    private static func settingsPersistence() throws {
        let name = "TeleOS.check.settings." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: name) else { throw CartridgeError("No test preferences") }
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(5, forKey: "music")
        for key in ["chimes", "tvScale", "menuHaptics", "restoreLights"] { defaults.set(false, forKey: key) }
        for key in ["fullscreen", "motion"] { defaults.set(true, forKey: key) }
        var keys = KeyboardShortcuts()
        try require(keys.assign(nil, to: .controllers) == nil && keys.assign(KeyChord("9"), to: .settings) == nil,
            "Could not seed shortcuts")
        keys.save(to: defaults)
        let first = Console(defaults: defaults, testing: true)
        defer { try? FileManager.default.removeItem(at: first.personal) }
        let before = defaults.persistentDomain(forName: name) ?? [:]
        try require(first.music == 5 && !first.chimes && !first.tvScale && first.startFullscreen
            && first.reducedMotion && !first.menuHaptics && !first.restoreLights && first.shortcuts == keys,
            "Custom preferences were not loaded")
        first.present(.settings)
        for page in SettingsCategory.visible { first.chooseCategory(page, enter: false) }
        try require(NSDictionary(dictionary: before).isEqual(to: defaults.persistentDomain(forName: name) ?? [:]),
            "Browsing wrote preferences")
        first.chooseCategory(.sound, enter: true)
        first.activateSetting("music", adjustment: -1)
        first.activateSetting("chimes")
        first.toggleMusic()
        try require(first.music == 0, "Speaker did not mute")
        first.toggleMusic()
        first.chooseCategory(.display, enter: true)
        first.activateSetting("tvScale")
        first.activateSetting("fullscreen")
        first.chooseCategory(.accessibility, enter: true)
        first.activateSetting("motion")
        first.chooseCategory(.controllers, enter: true)
        first.activateSetting("menuHaptics")
        first.activateSetting("restoreLights")
        first.home()
        var expected = before
        expected["music"] = 4
        for key in ["chimes", "tvScale", "menuHaptics", "restoreLights"] { expected[key] = true }
        for key in ["fullscreen", "motion"] { expected[key] = false }
        try require(NSDictionary(dictionary: expected).isEqual(to: defaults.persistentDomain(forName: name) ?? [:]),
            "Settings wrote unexpected data")
        let next = Console(defaults: defaults, testing: true)
        defer { try? FileManager.default.removeItem(at: next.personal) }
        next.perform(.settings)
        try require(next.settingsCategory == .sound && next.settingsRail && next.music == 4
            && next.chimes && next.tvScale && !next.startFullscreen && !next.reducedMotion
            && next.menuHaptics && next.restoreLights && next.hub.autoLights && next.shortcuts == keys,
            "Relaunch lost preferences")
        // A second disposable Console has its own library and receipt ledger.
        let library = LibraryUpdatePreferences(defaults: defaults, personal: next.personal)
        let additions = Set((defaults.persistentDomain(forName: name) ?? [:]).keys).subtracting(before.keys)
        try require(additions == [library.key("githubReceipts"), library.key("githubReceiptsInitialized")],
            "Unexpected preferences after starting a fresh library")
        print("PASS P04 same existing keys, custom values, mute, cleared and remapped shortcuts, fresh navigation")
    }
}
#endif
