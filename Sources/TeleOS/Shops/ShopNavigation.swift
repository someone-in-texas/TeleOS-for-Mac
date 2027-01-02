import AppKit
import CartridgeKit

enum ShopSelectorAction {
    case notifications, unread, music, wishlist, manage
}

@MainActor
extension Console {
    var browsingShops: Bool {
        if case .shops = panel { return true }
        return false
    }

    func openShops() {
        guard !poweringOff, !installing, !software.reviewing else { return }
        if reader != nil { closeLog() }
        if state == .playing { home() }
        guard atHome else { return }
        if browsingShops {
            shops.selector()
            return
        }
        if !inSettings { tool = .shops }
        present(.shops)
        shops.open()
        software.refresh(online: false)
    }
}

@MainActor
extension ShopStore {
    func open() {
        startup()
        warmJob?.cancel()
        warmJob = nil
        stopArt()
        selector()
    }

    func leave(preservingVisit: Bool = false) {
        returnToSettings = false
        // A compositor may still be showing the outgoing panel. Include a
        // few frames beyond the Home transition before allowing a photo.
        tool = nil
        captureAfter = ProcessInfo.processInfo.systemUptime + 0.30
        stopNetwork()
        invalidateConsent()
        if preservingVisit {
            // Settings has a bookmark. Its own manager may call selector()
            // before Back, which must not clear the original shop's reminders.
            page = .selector
        } else if [.browse, .detail, .picture, .text].contains(page) {
            visited[source] = focus
            markVisited()
        }
        message = nil
        console?.updateAudio()
    }

    func invalidateConsent() {
        serial += 1
        guard controllerPrompt != nil else { return }
        if let controllerJob {
            controllerJob.cancel()
            console?.software.installing = "Canceling installation…"
        } else {
            let sourceReview = controllerPrompt?.decision.sourceReview != nil
            controllerPrompt = nil
            endReview()
            if active { tell(sourceReview ? "Source review canceled" : "Installation canceled") }
        }
    }

    func cancelControllerConsent() {
        if controllerPrompt != nil || console?.installing == true { invalidateConsent() }
    }

    func selector() {
        returnToSettings = false
        stopArt()
        returnToWishlist = nil
        if [.browse, .detail, .picture, .text].contains(page) {
            visited[source] = focus
            markVisited()
        }
        page = .selector
        selectorFocus = nil
        cursor = shops.firstIndex { $0.id == source } ?? 0
        photo = 0
        preferredAction = nil
        changedPage()
    }

    func changedPage() {
        tool = nil
        rememberAction()
        message = nil
        console?.resetPointer()
        console?.hub.releaseInputs()
        console?.updateAudio()
    }

    func choose(_ index: Int) {
        guard shops.indices.contains(index) else { return }
        selectorFocus = nil
        if source != shops[index].id {
            source = shops[index].id
            preferredAction = nil
            rememberAction()
            console?.updateAudio()
        }
        cursor = index
    }

    var selectorActions: [ShopSelectorAction] {
        var controls: [ShopSelectorAction] = current == nil ? [] : [.notifications, .unread]
        if catalog?.theme?.music != nil { controls.append(.music) }
        return controls + [.wishlist, .manage]
    }

    var focusedSelectorAction: ShopSelectorAction? {
        guard page == .selector, let selectorFocus, selectorActions.contains(selectorFocus) else { return nil }
        return selectorFocus
    }

    /// Keep the card cursor in place while walking the buttons above it.
    /// Shoulders and the on-screen arrows always move between shops.
    private func moveSelector(_ input: ConsoleAction) {
        let controls = selectorActions
        let forward = input == .right || input == .up
        if input == .next || input == .previous {
            choose(max(0, min(shops.count - 1, cursor + (input == .next ? 1 : -1))))
        } else if let action = focusedSelectorAction, let index = controls.firstIndex(of: action) {
            let next = index + (forward ? 1 : -1)
            if next < 0 {
                selectorFocus = nil
            } else if controls.indices.contains(next) {
                selectorFocus = controls[next]
            }
        } else if input == .up || (input == .right && cursor + 1 >= shops.count) {
            selectorFocus = controls.first
        } else if input == .left || input == .right {
            choose(cursor + (forward ? 1 : -1))
        }
    }

    func browse(_ id: String) {
        guard let shop = shops.first(where: { $0.id == id }) else { return }
        source = id
        defaults.set(id, forKey: lastShopKey)
        focus = visited[id] ?? ShopFocus()
        restoreFocus()
        page = .browse
        photo = 0
        preferredAction = nil
        changedPage()
        if shop.subscription == nil && !refreshing.contains(id) {
            refresh(id, manual: true)
        } else if let console, !console.suspended,
            dueAfterUpgrade(shop, automatic: canUseNetwork && console.software.automaticShops)
        {
            // Discover may open before Home has finished reading cached covers.
            refresh(id, manual: false)
        }
        loadVisible(localOnly: refreshing.contains(id))
    }

