import AppKit
import CartridgeKit
import UniformTypeIdentifiers

@MainActor
extension ShopStore {
    var desktop: NSWindow? {
        guard let console, active, console.atHome, console.allowsDesktop, !console.usingPad,
            let window = console.host?.window, window.attachedSheet == nil, !window.isMiniaturized,
            !console.interactive || (NSApp.isActive && window.isKeyWindow && NSApp.modalWindow == nil)
        else { return nil }
        return window
    }

    func checkDesktop(_ window: NSWindow, generation: Int) throws {
        guard serial == generation, page == .manage, desktop === window, !Task.isCancelled else {
            throw CancellationError()
        }
    }

    /// All source changes go through a native, unthemed desktop sheet. A
    /// controller selection doesn't become desktop consent if the mouse moved.
    func manage(_ action: ShopAction, pad: Bool) {
        guard page == .manage, !pad, inputPlayer == nil, let window = desktop,
            let console, !console.software.reviewing
        else {
            tell(
                saveBlocked ? "Check the saved subscriptions first." : "Use a keyboard or mouse in a normal window."
            )
            return
        }
        if action == .trust, let shop = current, trusts(shop) {
            if setTrust(false, for: shop) { tell("Shop trust off. Games will need source review.") }
            return
        }
        guard !loading, !saveBlocked else {
            tell("Check the saved subscriptions first.")
            return
        }
        guard !refreshing.contains(source) else {
            tell("Finish or cancel this refresh first.")
            return
        }
        stopNetwork()
        let generation = serial
        let login = console.software.useLogin
        let library = library
        console.software.reviewing = true
        console.hub.releaseInputs()
        Task {
            defer { console.software.reviewing = false }
            do {
                if action == .trust {
                    guard let shop = current, !shop.sample, shop.subscription != nil,
                        await acknowledgeTrust(shop, in: window)
                    else { return }
                    try checkDesktop(window, generation: generation)
                    try await lookup(in: window, title: "Verifying shop…", subtitle: shop.name) {
                        try await shop.verifyCatalog(in: library, login: login)
                    }
                    try checkDesktop(window, generation: generation)
                    guard current?.id == shop.id, current?.reviewed == shop.reviewed,
                        current?.catalog?.manifestDigest == shop.catalog?.manifestDigest
                    else { throw CancellationError() }
                    if setTrust(true, for: shop) { tell("You can now install and update games with a controller.") }
                    return
                }
                if action == .remove {
                    guard let prior = current, !prior.sample else { return }
                    let confirm = NSAlert()
                    confirm.messageText = "Remove this shop?"
                    confirm.informativeText =
                        "\(prior.name)\n\(prior.source)\n\nThis removes the subscription. Installed games, controllers, saves and local project files stay on this Mac."
                    confirm.addButton(withTitle: "Cancel")
                    confirm.addButton(withTitle: "Remove Shop")
                    guard await confirm.beginSheetModal(for: window) == .alertSecondButtonReturn else { return }
                    try checkDesktop(window, generation: generation)
                    guard current?.id == prior.id else { return }
                    await remove(prior)
                    return
                }
                guard shops.filter({ !$0.sample }).count < ShopLibrary.limit else {
                    tell("Remove a subscription before adding another.")
                    return
                }
                let proposed: Storefront
                if action == .addLocal {
                    let choose = NSOpenPanel()
                    choose.title = "Choose a shop folder or TeleOS-Shop.xml"
                    choose.canChooseDirectories = true
                    choose.canChooseFiles = true
                    choose.allowsMultipleSelection = false
                    choose.allowedContentTypes = [.xml]
                    choose.resolvesAliases = false
                    let projects = library.personal.appendingPathComponent("MyShops/Projects")
                    if FileManager.default.fileExists(atPath: projects.path) { choose.directoryURL = projects }
                    guard await choose.beginSheetModal(for: window) == .OK, let url = choose.url else { return }
                    try checkDesktop(window, generation: generation)
                    proposed = try await Task.detached(priority: .userInitiated) {
                        let result = try ShopSubscription(ShopCatalog(at: url))
                        return Storefront(result, checked: Date())
                    }.value
                } else if action == .add {
                    guard let address = await promptAddress(in: window) else { return }
                    try checkDesktop(window, generation: generation)
                    let repo = try GitHubSource(address)
                    guard !shops.contains(where: { $0.reviewed?.revision.source.matches(repo) == true }) else {
                        tell("This GitHub shop is already here.")
                        return
                    }
                    proposed = try await lookup(in: window, title: "Checking shop…", subtitle: repo.url) {
                        try await Storefront.added(repo, library: library, login: login)
                    }
                } else {
                    return
                }
                try await reviewAndAdd(proposed, in: window, generation: generation, login: login)
            } catch is CancellationError {
            } catch {
                guard active else { return }
                let alert = NSAlert()
                alert.messageText = action == .trust ? "Couldn’t verify the shop" : "Couldn’t add the shop"
                alert.informativeText =
                    error is GitHubUnavailable
                    ? "Check the URL. Private repositories need an invitation and GitHub CLI access in Settings → Updates."
                    : error.localizedDescription
                alert.addButton(withTitle: "OK")
                if desktop === window { _ = await alert.beginSheetModal(for: window) }
            }
        }
    }

