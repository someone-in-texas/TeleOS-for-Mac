import CartridgeKit
import SwiftUI

extension ShopScreen {
    var selector: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.loading {
                ProgressView("Opening your shops…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let shop = source {
                HStack(spacing: 14) {
                    badge(shop.catalog?.theme?.logo, size: 60)
                    if shop.official {
                        officialBadge
                        Text("Free to play").font(type(22, .semibold)).foregroundStyle(muted)
                    } else {
                        Text(verbatim: shop.catalog?.publisher ?? shop.source)
                            .font(type(24, .semibold)).foregroundStyle(muted).lineLimit(1)
                    }
                }.frame(maxWidth: 730, alignment: .leading)
                Text(verbatim: shop.name).font(type(66, .bold)).tracking(-1.7)
                    .lineLimit(2).minimumScaleFactor(0.58)
                    .frame(width: 830, height: 97, alignment: .leading)
                Text(verbatim: shop.catalog?.summary ?? shop.error ?? "Refresh to check this source.")
                    .font(type(25)).lineSpacing(4).lineLimit(3).minimumScaleFactor(0.83)
                    .frame(width: 760, height: 99, alignment: .topLeading)
                HStack(spacing: 18) {
                    pill(
                        shop.catalog == nil ? "Try again" : "Enter shop", symbol: "arrow.right",
                        filled: store.focusedSelectorAction == nil
                    ) {
                        store.browse(shop.id)
                    }
                    .onHover { over in if over && console.pointerNavigation { store.selectorFocus = nil } }
                    if let count = shop.catalog?.entries.count {
                        Text(count == 1 ? "1 listing" : "\(count) listings").font(type(21)).foregroundStyle(muted)
                    }
                    if store.unread(shop) {
                        Label(
                            shop.subscription?.hasArrivals == true ? "New arrivals" : "Unread",
                            systemImage: "sparkles"
                        )
                        .font(type(20, .bold)).foregroundStyle(accent)
                    }
                    Spacer(minLength: 8)
                    notificationControls(shop)
                }
                Spacer()
                HStack {
                    Text("My shops").font(type(28, .bold))
                    Spacer()
                    if store.shops.count > 3 {
                        Text("\(min(store.cursor + 1, store.shops.count)) / \(store.shops.count)").font(
                            type(20, .bold)
                        ).monospacedDigit()
                        icon("chevron.left", "Previous shop") { store.handle(.previous, fromController: false) }
                        icon("chevron.right", "Next shop") { store.handle(.next, fromController: false) }
                    }
                }.padding(.bottom, 23)
                let start = max(0, min(store.cursor - 1, store.shops.count - 3))
                HStack(spacing: 28) {
                    ForEach(Array(store.shops.indices.dropFirst(start).prefix(3)), id: \.self) { index in
                        shopCard(store.shops[index], index)
                    }
                }
            } else {
                VStack(spacing: 24) {
                    Image(systemName: "storefront").font(type(60)).foregroundStyle(accent)
                    Text("No shops yet").font(type(41, .bold))
                    Text("Add a GitHub shop or a local folder in a normal window.").foregroundStyle(muted)
                    pill("Manage Shops", symbol: "slider.horizontal.3", filled: store.focusedSelectorAction == nil)
                    {
                        store.perform(.manage, pad: false)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(width: panelWidth, height: 545, alignment: .topLeading).position(x: 720, y: 410)
    }

    @ViewBuilder private func notificationControls(_ shop: Storefront) -> some View {
        let enabled = store.notificationsEnabled
        let unread = store.unread(shop)
        pill(
            "Get notified about updates", symbol: enabled ? "bell.fill" : "bell.slash",
            filled: store.focusedSelectorAction == .notifications, state: enabled, width: 384
        ) { store.toggleNotifications() }
        .accessibilityLabel("Get notified about updates")
        .accessibilityValue(enabled ? "On" : "Off")
        .accessibilityHint("Show new arrivals from this shop on Home.")
        .accessibilityAddTraits(store.focusedSelectorAction == .notifications ? .isSelected : [])
        .onHover { over in if over && console.pointerNavigation { store.selectorFocus = .notifications } }

        pill(
            unread ? "Mark as read" : "Mark as unread", symbol: unread ? "envelope.open" : "envelope.badge",
            filled: store.focusedSelectorAction == .unread, width: 228
        ) { store.toggleUnread() }
        .accessibilityAddTraits(store.focusedSelectorAction == .unread ? .isSelected : [])
        .onHover { over in if over && console.pointerNavigation { store.selectorFocus = .unread } }
    }

    func shopCard(_ shop: Storefront, _ index: Int) -> some View {
        let active = store.focusedSelectorAction == nil && index == store.cursor
        let width = (panelWidth - 56) / 3
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button {
            store.browse(shop.id)
        } label: {
            HStack(spacing: 18) {
                badge(shop.catalog?.theme?.logo, size: 72)
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: shop.name).font(type(25, .bold)).lineLimit(2).minimumScaleFactor(0.72)
                    HStack(spacing: 8) {
                        if shop.official {
                            Label("Official", systemImage: "checkmark.seal.fill")
                                .font(type(18, .bold)).foregroundStyle(accent)
                        } else {
                            Text(verbatim: shop.source).font(type(17, .semibold)).foregroundStyle(muted).lineLimit(
                                1)
                        }
                        Spacer(minLength: 0)
                        if store.unread(shop) {
                            Image(systemName: "sparkles").font(type(19, .bold)).foregroundStyle(accent)
                                .accessibilityLabel("Unread")
                        }
                    }
                }
            }
            .padding(.horizontal, 23).frame(width: width, height: 142)
            .background {
                ZStack {
                    ink
                    if let art = shop.catalog?.theme?.background {
                        bitmap(art, width: width, height: 142, fit: false).opacity(active ? 0.40 : 0.24)
                    }
                    LinearGradient(
                        colors: [ink.opacity(0.25), ink.opacity(0.75)], startPoint: .leading, endPoint: .trailing)
                }
            }
            .clipShape(shape).overlay(focusBorder(active))
        }
        .buttonStyle(.plain)
        .onHover { over in if over && console.pointerNavigation { store.choose(index) } }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder var browse: some View {
        if let item = store.selected, let shelf = store.row {
            VStack(alignment: .leading, spacing: 0) {
                featured(item)
                    .frame(width: 790, height: 223, alignment: .topLeading)
                let rows = store.rows
                HStack(spacing: 15) {
                    Text(verbatim: shelf.title).font(type(30, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    if shelf.entries.count > 1 {
                        Text("\(store.itemIndex + 1) / \(shelf.entries.count)").font(type(18, .bold))
                            .foregroundStyle(muted).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    if shelf.entries.count > 5 {
                        icon("chevron.left", "Previous listing") { store.handle(.left, fromController: false) }
                        icon("chevron.right", "Next listing") { store.handle(.right, fromController: false) }
                    }
                    if rows.count > 1 {
                        Menu {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                Button {
                                    store.chooseRow(index)
                                } label: {
                                    if shelf.id == row.id {
                                        Label(row.title, systemImage: "checkmark")
                                    } else {
                                        Text(verbatim: row.title)
                                    }
                                }
                            }
                        } label: {
                            Text("Collection \(store.rowIndex + 1) of \(rows.count)").font(type(20, .bold))
                                .monospacedDigit()
                        }.menuStyle(.borderlessButton).fixedSize().controlSize(.large)
                            .padding(.horizontal, 19).frame(height: 44)
                            .background(ink.opacity(0.80), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.27)))
                        icon("chevron.up", "Previous collection") { store.handle(.up, fromController: false) }
                            .disabled(store.rowIndex == 0).opacity(store.rowIndex == 0 ? 0.52 : 1)
                        icon("chevron.down", "Next collection") { store.handle(.down, fromController: false) }
                            .disabled(store.rowIndex + 1 == rows.count).opacity(
                                store.rowIndex + 1 == rows.count ? 0.52 : 1)
                    }
                }.frame(height: 55)
                HStack(alignment: .top, spacing: 28) {
                    let cards = Array(shelf.entries.dropFirst(store.cardStart).prefix(5))
                    ForEach(cards) { item in
                        listingCard(item, size: min(247, (panelWidth - 112) / 5))
                    }
                }
                .padding(.top, 20)
                .animation(reduced ? nil : .easeOut(duration: 0.16), value: store.focus.item)
                Spacer(minLength: 0)
            }
            .frame(width: panelWidth, height: 605, alignment: .topLeading).position(x: 720, y: 419)
        } else {
            VStack(spacing: 24) {
                if store.refreshing.contains(store.source) {
                    ProgressView().controlSize(.large)
                } else {
                    Image(systemName: "tray").font(type(52)).foregroundStyle(accent)
                }
                Text(source?.catalog == nil ? "Catalog unavailable" : "Nothing on the shelves yet").font(
                    type(42, .bold))
                Text(source?.error ?? "Check back for new arrivals or try another shop.").foregroundStyle(muted)
                HStack(spacing: 20) {
                    pill("Refresh", symbol: "arrow.clockwise", filled: store.focusedTool == nil) {
                        store.perform(.refresh, pad: false)
                    }
                    pill("Switch shop", symbol: "storefront") { store.selector() }
                }
            }
        }
    }

    func featured(_ item: ShopEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 13) {
                let facts = store.facts(item)
                Text(verbatim: facts.isEmpty ? item.kind.label : facts).lineLimit(1)
                if let state = store.status(item) {
                    Label(state, systemImage: statusSymbol(item))
                        .foregroundStyle(statusColor(item)).lineLimit(1).layoutPriority(1)
                }
                if store.working.contains(store.key(item)) { ProgressView().controlSize(.small) }
            }
            .font(type(20, .bold)).foregroundStyle(accent).minimumScaleFactor(0.75)
            Text(verbatim: store.title(item)).font(type(56, .bold)).tracking(-1)
                .lineLimit(1).minimumScaleFactor(0.6)
            ShopExcerpt(text: store.caption(item), size: 24, width: 790, lines: 3)
                .foregroundStyle(paper.opacity(0.94))
        }.shadow(color: .black.opacity(0.40), radius: 8, y: 3)
    }