    var cardStart: Int {
        let count = row?.entries.count ?? 0
        return max(0, min(max(count - 5, 0), itemIndex - 2))
    }

    func restoreFocus() {
        guard let shelf = row else {
            focus = ShopFocus()
            return
        }
        let preferred = focus.choices[shelf.id] ?? focus.item
        let item = shelf.entries.first { $0.id == preferred } ?? shelf.entries.first
        focus.shelf = shelf.id
        focus.item = item?.id ?? ""
    }

    func chooseRow(_ index: Int) {
        let shelves = rows
        guard shelves.indices.contains(index) else { return }
        tool = nil
        let next = shelves[index]
        if focus.shelf != next.id {
            focus.shelf = next.id
            focus.item = focus.choices[next.id] ?? next.entries.first?.id ?? ""
            restoreFocus()
            loadVisible()
        }
    }

    func chooseItem(_ id: String) {
        guard page == .browse, row?.entries.contains(where: { $0.id == id }) == true else { return }
        tool = nil
        let start = cardStart
        focus.item = id
        focus.choices[focus.shelf] = id
        if cardStart != start { loadVisible() }
    }

    func showItem(_ id: String) {
        chooseItem(id)
        guard selected?.id == id, page == .browse else { return }
        page = .detail
        preferredAction = nil
        photo = 0
        changedPage()
        loadVisible()
    }

    func cyclePhoto(_ change: Int) {
        guard !pictures.isEmpty else { return }
        photo = (photo + change + pictures.count) % pictures.count
    }

    var manageButtons: [ShopButton] {
        var result = [ShopButton("Add Shop", "plus.circle", .add), ShopButton("Local folder", "folder", .addLocal)]
        if let current, !current.sample {
            result.append(ShopButton("Refresh", "arrow.clockwise", .refresh))
            if catalog?.pendingSources.isEmpty == false {
                result.append(ShopButton("Sources", "arrow.triangle.branch", .pendingSources))
            }
            result.append(ShopButton(trusted ? "Untrust" : "Trust shop", "checkmark.shield", .trust))
            if current.reviewed != nil,
                !trusted || padEnabled || catalog?.entries.contains(where: { $0.kind == .controller }) == true
            {
                result.append(
                    ShopButton(padEnabled ? "Revoke pad" : "Pad installs", "gamecontroller", .permissions))
            }
            result.append(ShopButton("Remove", "minus.circle", .remove))
        }
        return result
    }

    var detailButtons: [ShopButton] {
        guard let item = selected else { return [] }
        var result = [ShopButton]()
        if let game {
            let active = console?.session?.game.id == game.id
            result.append(ShopButton(active ? "Resume" : "Play", "play.fill", .play))
        }
        if catalog?.pendingSource(for: item) != nil {
            result.append(ShopButton("Review New Source", "arrow.triangle.branch", .reviewSource))
        } else if installed(item) {
            if let previous = package(item), let shop = current?.reviewed,
                catalog?.installationChange(for: previous, entry: item, shop: shop) != nil
            {
                result.append(ShopButton("Change Update Source", "arrow.down.circle", .changeChannel))
            } else if update(item) != nil {
                result.append(ShopButton("Update", "arrow.down.circle", .update))
            }
        } else if item.access != nil {
            result.append(ShopButton("Developer site", "safari", .access))
        } else if item.package != nil {
            result.append(ShopButton("Install", "arrow.down.circle", .install))
        }
        if errors[key(item)] != nil || (item.package == nil && !working.contains(key(item))) {
            result.append(ShopButton("Retry", "arrow.clockwise", .retry))
        }
        result.append(ShopButton("About", "info.circle", .info))
        if !pictures.isEmpty { result.append(ShopButton("Previews", "photo.on.rectangle", .picture)) }
        if preview?.log != nil || game?.logURL != nil {
            result.append(ShopButton("Dev log", "book", .log))
        }
        if controllerReview != nil, trustedOffer(updating: false) == nil,
            console?.usingPad == false, console?.allowsDesktop == true
        {
            result.append(
                ShopButton(approvedForPad ? "Revoke approval" : "Approve for Pad", "gamecontroller", .approve))
        }
        return result
    }

    var actions: [ShopButton] { page == .manage ? manageButtons : detailButtons }

