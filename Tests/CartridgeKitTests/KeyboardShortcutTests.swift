import Foundation
import Testing

@testable import CartridgeKit

struct KeyboardShortcutTests {
    @Test func defaultsAndAlternatives() {
        var keys = KeyboardShortcuts()
        #expect(keys[.home]?.display == "⌘H")
        #expect(keys[.hide]?.display == "⇧⌘H")
        #expect(keys[.controllers]?.display == "⌘K")
        #expect(keys[.shops]?.display == "⌘B")
        #expect(keys[.settings]?.display == "⌘,")
        #expect(keys[.fullScreen]?.display == "⌃⌘F")
        for action in ShortcutAction.allCases {
            #expect(keys.action(for: action.defaultShortcut) == action)
        }
        #expect(keys.action(for: KeyChord("b", modifiers: [])) == nil)
        #expect(keys.action(for: KeyChord("h", modifiers: [])) == nil)
        #expect(keys.assign(nil, to: .home) == nil)
        #expect(keys.action(for: KeyChord("H")) == nil)
        #expect(keys.action(for: KeyChord("\r")) == .home)
        #expect(keys.assign(KeyChord("\r"), to: .hide) != nil)
        #expect(keys.action(for: KeyChord("H", modifiers: [.command, .shift])) == .hide)
    }

    @Test func conflictsAndResets() {
        var keys = KeyboardShortcuts()
        #expect(keys.assign(KeyChord("K"), to: .home)?.contains("Controllers") == true)
        #expect(keys == KeyboardShortcuts())
        let custom = KeyChord("J", modifiers: [.control, .option, .shift, .command])
        #expect(custom.display == "⌃⌥⇧⌘J")
        #expect(keys.assign(custom, to: .home) == nil)
        #expect(keys.assign(custom, to: .home) == nil)
        #expect(keys.assign(KeyChord("h"), to: .settings) == nil)
        #expect(keys.assign(ShortcutAction.home.defaultShortcut, to: .home)?.contains("Settings") == true)
        #expect(keys[.home] == custom)
        #expect(keys.assign(ShortcutAction.settings.defaultShortcut, to: .settings) == nil)
        #expect(keys.assign(ShortcutAction.home.defaultShortcut, to: .home) == nil)
        #expect(keys == KeyboardShortcuts())
    }

    @Test func protectsEditingAndFixedCommands() {
        var keys = KeyboardShortcuts()
        for key in ["a", "x", "c", "v", "z", "i", "u", "q", "m", "w", "o", "r", "l", "y", "?"] {
            #expect(keys.assign(KeyChord(key), to: .controllers) != nil)
        }
        for key in ["s", "g", "w", "z", "/"] {
            #expect(keys.assign(KeyChord(key, modifiers: [.command, .shift]), to: .home) != nil)
        }
        for key in ["", " ", "hello", "\u{1B}", "\t", "\u{F729}"] {
            #expect(keys.assign(KeyChord(key), to: .settings) != nil)
        }
        #expect(keys.assign(KeyChord("p", modifiers: []), to: .hide) != nil)
        #expect(keys.assign(KeyChord("j", modifiers: [.control, .shift]), to: .hide) != nil)
        #expect(keys == KeyboardShortcuts())
    }

    @Test func shopsInheritsDefaultAlongsideEarlierOverrides() throws {
        let domain = "TeleOS.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let legacy: [String: KeyChord?] = ["home": KeyChord("j"), "controllers": nil]
        defaults.set(try JSONEncoder().encode(legacy), forKey: "keyboardShortcuts")
        var keys = KeyboardShortcuts(defaults: defaults)
        #expect(keys.action(for: KeyChord("b")) == .shops)
        #expect(keys.action(for: KeyChord("j")) == .home)
        #expect(keys[.controllers] == nil)
        #expect(keys.assign(KeyChord("B"), to: .hide)?.contains("Discover") == true)
        #expect(keys.assign(KeyChord("j"), to: .shops)?.contains("Home") == true)
        let custom = KeyChord("b", modifiers: [.command, .shift])
        #expect(keys.assign(custom, to: .shops) == nil)
        #expect(keys.action(for: KeyChord("b")) == nil)
        keys.save(to: defaults)
        #expect(KeyboardShortcuts(defaults: defaults) == keys)
        #expect(keys.assign(nil, to: .shops) == nil)
        keys.save(to: defaults)
        #expect(KeyboardShortcuts(defaults: defaults)[.shops] == nil)
        #expect(keys.assign(ShortcutAction.shops.defaultShortcut, to: .shops) == nil)
        keys.save(to: defaults)
        #expect(KeyboardShortcuts(defaults: defaults) == keys)
        #expect(keys[.home] == KeyChord("j"))
        #expect(keys[.controllers] == nil)
    }

    @Test func persistClearsAndSwaps() throws {
        let domain = "TeleOS.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var keys = KeyboardShortcuts(defaults: defaults)
        #expect(keys.assign(nil, to: .controllers) == nil)
        #expect(keys.assign(KeyChord("K"), to: .home) == nil)
        keys.save(to: defaults)
        #expect(KeyboardShortcuts(defaults: defaults) == keys)
        #expect(keys.assign(KeyChord("H"), to: .controllers) == nil)
        keys.save(to: defaults)
        let reloaded = try #require(UserDefaults(suiteName: domain))
        #expect(KeyboardShortcuts(defaults: reloaded) == keys)
        KeyboardShortcuts().save(to: defaults)
        #expect(KeyboardShortcuts(defaults: reloaded) == KeyboardShortcuts())
    }

    @Test func invalidPreferencesCannotShadowCommands() throws {
        let domain = "TeleOS.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for chord in [
            KeyChord("k"), KeyChord("q"), KeyChord("z", modifiers: []),
            KeyChord("j", modifiers: .init(rawValue: 255)),
        ] {
            let data = try JSONEncoder().encode(["home": chord, "hide": KeyChord("d")])
            defaults.set(data, forKey: "keyboardShortcuts")
            #expect(KeyboardShortcuts(defaults: defaults) == KeyboardShortcuts())
        }
        defaults.set(Data([255]), forKey: "keyboardShortcuts")
        #expect(KeyboardShortcuts(defaults: defaults) == KeyboardShortcuts())
    }
}
