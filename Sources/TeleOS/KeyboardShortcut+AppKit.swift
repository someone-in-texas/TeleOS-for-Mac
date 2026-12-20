import AppKit
import CartridgeKit

extension KeyChord {
    init?(event: NSEvent) {
        guard event.type == .keyDown, event.modifierFlags.contains(.command),
            let raw = event.charactersIgnoringModifiers, !raw.isEmpty
        else { return nil }
        var modifiers: Modifiers = .command
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }

        // charactersIgnoringModifiers still applies Shift. Translate the base key
        // using the current Command layout, preserving explicitly remapped events
        // whose characters differ from the hardware key's normal output.
        let shifted = event.characters(byApplyingModifiers: event.modifierFlags.intersection(.shift))
        let key = shifted?.lowercased() == raw.lowercased() ? event.characters(byApplyingModifiers: .command) : nil
        self.init(key ?? raw, modifiers: modifiers)
        guard isPrintable || self.key == "\r" else { return nil }
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}