    func restriction(_ action: ShopAction) -> String? {
        guard let console else { return "Return to Home first." }
        switch action {
        case .trust:
            guard current?.sample == false, console.allowsDesktop, !console.usingPad else {
                return "Use a keyboard or mouse in a normal window."
            }
            if trusted { return nil }
            if loading || saveBlocked || current?.subscription == nil { return "Refresh this shop first." }
        case .add, .addLocal, .remove:
            if loading || saveBlocked { return "Check the subscription list first." }
        case .permissions, .approve:
            guard console.allowsDesktop, !console.usingPad else {
                return "Use a keyboard or mouse in a normal window."
            }
            if action == .permissions && padEnabled || action == .approve && approvedForPad { return nil }
            if saveBlocked || loading || current?.reviewed == nil || current?.subscription == nil {
                return "Refresh this GitHub source before changing permissions."
            }
            if action == .approve && (controllerReview == nil || !console.software.receiptsValid) {
                return "Review an available, pinned version first."
            }
        case .reviewSource, .changeChannel:
            return sourceRestriction(replacing: action == .changeChannel)
        case .install, .update, .access:
            if let selected, catalog?.pendingSource(for: selected) != nil {
                return ShopSourceError.pending.localizedDescription
            }
            if let selected, let minimum = requiredUpgrade(selected) {
                return "Requires TeleOS \(minimum) or later. Open Settings → Updates."
            }
            if let selected, case .repository = selected.source, !console.software.receiptsValid {
                return "Check the installation records in Settings → Updates."
            }
            if console.session != nil { return "Close the suspended game before installing." }
            if console.gallery.writing { return "Let screenshots finish saving first." }
        default: return nil
        }
        if refreshing.contains(source) { return "Wait for the shop to finish refreshing." }
        if (action == .install || action == .update) && console.usingPad,
            !console.changingMode, !console.poweringOff
        {
            if trustedOffer(updating: action == .update) != nil { return nil }
            if action == .install && approvedForPad { return nil }
            if padEnabled && controllerReview != nil {
                return "Approve this version with a keyboard or mouse in a normal window."
            }
        }
        if !console.allowsDesktop || console.usingPad { return "Use a keyboard or mouse in a normal window." }
        return nil
    }

    var focusedAction: Int? {
        let buttons = actions
        if let i = buttons.firstIndex(where: { $0.action == preferredAction }),
            restriction(buttons[i].action) == nil
        {
            return i
        }
        return buttons.firstIndex { restriction($0.action) == nil }
    }

    func rememberAction() {
        guard active, page == .manage || page == .detail else { return }
        let action = focusedAction.map { actions[$0].action }
        if preferredAction != action { preferredAction = action }
    }

    func moveAction(_ step: Int) {
        guard let current = focusedAction else { return }
        let buttons = actions
        if abs(step) == 2 {
            let row = current / 2 + step.signum()
            let first = row * 2 + current % 2
            for candidate in [first, first ^ 1] where buttons.indices.contains(candidate) {
                if restriction(buttons[candidate].action) == nil {
                    preferredAction = buttons[candidate].action
                    return
                }
            }
            return
        }
        var i = min(max(0, current + step), buttons.count - 1)
        while buttons.indices.contains(i) {
            if restriction(buttons[i].action) == nil {
                preferredAction = buttons[i].action
                return
            }
            i += step.signum()
        }
    }

    func read(_ heading: String, lines: [String]) {
        // Page by content so long names, requirements and URLs are reachable
        // with a remote, even without a pointer or a native scroll view.
        var wrapped = [String]()
        for line in lines {
            var remainder = line[...]
            if remainder.isEmpty { wrapped.append("") }
            while !remainder.isEmpty {
                var part = remainder.prefix(75)
                if part.count < remainder.count, let last = part.lastIndex(of: " "), last > part.startIndex {
                    part = part[..<last]
                }
                wrapped.append(String(part))
                remainder = remainder.dropFirst(part.count).drop(while: { $0 == " " })
            }
        }
        text = ShopText(heading: heading, lines: wrapped)
        textPage = 0
        page = .text
        changedPage()
    }

