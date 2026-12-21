import Foundation

public enum ShortcutAction: String, CaseIterable, Sendable {
    case home, hide, controllers, shops, settings, fullScreen

    public var title: String {
        switch self {
        case .home: return "Home / Resume"
        case .hide: return "Hide TeleOS"
        case .controllers: return "Controllers"
        case .shops: return "Discover"
        case .settings: return "Settings"
        case .fullScreen: return "Toggle Full Screen"
        }
    }

    public var defaultShortcut: KeyChord {
        switch self {
        case .home: return KeyChord("h")
        case .hide: return KeyChord("h", modifiers: [.shift, .command])
        case .controllers: return KeyChord("k")
        case .shops: return KeyChord("b")
        case .settings: return KeyChord(",")
        case .fullScreen: return KeyChord("f", modifiers: [.control, .command])
        }
    }
}

/// Store the character shown on the menu, independent of hardware key codes.
public struct KeyChord: Hashable, Codable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let command = Self(rawValue: 1)
        public static let shift = Self(rawValue: 2)
        public static let option = Self(rawValue: 4)
        public static let control = Self(rawValue: 8)
    }

    public let key: String
    public let modifiers: Modifiers

    public init(_ key: String, modifiers: Modifiers = .command) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    public var display: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + (key == "\r" ? "↩" : key.uppercased())
    }

    public var isPrintable: Bool {
        guard key.utf16.count == 1, let scalar = key.unicodeScalars.first else { return false }
        return CharacterSet.alphanumerics.contains(scalar) || CharacterSet.punctuationCharacters.contains(scalar)
            || CharacterSet.symbols.contains(scalar)
    }
}

public struct KeyboardShortcuts: Equatable, Sendable {
    private static let preference = "keyboardShortcuts"
    private static let homeAlternative = KeyChord("\r")
    private var bindings = Dictionary(
        uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultShortcut) })

    public init() {}

    public subscript(action: ShortcutAction) -> KeyChord? { bindings[action] }

    public func action(for chord: KeyChord) -> ShortcutAction? {
        if chord == Self.homeAlternative { return .home }
        return bindings.first { $0.value == chord }?.key
    }

    /// A rejected recording or per-action reset leaves every shortcut unchanged.
    public mutating func assign(_ chord: KeyChord?, to action: ShortcutAction) -> String? {
        if let chord {
            if chord == Self.homeAlternative { return "⌘↩ is always available for Home / Resume." }
            guard chord.modifiers.contains(.command),
                chord.modifiers.isSubset(of: [.command, .control, .option, .shift]),
                chord.isPrintable, chord.key == chord.key.lowercased()
            else { return "Hold ⌘ and press a letter, number or punctuation key." }
            if let other = self.action(for: chord), other != action {
                return "\(chord.display) is already used for \(other.title)."
            }
            if let name = Self.reserved[chord] { return "\(chord.display) is reserved for \(name)." }
        }
        bindings[action] = chord
        return nil
    }

    // Fixed menu commands and common text editing shortcuts must reach their original responders.
    private static let reserved: [KeyChord: String] = [
        KeyChord("o"): "Add Game", KeyChord("r"): "Refresh", KeyChord("l"): "Developer Log",
        KeyChord("y"): "Play Stats", KeyChord("s", modifiers: [.command, .shift]): "Take Screenshot",
        KeyChord("g", modifiers: [.command, .shift]): "Gallery",
        KeyChord("w", modifiers: [.command, .shift]): "Close Game",
        KeyChord("?"): "Help", KeyChord("/", modifiers: [.command, .shift]): "Help",
        KeyChord("q"): "Quit TeleOS", KeyChord("m"): "Minimize", KeyChord("w"): "Close Window",
        KeyChord("h", modifiers: [.command, .option]): "Hide Others",
        KeyChord("`"): "Switch Windows", KeyChord("`", modifiers: [.command, .shift]): "Switch Windows",
        KeyChord("."): "Cancel", KeyChord("a"): "Select All", KeyChord("c"): "Copy",
        KeyChord("x"): "Cut", KeyChord("v"): "Paste", KeyChord("z"): "Undo",
        KeyChord("z", modifiers: [.command, .shift]): "Redo",
        KeyChord("v", modifiers: [.command, .option, .shift]): "Paste and Match Style",
        KeyChord("i"): "Italic", KeyChord("u"): "Underline",
    ]

    // Only save changes. An explicit null clears a shortcut, while an absent
    // entry follows the default, including for actions added in a later version.
    public func save(to defaults: UserDefaults) {
        let changed = ShortcutAction.allCases.filter { self[$0] != $0.defaultShortcut }
        let overrides = Dictionary(uniqueKeysWithValues: changed.map { ($0.rawValue, self[$0]) })
        if overrides.isEmpty {
            defaults.removeObject(forKey: Self.preference)
        } else if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: Self.preference)
        }
    }

    public init(defaults: UserDefaults) {
        guard let data = defaults.data(forKey: Self.preference),
            let overrides = try? JSONDecoder().decode([String: KeyChord?].self, from: data)
        else { return }
        // Free all changed defaults first so swaps are independent of dictionary order.
        // Validate the complete set before accepting any of it.
        var candidate = KeyboardShortcuts()
        for action in ShortcutAction.allCases where overrides.keys.contains(action.rawValue) {
            candidate.bindings[action] = nil
        }
        for (name, chord) in overrides {
            guard let action = ShortcutAction(rawValue: name), candidate.assign(chord, to: action) == nil else {
                return
            }
        }
        self = candidate
    }
}
