#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkShopEntry(_ host: ConsoleWindow) async throws {
        let c = host.console
        let store = c.shops
        guard c.testing, let window = host.window, c.atHome, c.panel == nil else {
            throw CartridgeError("Missing isolated Add Game window")
        }
        store.startup()
        await store.firstLoad?.value
        let original = store.shops
        let originalSource = store.source
        guard let gallery = original.first(where: \.official) else { throw CartridgeError("Missing Gallery") }
        let fixture = Resources.project.appendingPathComponent("Tests/Fixtures/Shops/RemotePin")
        let silent = try Storefront(ShopSubscription(ShopCatalog(at: fixture)))
        try require(silent.catalog?.theme?.music == nil, "Expected a selector without music")
        func picture(_ name: String) async throws {
            try await pause(0.25)
            try capture(host.homeView, "shops-" + name)
        }
        func expectSelector() throws {
            try require(
                c.browsingShops && c.panel?.captureLabel == "Discover" && store.page == .selector
                    && !c.software.reviewing && window.attachedSheet == nil,
                "Add Game did not open Discover safely")
        }
        func pressReturn() throws {
            guard
                let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36), host.routeKey(key)
            else { throw CartridgeError("Add Game ignored Return") }
        }

        c.focusCard(c.games.count - 1)
        c.focusTool(.stats)
        try await tap(15, c)
        try require(
            c.usingPad && c.tool == .shops && c.tool?.name == "Discover" && c.tool?.icon == "safari.fill"
                && NSImage(systemSymbolName: HomeTool.shops.icon, accessibilityDescription: nil) != nil,
            "Missing Discover compass on Home")
        try await picture("home-focus")
        try await tap(12, c)
        try await tap(15, c)
        try require(c.usingPad && c.tool == nil && c.card == c.games.count, "Couldn't reach Add Game by pad")
        try await picture("controller-add-game")
        store.shops = [gallery]
        store.source = gallery.id
        try await tap(1, c)
        try expectSelector()
        try await picture("controller-selector")
        func checkHeader(forward: Int, back: Int) async throws {
            let card = store.cursor
            let source = store.source
            let actions: [ShopSelectorAction] =
                store.catalog?.theme?.music == nil ? [.wishlist, .manage] : [.music, .wishlist, .manage]
            for action in actions {
                try await tap(forward, c)
                try require(store.focusedSelectorAction == action, "Couldn't reach selector action")
                if forward == 12, action == .wishlist, store.shops.count == 1, store.current?.official == true {
                    try await picture("header-focus")
                }
            }
            for action in actions.reversed() {
                try require(store.focusedSelectorAction == action, "Skipped selector action on return")
                try await tap(back, c)
            }
            try require(
                store.focusedSelectorAction == nil && store.cursor == card && store.source == source,
                "Header navigation changed the selected shop")
        }
        // Change only the in-memory fixture list. An empty selector still
        // offers Manage Shops, with source changes locked on a controller.
        for list in [[], [gallery], [silent], original + [silent]] {
            store.shops = list
            store.source = list.first?.id ?? ""
            store.selector()
            if list.isEmpty {
                try await checkHeader(forward: 12, back: 13)
                try await tap(1, c)
                try require(store.page == .manage && store.focusedAction == nil, "Empty selector enabled Add Shop")
                try await tap(1, c)
                try require(window.attachedSheet == nil && !c.software.reviewing, "Empty selector opened a picker")
                try await tap(0, c)
            } else {
                for index in list.indices {
                    if index > 0 { try await tap(15, c) }
                    try require(store.source == list[index].id, "Right skipped a shop")
                    try await checkHeader(forward: 12, back: 13)
                }
            }
            try await checkHeader(forward: 15, back: 14)
            for _ in list.indices.dropFirst() { try await tap(14, c) }
            try require(store.cursor == 0 && store.focusedSelectorAction == nil, "Left lost the first shop")
        }
        store.shops = original
        store.source = originalSource
        store.selector()
        for target in [ShopSelectorAction.wishlist, .manage] {
            for action in store.selectorActions {
                try await tap(12, c)
                if action == target { break }
            }
            try await tap(1, c)
            try require(store.page == (target == .wishlist ? .wishlist : .manage), "Wrong selector action")
            try await tap(0, c)
            try expectSelector()
        }
        try await tap(0, c)
        c.present(.library)
        c.row = c.libraryGames.count
        try await tap(1, c)
        try expectSelector()
        try await tap(0, c)

        c.focusCard(c.games.count)
        try pressReturn()
        guard case .addGame = c.panel else { throw CartridgeError("Keyboard bypassed Add Game choices") }
        try require(
            c.choices.map(\.title) == ["Discover", "Add Manually…"] && c.choices.first?.icon == "safari.fill",
            "Wrong desktop Add Game options")
        try await picture("add-game")
        try pressReturn()
        try expectSelector()
        c.handle(.back)
        c.focusCard(c.games.count)
        c.startSelected()
        guard case .addGame = c.panel else { throw CartridgeError("Missing desktop Add Game choices") }
        c.handle(.down)
        try require(c.choices[c.row].desktopOnly, "Missing manual game import")
        c.handle(.select, fromController: true)
        try require(!c.software.reviewing && window.attachedSheet == nil, "Pad inherited manual import")
        try pressReturn()
        try await shopSheet(window, "Choose Local…", .alertThirdButtonReturn)
        try await wait("manual game picker cancellation") { !c.software.reviewing }
        c.home()
        c.navigationPriority = NavigationPriority()
        print("PASS controller and desktop Add Game, manual cancellation, selector Up/Right and Down/Left")
    }
}
#endif