    func about(_ item: ShopEntry) {
        var lines = [String]()
        if let name = item.package?.developer { lines.append("By " + name) }
        if let summary = item.summary { lines.append(summary) }
        let details = facts(item)
        if !details.isEmpty { lines.append(details) }
        if let value = item.package {
            if let version = value.info.version { lines.append("Version " + version) }
            if let minimum = value.info.minimumTeleOSVersion {
                lines.append(
                    "This listing requires TeleOS \(minimum) or later. You have TeleOS \(Resources.version).")
            }
            if let needed = requiredUpgrade(item) {
                lines.append("Open Settings → Updates and update TeleOS to \(needed) or later first.")
            }
            if let controls = value.controls { lines.append(controls) }
            if let listing = value.info.shopListing {
                for line in listing.requirements { lines.append("Requires  ·  " + line) }
                for detail in listing.details { lines.append(detail.name + "  ·  " + detail.value) }
            }
            if item.kind == .game {
                lines.append(value.info.allowsHTTPS ? "Requests HTTPS access" : "Plays offline")
            }
        }
        if let access = item.access {
            lines.append(access.purpose.title + "  ·  " + (access.destination.host ?? ""))
        }
        if catalog?.pendingSource(for: item) != nil {
            lines.append("Source Change Pending. Choose Review New Source to compare both locations.")
        }
        if let id = item.packageID { lines.append("Package  ·  " + id) }
        switch item.source {
        case .repository(let source):
            lines.append(source.url)
            if let path = item.subdirectory { lines.append("Package folder  ·  " + path) }
            if let release = item.release {
                lines.append("Branch  ·  " + release.revision.branch)
                if let tag = release.tag { lines.append("Release  ·  " + tag.name) }
            }
            if let sha = item.commit ?? item.release?.revision.commit { lines.append("Commit  ·  " + sha) }
            if let installed = package(item) {
                if let shop = current?.reviewed,
                    catalog?.installationChange(for: installed, entry: item, shop: shop) != nil
                {
                    lines.append("Choose Change Update Source to review an update to the new location.")
                } else if !installed.source.matches(source) {
                    lines.append("Installed from a different source. Updates follow your copy.")
                }
                lines.append("Installed  ·  " + installed.displayVersion + "  ·  " + installed.source.slug)
                lines.append(
                    installed.pin == nil
                        ? "Updates follow your developer channel."
                        : "Updates follow your original shop’s reviewed versions.")
            } else if installed(item) {
                lines.append("Your installed copy is managed separately.")
            } else {
                lines.append(
                    item.commit != nil
                        ? "Updates follow this shop’s reviewed pins." : "Updates follow the developer’s channel.")
            }
        case .folder(let path):
            lines.append("Shop folder  ·  " + path)
            lines.append("Installs an independent local copy.")
        }
        read(title(item), lines: lines)
    }

    func back() {
        switch page {
        case .selector:
            console?.dismissPanel()
            return
        case .manage where returnToSettings:
            console?.dismissPanel()
            return
        case .manage, .browse, .wishlist: selector()
        case .detail:
            if let index = returnToWishlist {
                showWishlist(index)
                return
            }
            page = .browse
            restoreFocus()
            photo = 0
            loadVisible()
        case .picture, .text: page = .detail
        }
        changedPage()
    }

    func handle(_ input: ConsoleAction, fromController: Bool) {
        guard let console, active, console.atHome, !console.software.reviewing, !console.changingMode else {
            return
        }
        console.audio.play(input == .back ? .back : input == .select ? .select : .move)
        if handleTool(input, pad: fromController) { return }
        if input == .back {
            back()
            return
        }
        let delta = input == .left || input == .up || input == .previous ? -1 : 1
        let vertical = input == .up || input == .down
        let horizontal = input == .left || input == .right
        let shoulder = input == .previous || input == .next
        switch page {
        case .selector:
            guard !loading else { return }
            if vertical || horizontal || shoulder {
                moveSelector(input)
            } else if input == .select {
                switch focusedSelectorAction {
                case .notifications: toggleNotifications()
                case .unread: toggleUnread()
                case .music: toggleMusic()
                case .wishlist: showWishlist()
                case .manage: perform(.manage, pad: fromController)
                case nil:
                    if shops.indices.contains(cursor) {
                        browse(shops[cursor].id)
                    } else {
                        perform(.manage, pad: fromController)
                    }
                }
            } else if input == .details {
                showWishlist()
            } else if input == .close {
                toggleMusic()
            }
        case .wishlist:
            if vertical || horizontal || shoulder {
                chooseWish(cursor + delta * (shoulder ? 5 : 1))
            } else if input == .select {
                openWish(cursor)
            } else if input == .details {
                removeWish(cursor)
            }
        case .manage:
            if vertical || shoulder {
                choose(min(max(0, cursor + delta), shops.count - 1))
            } else if horizontal {
                moveAction(delta)
            } else if input == .select, let i = focusedAction {
                perform(actions[i].action, pad: fromController)
            }
        case .browse:
            if vertical || shoulder {
                chooseRow(min(max(0, rowIndex + delta), rows.count - 1))
            } else if horizontal, let shelf = row {
                let index = max(0, min(shelf.entries.count - 1, itemIndex + delta))
                if shelf.entries.indices.contains(index) { chooseItem(shelf.entries[index].id) }
            } else if input == .select {
                if let item = selected { showItem(item.id) } else { refresh(source, manual: true) }
            } else if input == .close, current?.sample != true {
                perform(.refresh, pad: fromController)
            } else if input == .details {
                toggleWish()
            }
        case .detail:
            if shoulder {
                cyclePhoto(delta)
            } else if input == .details {
                toggleWish()
            } else if input == .close {
                toggleMusic()
            } else if horizontal || vertical {
                moveAction((vertical ? 2 : 1) * delta)
            } else if input == .select, let i = focusedAction {
                perform(actions[i].action, pad: fromController)
            }
        case .picture:
            if input == .select { back() } else if horizontal || shoulder || vertical { cyclePhoto(delta) }
        case .text:
            if input == .select {
                back()
            } else if horizontal || shoulder || vertical {
                textPage = max(0, min(textPage + delta, textCount - 1))
            }
        }
    }

