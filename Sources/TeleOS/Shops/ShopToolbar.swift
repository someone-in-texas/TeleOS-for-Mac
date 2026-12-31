import CartridgeKit
import SwiftUI

enum ShopTool {
    case music, wish, refresh, back
}

@MainActor
extension ShopStore {
    var tools: [ShopTool] {
        guard page == .browse || page == .detail else { return [] }
        var result: [ShopTool] = []
        if catalog?.theme?.music != nil { result.append(.music) }
        if selected != nil { result.append(.wish) }
        if page == .browse, let current, !current.sample { result.append(.refresh) }
        return result + [.back]
    }

    var focusedTool: ShopTool? {
        guard let tool, tools.contains(tool) else { return nil }
        return tool
    }

    var canReachTools: Bool {
        if page == .browse { return rowIndex == 0 }
        guard page == .detail else { return false }
        guard let focusedAction else { return true }
        return actions.prefix((focusedAction / 2) * 2).allSatisfy { restriction($0.action) != nil }
    }

    var refreshLabel: String {
        if refreshing.contains(source) { return "Cancel refresh" }
        return current?.error == nil ? "Refresh" : "Retry"
    }

    var toolLabel: String? {
        switch focusedTool {
        case .music: return music == nil ? "Play music" : "Mute music"
        case .wish: return selected.map { saved($0) ? "Remove from wishlist" : "Add to wishlist" }
        case .refresh: return refreshLabel
        case .back: return page == .browse ? "Switch shop" : "Back"
        case nil: return nil
        }
    }

    /// The shelf and listing each keep their own cursor. Moving to the toolbar
    /// never selects a different game or activates the button underneath.
    func handleTool(_ input: ConsoleAction, pad: Bool) -> Bool {
        guard page == .browse || page == .detail else { return false }
        if input == .up && tool == nil && canReachTools {
            let available = tools
            tool = available.contains(.wish) ? .wish : available.first
            console?.resetPointer()
            return true
        }
        guard let tool else { return false }
        let available = tools
        guard let index = available.firstIndex(of: tool) else {
            self.tool = nil
            return true
        }
        switch input {
        case .left, .right:
            let next = index + (input == .left ? -1 : 1)
            if available.indices.contains(next) { self.tool = available[next] }
        case .down, .back:
            self.tool = nil
            console?.hub.releaseInputs()
        case .select:
            switch tool {
            case .music: toggleMusic()
            case .wish: toggleWish()
            case .refresh: perform(.refresh, pad: pad)
            case .back: back()
            }
        case .next, .previous:
            self.tool = nil
            return false
        case .details, .close: return false
        default: break
        }
        return true
    }
}

extension ShopScreen {
    func toolbarButton<Content: View>(_ tool: ShopTool, @ViewBuilder content: () -> Content) -> some View {
        let active = store.focusedTool == tool
        return content()
            .overlay { if active { focusBorder(true, radius: 24) } }
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder var toolbarHints: some View {
        hint("←→", "Shop options", .right)
        hint("↓", store.page == .browse ? "Shelves" : "Listing", .down)
        hint(pad ? "B" : "Esc", "Back", .back)
        hint(pad ? "A" : "↵", store.toolLabel ?? "Select", .select)
    }
}
