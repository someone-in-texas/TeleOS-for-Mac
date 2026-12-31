import AppKit
import CartridgeKit
import SwiftUI

/// One focus model drives the controller, keyboard and pointer. Artwork can
/// change behind the screen, but the footer and all decisions stay native.
struct ShopScreen: View {
    @ObservedObject var console: Console
    @ObservedObject var store: ShopStore
    let l: Layout
    @Environment(\.accessibilityReduceMotion) var systemReduced
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.controlActiveState) var activeState
    var theme: ShopCatalog.Theme? {
        store.page == .wishlist || store.page == .manage ? nil : store.catalog?.theme
    }
    var palette: ShopPalette { ShopPalette(theme, highContrast: contrast == .increased) }
    var reduced: Bool { console.reducedMotion || systemReduced }
    var pad: Bool { console.usingPad }
    var backdrop: Bool { store.page == .selector || store.page == .browse }
    var accent: Color { palette.accent.color }
    var paper: Color { palette.text.color }
    var ink: Color { Color(red: 0.024, green: 0.063, blue: 0.14) }
    var muted: Color { Color(red: 0.77, green: 0.85, blue: 0.94) }
    var source: Storefront? { store.current }
    var space: CGFloat { min(1.16, max(1, l.w / l.s / 1440)) }
    var panelWidth: CGFloat { 1272 * space }

    @ViewBuilder var body: some View {
        if let prompt = store.controllerPrompt {
            ShopConsentScreen(prompt: prompt, l: l)
                .task(id: prompt.id) { await store.presented(prompt.id) }
        } else {
            content
        }
    }

    var content: some View {
        ZStack {
            sky
            ZStack {
                switch store.page {
                case .selector: selector
                case .wishlist: favorites
                case .browse: browse
                case .detail: detail
                case .picture: viewer
                case .manage: manager
                case .text: reader
                }
                if store.page != .picture {
                    header.frame(width: panelWidth).position(x: 720, y: 62)
                }
                footer.frame(width: panelWidth).position(x: 720, y: 752)
            }
            .font(type(22)).foregroundStyle(paper)
            .frame(width: 1440, height: 810)
            .scaleEffect(l.s)
            .frame(width: l.w, height: l.h)
        }
        .frame(width: l.w, height: l.h)
        .clipped()
        .allowsHitTesting(!console.software.reviewing)
        .disabled(console.software.reviewing)
    }

    var sky: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.24, blue: 0.32), ink],
                startPoint: .topTrailing, endPoint: .bottomLeading)
            if let art = theme?.background {
                bitmap(art, width: l.w, height: l.h, fit: false)
                if source?.official == true, source?.reviewed == GameGallery.seed, backdrop, !reduced,
                    !console.software.reviewing, contrast != .increased,
                    !console.interactive || activeState != .inactive
                {
                    GalleryLights().frame(width: l.w, height: l.h)
                }
                if source?.official != true && source?.sample != true {
                    // Curators may use pure white images. Protect text, even in the
                    // middle of the screen, without covering the entire painting.
                    LinearGradient(
                        colors: [ink.opacity(0.65), ink.opacity(0.66), ink.opacity(0.22)],
                        startPoint: .leading, endPoint: .trailing)
                }
                if contrast == .increased { ink.opacity(0.58) }
            }
            LinearGradient(
                colors: [ink.opacity(0.86), ink.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(
                stops: [
                    .init(color: ink.opacity(0.42), location: 0),
                    .init(color: ink.opacity(0.03), location: 0.23),
                    .init(color: ink.opacity(0.78), location: 0.67),
                    .init(color: ink.opacity(0.98), location: 0.99),
                ], startPoint: .top, endPoint: .bottom)
            if !backdrop { ink.opacity(0.77) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    func type(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    @ViewBuilder func bitmap(_ data: Data, width: CGFloat, height: CGFloat, fit: Bool) -> some View {
        if let image = store.image(data) {
            Image(nsImage: image).resizable().interpolation(.high)
                .aspectRatio(contentMode: fit ? .fit : .fill).frame(width: width, height: height).clipped()
        }
    }

    @ViewBuilder func badge(_ art: Data?, size: CGFloat, symbol: String = "storefront.fill") -> some View {
        if let art {
            bitmap(art, width: size, height: size, fit: true).accessibilityHidden(true)
        } else {
            Image(systemName: symbol).font(type(size * 0.68, .semibold)).foregroundStyle(accent)
                .frame(width: size, height: size).accessibilityHidden(true)
        }
    }

    func pill(
        _ title: String, symbol: String, filled: Bool = false, state: Bool? = nil, width: CGFloat? = nil,
        perform: @escaping () -> Void
    ) -> some View {
        Button(action: perform) {
            HStack(spacing: 13) {
                Label(title, systemImage: symbol).font(type(20, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                if let state {
                    Text(state ? "On" : "Off").font(type(17, .heavy))
                        .foregroundStyle(filled ? paper : (state ? ink : paper))
                        .frame(width: 54, height: 32)
                        .background(filled ? ink : (state ? accent : paper.opacity(0.18)), in: Capsule())
                }
            }
            .padding(.leading, 21).padding(.trailing, state == nil ? 21 : 8).frame(width: width, height: 48)
            .foregroundStyle(filled ? ink : paper)
            .background(filled ? accent : ink.opacity(0.76), in: Capsule())
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .circular)
                    .strokeBorder(.white.opacity(filled ? 0 : 0.33), lineWidth: 1.3))
        }.buttonStyle(.plain)
    }

    func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(type(21, .bold)).frame(width: 46, height: 46)
                .background(ink.opacity(0.78), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.32)))
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    var officialBadge: some View {
        Label("Official", systemImage: "checkmark.seal.fill")
            .font(type(19, .bold)).foregroundStyle(accent)
            .padding(.horizontal, 14).frame(height: 36)
            .background(ink.opacity(0.86), in: Capsule())
            .accessibilityLabel("Official TeleOS shop")
    }

    var header: some View {
        HStack(spacing: 15) {
            Button {
                store.selector()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: HomeTool.shops.icon).foregroundStyle(accent).font(type(28, .semibold))
                    Text(HomeTool.shops.name).font(type(29, .bold))
                }
            }.buttonStyle(.plain).accessibilityLabel(HomeTool.shops.name).accessibilityHint("View all shops")
            if store.page != .selector {
                Rectangle().fill(.white.opacity(0.27)).frame(width: 1.5, height: 26).padding(.horizontal, 4)
                if store.page == .manage {
                    Text("Manage Shops").font(type(24, .semibold))
                } else if store.page == .wishlist {
                    Label("Wishlist", systemImage: "heart.fill").font(type(24, .semibold))
                } else if let source {
                    badge(source.catalog?.theme?.logo, size: 39)
                    Text(verbatim: source.name).font(type(24, .bold)).lineLimit(1).minimumScaleFactor(0.68)
                    if source.official { officialBadge }
                }
            }
            Spacer(minLength: 12)
            if theme?.music != nil {
                let on = store.music != nil && console.music > 0
                icon(
                    on ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    on ? "Mute this shop" : "Hear this shop’s music"
                ) {
                    store.toggleMusic()
                }
                .overlay {
                    if store.focusedSelectorAction == .music || store.focusedTool == .music {
                        focusBorder(true, radius: 23)
                    }
                }
                .accessibilityAddTraits(
                    store.focusedSelectorAction == .music || store.focusedTool == .music ? .isSelected : []
                )
                .onHover { over in
                    if over && console.pointerNavigation && store.page == .selector { store.selectorFocus = .music }
                }
            }
            if store.page == .browse || store.page == .detail, let selected = store.selected {
                let saved = store.saved(selected)
                toolbarButton(.wish) {
                    icon(saved ? "heart.fill" : "heart", saved ? "Remove from wishlist" : "Add to wishlist") {
                        store.toggleWish()
                    }.foregroundStyle(saved ? accent : paper)
                }
            }
            if let source, store.page == .browse, !source.sample {
                toolbarButton(.refresh) {
                    if store.refreshing.contains(source.id) {
                        pill("Cancel refresh", symbol: "xmark") { store.perform(.refresh, pad: false) }
                    } else if source.error != nil {
                        pill("Retry", symbol: "arrow.clockwise") { store.perform(.refresh, pad: false) }
                    } else {
                        icon("arrow.clockwise", "Refresh shop") { store.perform(.refresh, pad: false) }
                    }
                }
            }
            if store.page == .selector {
                pill("Wishlist", symbol: "heart", filled: store.focusedSelectorAction == .wishlist) {
                    store.showWishlist()
                }
                .accessibilityAddTraits(store.focusedSelectorAction == .wishlist ? .isSelected : [])
                .onHover { over in if over && console.pointerNavigation { store.selectorFocus = .wishlist } }
                pill("Manage Shops", symbol: "slider.horizontal.3", filled: store.focusedSelectorAction == .manage)
                {
                    store.perform(.manage, pad: false)
                }
                .accessibilityAddTraits(store.focusedSelectorAction == .manage ? .isSelected : [])
                .onHover { over in if over && console.pointerNavigation { store.selectorFocus = .manage } }
            } else {
                toolbarButton(.back) {
                    pill(store.page == .browse ? "Switch shop" : "Back", symbol: "chevron.left") { store.back() }
                }
            }
        }
    }

    func hint(_ key: String, _ title: String, _ input: ConsoleAction) -> some View {
        Button {
            store.handle(input, fromController: false)
        } label: {
            HStack(spacing: 9) {
                Text(key).font(
                    key == "I" ? .system(size: 18, weight: .bold, design: .monospaced) : type(17, .heavy)
                )
                .foregroundStyle(ink)
                .padding(.horizontal, 8).frame(minWidth: pad ? 29 : 36, minHeight: 29)
                .background(paper, in: RoundedRectangle(cornerRadius: pad ? 15 : 7))
                Text(title).font(type(19, .semibold))
            }.frame(minHeight: 42)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    var footer: some View {
        VStack(spacing: 14) {
            Rectangle().fill(.white.opacity(0.22)).frame(height: 1.5)
            HStack(spacing: store.page == .browse ? 20 : 28) {
                if let message = store.message {
                    Text(verbatim: message).lineLimit(2).foregroundStyle(accent)
                        .font(type(20, .bold)).layoutPriority(1)
                } else if let source, store.page == .browse || store.page == .manage {
                    if let version = source.catalog?.version, store.page == .browse {
                        Text("v" + version).monospacedDigit().foregroundStyle(paper).layoutPriority(1)
                    }
                    if store.refreshing.contains(source.id) {
                        Text("Checking for updates…")
                    } else if let error = source.error {
                        let reason = source.catalog == nil ? error : "Showing saved catalog"
                        Label(
                            reason, systemImage: source.reviewed == nil ? "folder.badge.questionmark" : "wifi.slash"
                        )
                        .foregroundStyle(Color.amber)
                    } else if let checked = source.registration.checked {
                        Text("Refreshed \(checked.formatted(.relative(presentation: .named)))")
                    } else {
                        if source.sample {
                            Text("Offline example")
                        } else if source.reviewed == GameGallery.seed {
                            Text("Included catalog")
                        } else {
                            Text("Saved catalog")
                        }
                    }
                } else if store.page == .selector {
                    if store.focusedSelectorAction == .notifications {
                        Text("Show new arrivals from this shop on Home.")
                    } else if store.focusedSelectorAction == .unread, source?.subscription?.hasArrivals == true {
                        Text("Mark this shop’s new arrivals as seen.")
                    } else if store.focusedSelectorAction == .unread, let source {
                        Text(
                            store.unread(source)
                                ? "Clear this shop’s reminder." : "Remind me on Home until I visit.")
                    } else if console.suspended {
                        Label("Game suspended", systemImage: "pause.circle")
                    } else {
                        Text("TeleOS").font(type(21, .bold))
                    }
                } else if store.page == .wishlist {
                    Text("Private · Available offline")
                } else if store.page == .detail, let item = store.selected {
                    if let error = store.errors[store.key(item)] {
                        Label(error, systemImage: "wifi.slash").foregroundStyle(Color.amber)
                    } else if store.requiredUpgrade(item) != nil {
                        Text("Installed TeleOS " + Resources.version)
                    } else if let reason = store.detailButtons.compactMap({ store.restriction($0.action) }).first {
                        Label(reason, systemImage: "lock.fill")
                    } else if store.approvedForPad {
                        Label("Approved for controller", systemImage: "gamecontroller.fill")
                    } else if store.working.contains(store.key(item)) {
                        Text("Loading previews…")
                    } else if let version = item.package?.info.version {
                        Text("Version " + version)
                    }
                }
                Spacer(minLength: 6)
                if store.focusedTool != nil {
                    toolbarHints
                } else {
                    pageHints
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8).font(type(19, .semibold)).foregroundStyle(muted)
        }
    }
    @ViewBuilder var pageHints: some View {
        if store.canReachTools { hint("↑", "Shop options", .up) }
        if store.page == .browse || store.page == .detail, let item = store.selected {
            hint(pad ? "X" : "I", "Wishlist", .details)
                .accessibilityLabel(store.saved(item) ? "Remove from wishlist" : "Add to wishlist")
        }
        if store.page == .browse {
            if let source, !source.sample {
                hint(pad ? "Y" : "⌫", store.refreshLabel, .close)
            }
            if store.rows.count > 1 { hint(store.rowIndex == 0 ? "↓" : "↑↓", "Collection", .down) }
            if store.row?.entries.count ?? 0 > 1 { hint("←→", "Listing", .right) }
        } else if store.page == .selector {
            if source != nil, !store.loading, store.focusedSelectorAction == nil {
                hint("↑", "Shop options", .up)
            }
            if store.catalog?.theme?.music != nil {
                hint(pad ? "Y" : "M", "Music", .close)
            }
            hint(pad ? "X" : "I", "Wishlist", .details)
        } else if store.page == .wishlist, !store.wishlist.items.isEmpty {
            hint("↑↓", "Item", .down)
            hint(pad ? "X" : "I", "Remove", .details)
        } else if store.page == .detail || store.page == .picture {
            if store.pictures.count > 1 { hint(pad ? "L R" : "[ ]", "Preview", .next) }
        } else if store.page == .manage {
            hint("↑↓", "Shop", .down)
        } else if store.page == .text && store.textCount > 1 {
            hint("←→", "Page", .next)
        }
        hint(pad ? "B" : "Esc", store.page == .selector ? "Home" : "Back", .back)
        if (store.page != .manage || store.focusedAction != nil)
            && (store.page != .wishlist || !store.wishlist.items.isEmpty)
        {
            hint(pad ? "A" : "↵", selectLabel, .select)
        }
    }

    var selectLabel: String {
        switch store.page {
        case .selector:
            switch store.focusedSelectorAction {
            case .notifications: return store.notificationsEnabled ? "Turn off" : "Turn on"
            case .unread: return "Select"
            case .music: return "Toggle music"
            case .wishlist: return "Open"
            case .manage: return "Manage"
            case nil: return store.shops.isEmpty ? "Manage" : "Open"
            }
        case .wishlist: return "Details"
        case .browse: return store.selected == nil ? "Refresh" : "Details"
        case .picture: return "Close preview"
        case .text: return "Done"
        case .manage, .detail: return "Select"
        }
    }

    func focusBorder(_ active: Bool, radius: CGFloat = 24) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(active ? accent : .white.opacity(0.20), lineWidth: active ? 3.5 : 1.3)
            .padding(active ? -6 : 0)
            .shadow(color: active ? accent.opacity(0.50) : .clear, radius: 11)
            .allowsHitTesting(false)
    }
}

@MainActor
extension ShopStore {
    func image(_ data: Data) -> NSImage? {
        let key = data as NSData
        if let image = images.object(forKey: key) { return image }
        guard let image = NSImage(data: data) else { return nil }
        images.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}