    func reviewAndAdd(_ proposed: Storefront, in window: NSWindow, generation: Int, login: Bool) async throws {
        try checkDesktop(window, generation: generation)
        guard let catalog = proposed.catalog, !shops.contains(where: { $0.id == proposed.id }) else {
            tell("This shop is already here.")
            return
        }
        let review = NSAlert()
        review.messageText = "Add this shop?"
        let origin: String
        if let verified = proposed.reviewed {
            origin =
                "\(verified.revision.source.url)\nOwner ID \(verified.ownerID)  ·  Repository ID \(verified.repositoryID)\nBranch \(verified.revision.branch)  ·  \(verified.revision.commit)"
        } else {
            origin = catalog.root.path
        }
        let sameID = shops.contains { $0.catalog?.id == catalog.id }
        review.informativeText = """
            \(origin)

            \(catalog.name)  ·  \(catalog.version)
            \(catalog.id)  ·  \(catalog.publisher)
            \(catalog.entries.count) listings  ·  \(catalog.updatePolicy.rawValue) policy
            \(sameID ? "Another shop uses this ID. These subscriptions will stay separate.\n" : "")
            Opening a shelf can load listings from GitHub. Automatic checks can refresh this catalog and its covers.
            """
        let trust = NSButton(
            checkboxWithTitle: "Trust this shop for game installs and updates", target: nil, action: nil)
        trust.state = .off
        trust.sizeToFit()
        review.accessoryView = trust
        review.addButton(withTitle: "Cancel")
        review.addButton(withTitle: "Add Shop")
        guard await review.beginSheetModal(for: window) == .alertSecondButtonReturn else { return }
        try checkDesktop(window, generation: generation)
        let trusting = trust.state == .on
        if trusting {
            guard await acknowledgeTrust(proposed, in: window) else { return }
            try checkDesktop(window, generation: generation)
        }
        if let remote = proposed.reviewed {
            let confirmed = try await lookup(
                in: window, title: "Verifying shop…", subtitle: remote.revision.source.url
            ) {
                let client = try GitHubClient(useGitHubCLI: login)
                return try await client.shopRevision(
                    source: remote.revision.source, previous: remote,
                    policy: catalog.updatePolicy
                ).revision
            }
            guard confirmed == remote else { throw CartridgeError("The shop changed. Review it again.") }
        } else {
            _ = try await Task.detached(priority: .userInitiated) {
                try proposed.registration.record.restoring(ShopCatalog(at: catalog.root))
            }.value
        }
        try checkDesktop(window, generation: generation)
        await add(proposed, trusting: trusting)
    }

    func add(_ shop: Storefront, trusting: Bool = false) async {
        guard !shops.contains(where: { $0.id == shop.id }) else { return }
        // Even a manual re-add of the official Gallery follows the unchecked
        // checkbox. A failed subscription write must never grant trust.
        guard setTrust(false, for: shop) else { return }
        var next = shops
        let index = shop.gallerySource ? 0 : (next.firstIndex(where: \.sample) ?? next.count)
        next.insert(shop, at: index)
        let generation = serial
        guard await persist(next).value else { return }
        let grant = trusting && serial == generation && desktop != nil && !Task.isCancelled
        serial += 1
        shops = next
        noteCheck(shop)
        let granted = grant && setTrust(true, for: shop)
        if shop.gallerySource { defaults.removeObject(forKey: galleryRemovedKey) }
        source = shop.id
        defaults.set(source, forKey: lastShopKey)
        console?.software.shopsChanged()
        selector()
        tell(trusting && !granted ? "Shop added without trust. Check Manage Shops." : "Shop added")
    }

    func remove(_ previous: Storefront) async {
        guard !previous.sample, previous.id == source else { return }
        guard setTrust(false, for: previous) else { return }
        if let remote = previous.reviewed {
            controllerAccess.revoke(remote)
            savePermissions()
        }
        stopNetwork()
        let next = shops.filter { $0.id != previous.id }
        guard await persist(next, pruning: previous.reviewed).value else { return }
        shops = next
        if previous.gallerySource { defaults.set(true, forKey: galleryRemovedKey) }
        forgetNotifications(previous.id)
        forgetCheck(previous.id)
        visited[previous.id] = nil
        previews = previews.filter { !$0.key.hasPrefix(previous.id + "/") }
        errors = errors.filter { !$0.key.hasPrefix(previous.id + "/") }
        source = shops.first?.id ?? ""
        defaults.set(source, forKey: lastShopKey)
        console?.software.shopsChanged()
        selector()
        tell("Shop removed. Installed packages are unchanged.")
        console?.objectWillChange.send()
    }

    private func promptAddress(in window: NSWindow) async -> String? {
        let alert = NSAlert()
        alert.messageText = "Add Shop from GitHub"
        alert.informativeText =
            "Choose a repository with TeleOS-Shop.xml at its root. Check the owner and catalog before adding it. Never enter a password or token."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 430, height: 28))
        field.placeholderString = "https://github.com/OWNER/REPOSITORY"
        field.setAccessibilityLabel("GitHub repository URL")
        alert.accessoryView = field
        alert.addButton(withTitle: "Check Shop")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    func lookup<Value: Sendable>(
        in window: NSWindow, title: String, subtitle: String, work: @Sendable @escaping () async throws -> Value
    ) async throws -> Value {
        let loading = NSAlert()
        loading.messageText = title
        loading.informativeText = subtitle
        loading.addButton(withTitle: "Cancel")
        let operation = Task.detached(priority: .userInitiated) { try await work() }
        let completed = await withCheckedContinuation { continuation in
            loading.beginSheetModal(for: window) { response in
                if response != .OK { operation.cancel() }
                continuation.resume(returning: response == .OK)
            }
            Task {
                _ = await operation.result
                if window.attachedSheet === loading.window { window.endSheet(loading.window, returnCode: .OK) }
            }
        }
        guard completed else { throw CancellationError() }
        return try await operation.value
    }
}