    var textCount: Int { max(1, ((text?.lines.count ?? 0) + 10) / 11) }

    func perform(_ action: ShopAction, pad: Bool) {
        guard let console, active, console.atHome, !console.software.reviewing, !console.changingMode else {
            return
        }
        switch action {
        case .browse(let id): browse(id)
        case .switchShop: selector()
        case .manage:
            cursor = shops.firstIndex { $0.id == source } ?? 0
            preferredAction = nil
            page = .manage
            changedPage()
        case .refresh:
            if refreshing.contains(source) {
                refreshJobs.removeValue(forKey: source)?.cancel()
                refreshing.remove(source)
                tell("Refresh canceled")
            } else {
                refresh(source, manual: true)
            }
        case .add, .addLocal, .remove, .trust:
            manage(action, pad: pad)
        case .permissions, .approve:
            editPermission(action, pad: pad)
        case .retry:
            client = nil
            loadVisible(force: true)
        case .play:
            if let game { console.play(game) }
        case .pendingSources:
            guard let pending = catalog?.pendingSources, let change = pending.first else { return }
            browse(source)
            // An identical, publisher-authored shelf may already contain the full set.
            let ids = pending.map(\.newEntryID)
            guard
                let shelf = rows.firstIndex(where: { $0.id == "system/sources" })
                    ?? rows.firstIndex(where: { $0.entries.map(\.id) == ids })
            else { return }
            chooseRow(shelf)
            if pending.count == 1 { showItem(change.newEntryID) }
        case .reviewSource, .changeChannel:
            requestSource(replacing: action == .changeChannel, pad: pad)
        case .install, .update, .access: requestInstall(action, pad: pad)
        case .info: if let item = selected { about(item) }
        case .picture:
            if pictures.indices.contains(photo) {
                page = .picture
                changedPage()
            }
        case .log:
            if let text = preview?.log {
                read("Developer log", lines: text.components(separatedBy: .newlines))
            } else if game?.logURL != nil {
                console.openLog()
            }
        }
    }
}

/// Settings can open its own manager over a shop. Restore the route by source
/// and item, without restoring consent, pending actions or an obsolete catalog.
struct ShopBookmark {
    let page: ShopPage
    let source: String
    let cursor: Int
    let selector: ShopSelectorAction?
    let focus: ShopFocus
    let action: ShopAction?
    let photo: Int
    let text: ShopText?
    let textPage: Int
    let wishlist: Int?

    @MainActor init(_ shops: ShopStore) {
        page = shops.page
        source = shops.source
        cursor = shops.cursor
        selector = shops.selectorFocus
        focus = shops.focus
        action = shops.preferredAction
        photo = shops.photo
        text = shops.text
        textPage = shops.textPage
        wishlist = shops.returnToWishlist
    }

    @MainActor func restore(in store: ShopStore) {
        guard let index = store.shops.firstIndex(where: { $0.id == source }) else {
            store.selector()
            return
        }
        store.source = source
        store.page = page
        if page == .wishlist { store.chooseWish(cursor) } else { store.cursor = index }
        store.selectorFocus = selector
        store.focus = focus
        store.preferredAction = action
        store.returnToWishlist = wishlist
        if [.browse, .detail, .picture, .text].contains(page) {
            store.restoreFocus()
            if store.focus.item != focus.item { store.page = .browse }
            store.photo = max(0, min(photo, store.pictures.count - 1))
            if page == .picture && store.pictures.isEmpty { store.page = .detail }
            store.text = text
            store.textPage = textPage
            store.loadVisible(localOnly: true)
        }
        store.changedPage()
    }
}
