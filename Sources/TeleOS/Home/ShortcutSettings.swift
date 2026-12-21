import AppKit
import CartridgeKit
import SwiftUI

extension ShortcutAction {
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .hide: return "eye.slash"
        case .controllers: return "gamecontroller.fill"
        case .shops: return HomeTool.shops.icon
        case .settings: return "gearshape.fill"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

@MainActor
extension Console {
    var shortcutChoices: [Choice] {
        var rows = ShortcutAction.allCases.map { action in
            Choice(action.icon, action.title, id: action.rawValue) {
                if self.recording == action {
                    self.cancelRecording()
                } else {
                    self.resetPointer()
                    self.row = ShortcutAction.allCases.firstIndex(of: action) ?? 0
                    self.shortcutError = nil
                    self.recording = action
                }
            }
        }
        let isDefault = shortcuts == KeyboardShortcuts()
        rows.append(
            Choice(
                "arrow.counterclockwise", "Restore All Defaults", value: isDefault ? "Defaults in use" : nil,
                id: "restoreShortcuts", enabled: !isDefault
            ) {
                self.cancelRecording()
                self.shortcuts = KeyboardShortcuts()
                self.row = 0
            })
        return rows
    }

    func cancelRecording() {
        if recording != nil { recording = nil }
        if shortcutError != nil { shortcutError = nil }
    }

    func showShortcutError(_ message: String) {
        shortcutError = message
        if let view = host?.homeView {
            NSAccessibility.post(
                element: view, notification: .announcementRequested,
                userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    func setShortcut(_ shortcut: KeyChord?, for action: ShortcutAction) {
        guard case .keyboardMouse = panel else { return }
        var updated = shortcuts
        if let conflict = updated.assign(shortcut, to: action) {
            recording = action
            showShortcutError(conflict)
        } else {
            shortcuts = updated
            cancelRecording()
        }
        row = ShortcutAction.allCases.firstIndex(of: action) ?? 0
    }

    /// Consume the proposed combination before it can invoke a menu command.
    func recordShortcut(_ event: NSEvent) {
        guard let action = recording else { return }
        if event.keyCode == 53 {
            cancelRecording()
        } else if event.keyCode == 51
            && event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
        {
            setShortcut(nil, for: action)
        } else if let chord = KeyChord(event: event) {
            setShortcut(chord, for: action)
        } else {
            showShortcutError("Hold ⌘ and press a letter, number or punctuation key.")
        }
    }

    func shortcutHint(_ action: ShortcutAction) -> String {
        guard let key = shortcuts[action] else { return action.title }
        return "\(action.title)  ·  \(key.display)"
    }
}

struct ShortcutControls: View {
    @ObservedObject var console: Console
    let action: ShortcutAction
    let edit: () -> Void
    let l: Layout

    var body: some View {
        let shortcut = console.shortcuts[action]
        let recording = console.recording == action
        let label = recording ? "Cancel" : shortcut?.display ?? "None"
        HStack(spacing: 13 * l.s) {
            Button {
                console.setShortcut(nil, for: action)
            } label: {
                Image(systemName: "delete.left")
                    .frame(width: 32 * l.s, height: 40 * l.s).contentShape(Rectangle())
            }
            .help("Clear shortcut").accessibilityLabel("Clear \(action.title) shortcut")
            .disabled(shortcut == nil)
            Button {
                console.setShortcut(action.defaultShortcut, for: action)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: 32 * l.s, height: 40 * l.s).contentShape(Rectangle())
            }
            .help("Restore \(action.defaultShortcut.display)")
            .accessibilityLabel("Restore \(action.title) to \(action.defaultShortcut.display)")
            .disabled(shortcut == action.defaultShortcut)
            Button(action: edit) {
                Text(label)
                    .font(l.font(19, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 110 * l.s, height: 36 * l.s)
                    .background(
                        recording ? Color.ice : .white.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 9 * l.s, style: .continuous)
                    )
                    .foregroundStyle(recording ? Color.night : .white)
            }
            .help(recording ? "Cancel recording" : "Change shortcut")
            .accessibilityLabel(recording ? "Cancel recording" : "Change \(action.title) shortcut")
            .accessibilityValue(label)
        }
        .buttonStyle(.plain).font(l.font(19)).foregroundStyle(Color.mist)
    }
}
