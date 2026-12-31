import CartridgeKit
import Foundation

/// Short, low-amplitude pulses. A list ticks on the higher band, while
/// passing a cover, opening a panel and backing out have a softer low end.
enum MenuHaptic: CaseIterable {
    case tick, cover, select, back

    func effect(for model: SwitchPad?) -> RumbleEffect {
        let ms: Double
        let low: Double
        let high: Double
        switch self {
        case .tick: (ms, low, high) = (13, 0, 0.055)
        case .cover: (ms, low, high) = (18, 0.045, 0.035)
        case .select: (ms, low, high) = (24, 0.08, 0.045)
        case .back: (ms, low, high) = (21, 0.055, 0)
        }
        // The Pro Controller's two resonant bands are especially noticeable
        // in quick succession. Keep the same textures at a lighter touch.
        let pro = model == .proController
        let gain = pro ? 0.4 : 1.0
        return RumbleEffect(
            duration: pro ? (ms * 0.75).rounded() : ms,
            strongMagnitude: low * gain, weakMagnitude: high * gain)!
    }
}

@MainActor
extension Console {
    /// Compare only the visible selection. Holding a direction at a boundary
    /// should be silent, including when menu sounds are switched off.
    private enum Position: Equatable {
        case home(Int, HomeTool?)
        case panel(Int, LibraryOrder, Int)
        case settings(SettingsCategory, Bool, Int, Int)
        case shop(Int, ShopSelectorAction?, ShopTool?, String, String, ShopAction?, Int, Int)
        case photos(Int, PhotoEffect)
        case stats(Date, PlayPeriod, PlayStats.Focus)
    }

    private var menuPosition: Position {
        switch panel {
        case nil: return .home(card, tool)
        case .shops:
            return .shop(
                shops.cursor, shops.selectorFocus, shops.focusedTool, shops.focus.shelf, shops.focus.item,
                shops.preferredAction, shops.photo, shops.textPage)
        case .settings: return .settings(settingsCategory, settingsRail, row, music)
        case .gallery: return .photos(gallery.cursor, gallery.effect)
        case .stats: return .stats(stats.day, stats.period, stats.focus)
        default: return .panel(row, libraryOrder, music)
        }
    }

    /// Route after navigation so a panel's input reset doesn't stop its own
    /// pulse. Keyboard, pointer and game input never enter this path.
    func menuFeedback(for action: ConsoleAction, player: Int) -> (() -> Void)? {
        guard atHome, !changingMode, recording == nil, hub.players.indices.contains(player),
            hub.players[player]?.canRumble == true, let connection = hub.connection(for: player)
        else { return nil }
        let before = menuPosition
        return {
            guard self.menuHaptics, self.atHome, !self.changingMode else { return }
            let cue: MenuHaptic
            switch action {
            case .left, .right, .up, .down, .previous, .next:
                guard before != self.menuPosition else { return }
                let cover =
                    self.panel == nil && self.tool == nil
                    || self.browsingShops && self.shops.page == .browse && self.shops.focusedTool == nil
                if case .gallery = self.panel { cue = .cover } else { cue = cover ? .cover : .tick }
            case .select, .details: cue = .select
            case .back:
                guard self.panel != nil || before != self.menuPosition else { return }
                cue = .back
            default: return
            }
            self.hub.pulse(cue, player: player, connection: connection)
        }
    }
}