    @ViewBuilder func cover(_ item: ShopEntry, size: CGFloat) -> some View {
        if let data = store.art(item) {
            bitmap(data, width: size, height: size, fit: true)
        } else {
            VStack(spacing: 15) {
                Image(
                    systemName: item.kind == .controller ? "gamecontroller.fill" : "sparkles.rectangle.stack.fill"
                )
                .font(type(size * 0.22, .semibold)).foregroundStyle(accent)
                Text(verbatim: store.title(item)).font(type(size * 0.113, .bold)).lineLimit(3)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.72)
            }
            .padding(18).frame(width: size, height: size)
            .background(LinearGradient(colors: [accent.opacity(0.26), ink], startPoint: .top, endPoint: .bottom))
        }
    }

    func statusSymbol(_ item: ShopEntry) -> String {
        if store.catalog?.pendingSource(for: item) != nil { return "arrow.triangle.branch" }
        if store.requiredUpgrade(item) != nil { return "lock.fill" }
        if store.update(item) != nil { return "arrow.down.circle.fill" }
        if let id = item.packageID, item.kind == .game, console.session?.game.id == id {
            return "pause.circle.fill"
        }
        if store.installed(item) { return "checkmark.circle.fill" }
        if item.access != nil { return "safari" }
        if item.package == nil, store.errors[store.key(item)] != nil { return "exclamationmark.triangle.fill" }
        return "sparkles"
    }

    func statusColor(_ item: ShopEntry) -> Color {
        store.update(item) != nil || store.requiredUpgrade(item) != nil ? .amber : accent
    }

    func listingCard(_ item: ShopEntry, size: CGFloat) -> some View {
        let active = store.focusedTool == nil && item.id == store.focus.item
        let state = store.status(item)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button {
            store.showItem(item.id)
        } label: {
            VStack(alignment: .leading, spacing: 13) {
                cover(item, size: size)
                    .frame(width: size, height: size).background(ink)
                    .clipShape(shape)
                    .overlay(focusBorder(active, radius: 22))
                    .shadow(color: .black.opacity(0.32), radius: 13, y: 5)
                HStack(spacing: 8) {
                    if store.saved(item) {
                        Image(systemName: "heart.fill").font(type(17, .bold)).foregroundStyle(accent)
                            .accessibilityLabel("In wishlist")
                    }
                    if state != nil {
                        Image(systemName: statusSymbol(item)).font(type(19, .bold)).foregroundStyle(
                            statusColor(item)
                        )
                        .accessibilityHidden(true)
                    }
                    Text(verbatim: store.title(item)).font(type(22, .bold))
                        .foregroundStyle(active ? accent : paper).lineLimit(1).minimumScaleFactor(0.78)
                }
            }
            .frame(width: size, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { over in if over && console.pointerNavigation { store.chooseItem(item.id) } }
        .accessibilityLabel(store.title(item) + (state.map { ", " + $0 } ?? ""))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
