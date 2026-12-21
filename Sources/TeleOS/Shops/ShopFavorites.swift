import CartridgeKit
import SwiftUI

struct Wish: Identifiable {
    let item: ShopWishlist.Item
    var shop: Storefront?
    var listing: ShopEntry?
    var id: String { item.id }
}

@MainActor
extension ShopStore {
    func saved(_ entry: ShopEntry) -> Bool {
        guard let sub = current?.subscription else { return false }
        return wishlist.contains(entry, in: sub)
    }

    func toggleWish() {
        guard active, page == .browse || page == .detail, let entry = selected,
            let shop = current?.subscription, console?.software.reviewing == false
        else { return }
        do {
            var next = wishlist
            try next.toggle(entry, in: shop, title: title(entry))
            let adding = !saved(entry)
            if saveWishes(next) { tell(adding ? "Added to wishlist" : "Removed from wishlist") }
        } catch {
            tell(error.localizedDescription)
        }
    }

    private func saveWishes(_ next: ShopWishlist) -> Bool {
        guard let bytes = try? JSONEncoder().encode(next) else { return false }
        defaults.set(bytes, forKey: wishlistKey)
        guard defaults.data(forKey: wishlistKey) == bytes else {
            tell("Couldn’t save your wishlist on this Mac.")
            return false
        }
        wishlist = next
        return true
    }

    /// Find a match in already loaded catalogs only. Opening the wishlist
    /// must never send a list of favorites to a server.
    var wishes: [Wish] {
        var matches = [String: (Storefront, ShopEntry)]()
        for shop in shops {
            guard let sub = shop.subscription else { continue }
            for (key, item) in wishlist.matches(in: sub) {
                if matches[key] == nil || wishlist.items.first(where: { $0.id == key })?.shopKey == shop.id {
                    matches[key] = (shop, item)
                }
            }
        }
        return wishlist.items.map { Wish(item: $0, shop: matches[$0.id]?.0, listing: matches[$0.id]?.1) }
    }

    func showWishlist(_ index: Int = 0) {
        guard active, !loading, console?.software.reviewing == false else { return }
        if page == .detail || page == .browse {
            visited[source] = focus
            markVisited()
        }
        stopArt()
        returnToWishlist = nil
        preferredAction = nil
        page = .wishlist
        chooseWish(index)
        changedPage()
    }

    func chooseWish(_ index: Int) {
        guard page == .wishlist else { return }
        cursor = max(0, min(wishlist.items.count - 1, index))
        message = nil
    }

    func removeWish(_ index: Int) {
        guard page == .wishlist, wishlist.items.indices.contains(index) else { return }
        var next = wishlist
        next.remove(wishlist.items[index].id)
        if saveWishes(next) {
            chooseWish(index)
            tell("Removed from wishlist")
        }
    }

    func openWish(_ index: Int) {
        guard page == .wishlist, wishlist.items.indices.contains(index) else { return }
        let item = wishes[index]
        guard let shop = item.shop, let entry = item.listing else {
            tell("Unavailable. Reconnect the shop or remove this saved item.")
            return
        }
        source = shop.id
        defaults.set(source, forKey: lastShopKey)
        focus = visited[source] ?? ShopFocus()
        let shelves = rows
        guard let containing = shelves.first(where: { $0.entries.contains(where: { $0.id == entry.id }) }) else {
            tell("This item is no longer listed.")
            return
        }
        focus.shelf = containing.id
        focus.item = entry.id
        focus.choices[containing.id] = entry.id
        returnToWishlist = index
        page = .detail
        preferredAction = nil
        photo = 0
        changedPage()
        loadVisible()
    }
}

extension ShopScreen {
    var favorites: some View {
        let items = store.wishes
        let first = max(0, min(store.cursor - 2, items.count - 5))
        return VStack(alignment: .leading, spacing: 16) {
            if items.isEmpty {
                VStack(spacing: 21) {
                    Image(systemName: "heart").font(type(68, .medium)).foregroundStyle(accent)
                    Text("Save something for later").font(type(40, .bold))
                    Text("Use \(pad ? "X" : "I") or the heart on a listing to keep it here.")
                        .font(type(24)).foregroundStyle(muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 16) {
                    Text("Saved on this Mac").font(type(28, .bold))
                    Spacer()
                    Text("\(store.cursor + 1) / \(items.count)").monospacedDigit().foregroundStyle(muted)
                    if items.count > 5 {
                        icon("chevron.up", "Previous item") { store.chooseWish(store.cursor - 1) }
                        icon("chevron.down", "Next item") { store.chooseWish(store.cursor + 1) }
                    }
                }.frame(height: 45)
                ForEach(Array(items.enumerated().dropFirst(first).prefix(5)), id: \.element.id) { index, item in
                    wishRow(item, index: index)
                }
            }
        }.frame(width: panelWidth, height: 561, alignment: .topLeading).position(x: 720, y: 407)
    }

    func wishRow(_ saved: Wish, index: Int) -> some View {
        let active = index == store.cursor
        let item = saved.listing
        let title = item.map { store.title($0) } ?? saved.item.title
        let cover = item.flatMap { store.previews[store.key($0, in: saved.shop?.id)]?.cover ?? $0.package?.icon }
        return HStack(spacing: 20) {
            Button {
                store.openWish(index)
            } label: {
                HStack(spacing: 23) {
                    badge(cover, size: 65, symbol: saved.item.kind == .game ? "sparkles.tv" : "gamecontroller")
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(verbatim: title).font(type(25, .bold)).lineLimit(2).minimumScaleFactor(0.75)
                        .frame(width: panelWidth * 0.35, alignment: .leading)
                    if let shop = saved.shop, let item {
                        Text(verbatim: shop.name).foregroundStyle(muted).lineLimit(2).minimumScaleFactor(0.8)
                        Spacer(minLength: 2)
                        if store.installed(item) {
                            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                        } else {
                            Text(item.kind.label).foregroundStyle(muted)
                        }
                        Image(systemName: "chevron.right")
                    } else {
                        Label("Unavailable", systemImage: "questionmark.folder").foregroundStyle(Color.amber)
                        Spacer()
                        Text("Check the original shop").foregroundStyle(muted)
                    }
                }.padding(.horizontal, 23).frame(maxWidth: .infinity, minHeight: 84)
                    .background(paper.opacity(active ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(focusBorder(active, radius: 18))
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                .onHover { over in if over && console.pointerNavigation { store.chooseWish(index) } }
            icon("heart.fill", "Remove \(title) from wishlist") { store.removeWish(index) }
                .foregroundStyle(accent)
        }
    }
}
