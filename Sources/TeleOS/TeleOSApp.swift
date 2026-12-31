import AppKit
import CartridgeKit
import Foundation

@main @MainActor
struct TeleOSApp {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--source-info" {
            // Used by the local packager. A checkout may have moved ahead
            // by the time the user next opens the installed application.
            guard CommandLine.arguments.count == 3,
                let revision = try? GitCheckout(URL(fileURLWithPath: CommandLine.arguments[2])).revision(),
                let encoded = try? JSONEncoder().encode(revision)
            else { exit(1) }
            FileHandle.standardOutput.write(encoded)
            return
        }
        if CommandLine.arguments.dropFirst().first == "--list-controllers" {
            ControllerIdentity.list()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--validate-controller" {
            validateProfile(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "--validate-shop" {
            validateShop(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "--mark-unread" {
            let defaults = UserDefaults.standard
            let library = Resources.library(
                external: defaults.stringArray(forKey: "cartridges") ?? [], lastPlayed: [:])
            guard CommandLine.arguments.count == 3,
                let game = library.games.first(where: { $0.id == CommandLine.arguments[2] })
            else {
                let ids = library.games.map(\.id).joined(separator: ", ")
                FileHandle.standardError.write(
                    Data("Use --mark-unread with an installed cartridge ID (\(ids)).\n".utf8))
                exit(64)
            }
            GameUpdates(defaults: defaults).markUnread(game)
            guard defaults.synchronize() else { exit(74) }
            DistributedNotificationCenter.default().postNotificationName(
                Resources.updateNotice, object: Bundle.main.bundleIdentifier, userInfo: nil,
                deliverImmediately: true)
            print("Marked \(game.id) as unread.")
            return
        }
        if CommandLine.arguments.contains("--check-controller") {
            checkController()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--validate-starter" {
            do {
                _ = try CometPackage(resources: Resources.root)
                print("Verified Comet Run " + CometRelease.bundled.version)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(64)
            }
            return
        }
        let setup = CommandLine.arguments.dropFirst().first == "--install-games"
        let checks = CommandLine.arguments.contains("--smoke") || CommandLine.arguments.contains("--preview")
        if setup || !checks {
            let previous = setup && CommandLine.arguments.count == 3
                ? URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true) : nil
            let ready = prepareGames(previous: previous)
            if setup { exit(ready ? 0 : 74) }
        }
        let app = NSApplication.shared
        let delegate = Application()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    // Local installation prepares the library before exchanging signed apps.
    // A portable application or a system update can also arrive without the
    // install script. Only its very first open needs to do this work.
    private static func prepareGames(previous: URL?) -> Bool {
        let external = UserDefaults.standard.stringArray(forKey: "cartridges") ?? []
        let library = StarterLibrary(personal: Resources.personal, resources: Resources.root,
            external: external.map { URL(fileURLWithPath: $0) }, standalone: Resources.defaultLibrary)
        if library.configured { return true }
        let online = ProcessInfo.processInfo.environment["TELEOS_OFFLINE"] != "1"
        var result: Bool?
        Task {
            do {
                try await library.setup(host: Resources.version, online: online, previousResources: previous)
                result = true
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                result = false
            }
        }
        while result == nil {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        return result == true
    }

    /// Read only the selected snapshot. No UI, library, network or registration.
    private static func validateShop(_ arguments: [String]) {
        do {
            guard arguments.count == 1, let path = arguments.first, !path.isEmpty else {
                throw CartridgeError("Use --validate-shop with a folder, TeleOS-Shop.xml, --example or --gallery.")
            }
            let selection =
                path == "--example"
                ? Resources.shops.appendingPathComponent("Orbit Arcade", isDirectory: true)
                : URL(fileURLWithPath: path)
            if path == "--example", !FileManager.default.fileExists(atPath: selection.path) {
                throw CartridgeError("Orbit Arcade is a test fixture. Choose its folder in the TeleOS source tree.")
            }
            let shop =
                try path == "--gallery"
                ? GameGallery.bundled(in: Resources.shops).catalog : ShopCatalog(at: selection)
            func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
            print("\(shop.name) · \(shop.id) · v\(shop.version) · \(shop.updatePolicy.rawValue) policy")
            let collections = count(shop.collections.count, "collection")
            let sources = count(shop.entries.count, "distinct source")
            print("\(collections) · \(sources)")
            for shelf in shop.collections {
                print("  \(shelf.name) · \(count(shelf.members.count, "listing"))")
            }
            if shop.sourceMovesDigest != nil { print("Source Moves 1 · declarations checked") }
            var pending = 0
            for entry in shop.entries {
                if let package = entry.package {
                    let info = package.info
                    let version = info.version.map { " · v\($0)" } ?? ""
                    let age = info.shopListing?.minimumAge.map { " · ages \($0)+" } ?? ""
                    let pictures = count(entry.pictures.count, "screenshot")
                    print("\(info.kind.label) · \(info.title) · \(info.id)\(version)\(age) · \(pictures)")
                } else if case .repository(let repo) = entry.source {
                    pending += 1
                    let kind = entry.kind.label.lowercased()
                    print("Unchecked \(kind) · \(repo.url) · \(entry.commit ?? "unpinned")")
                }
            }
            let unchecked = count(pending, "GitHub source")
            print("Valid shop format \(ShopCatalog.format) · offline · \(unchecked) unchecked")
        } catch {
            FileHandle.standardError.write(Data("Shop validation failed — \(error.localizedDescription)\n".utf8))
            exit(64)
        }
    }

    /// Offline profile and input fixture check. No app, HID manager or writes.
    private static func validateProfile(_ arguments: [String]) {
        do {
            guard arguments.count == 1 || (arguments.count == 3 && arguments[1] == "--report") else {
                throw CartridgeError("Use --validate-controller <folder or Controller.xml> [--report <hex bytes>].")
            }
            let selection = URL(fileURLWithPath: arguments[0])
            let profile = try ControllerProfile(at: selection)
            print("\(profile.name) · \(profile.id) · \(profile.driver.rawValue) · v\(profile.version)")
            guard arguments.count == 3 else { return }
            guard let report = profile.report else { throw CartridgeError("Only HID mappings take reports.") }
            let text = arguments[2].filter { !$0.isWhitespace }
            let digits = Array(text.utf8)
            guard digits.count == report.byteCount * 2 else {
                throw CartridgeError("Expected \(report.byteCount) input bytes.")
            }
            let bytes = try stride(from: 0, to: digits.count, by: 2).map { index -> UInt8 in
                let pair = String(decoding: digits[index...index + 1], as: UTF8.self)
                guard let value = UInt8(pair, radix: 16) else {
                    throw CartridgeError("Use hexadecimal byte pairs.")
                }
                return value
            }
            guard let state = report.decode(id: report.id, bytes: bytes) else {
                throw CartridgeError("Report ID mismatch.")
            }
            print("Buttons \(state.buttons)\nAxes \(state.axes)\nHome \(state.home) · Capture \(state.capture)")
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(64)
        }
    }

    /// The sleep diagnostic requires explicit invocation and exactly one pad.
    static func checkController() {
        let link = SwitchPadLink()
        var devices = PlayerSlots<String>()
        var received = Set<String>()
        var slept = false
        var confirmed = Set<String>()
        let sleepTest = CommandLine.arguments.contains("--test-sleep")
        let lightTest = CommandLine.arguments.contains("--light")
        link.connected = { key, model in
            guard let index = devices.connect(key) else { return }
            print("Player \(index + 1) verified Bluetooth \(model.displayName)")
            if slept || lightTest {
                link.restoreLight(index + 1, on: key) { devices.seats[index] == key }
            }
        }
        link.disconnected = { key, requested in
            devices.disconnect(key)
            received.remove(key)
            confirmed.remove(key)
            if requested {
                print("Sleep confirmed. Press a button to wake the controller.")
                slept = true
            }
        }
        link.report = { key, _ in
            if received.insert(key).inserted, let index = devices.seats.firstIndex(of: key) {
                print("Player \(index + 1) input verified")
            }
        }
        link.status = { key, status in
            guard let index = devices.seats.firstIndex(of: key) else { return }
            print("Player \(index + 1) \(status ?? "light set")")
            if status == nil { confirmed.insert(key) }
        }
        let catalog = ControllerCatalog(
            bundled: Resources.controllers,
            personal: Resources.personal.appendingPathComponent("MyControllers"))
        guard link.start(catalog.builtIns) else {
            print("IOHID unavailable")
            return
        }
        defer { link.stop() }
        RunLoop.main.run(until: Date().addingTimeInterval(lightTest ? 3.0 : 1.5))
        let keys = devices.seats.compactMap { $0 }
        if keys.isEmpty { print("No verified Bluetooth Switch controllers") }
        if sleepTest && !lightTest {
            guard keys.count == 1, let key = keys.first else {
                print("Sleep test requires exactly one verified Bluetooth Switch controller")
                return
            }
            link.send(.sleep, to: key)
            let timeout = Date().addingTimeInterval(180)
            while Date() < timeout && !(slept && received.contains(key) && confirmed.contains(key)) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            }
            print(
                slept && received.contains(key) && confirmed.contains(key)
                    ? "Sleep, wake, input and light confirmed" : "Timed out")
        }
    }
}
