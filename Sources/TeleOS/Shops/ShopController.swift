import AppKit
import CartridgeKit

struct ControllerPrompt {
    let id = UUID()
    let decision: ShopDecision
    let review: ShopControllerAccess.Review?
    let shopName: String
    let title: String
    let player: Int
    let connection: UUID
    var choseInstall = false
    var armed = false
    var working = false
    var detailsPage: Int?
    var move: ShopSourceReview?

    /// The summary can shorten a branch or a deeply nested folder. Give
    /// every value an unabridged, read-only page before confirmation.
    var lines: [String] {
        if let move {
            return move.details.flatMap { line -> [String] in
                var rest = line[...]
                var result = [String]()
                while !rest.isEmpty {
                    let part = rest.prefix(rest.prefix(84).allSatisfy(\.isASCII) ? 84 : 44)
                    result.append(String(part))
                    rest = rest.dropFirst(part.count)
                }
                return result
            }
        }
        guard let review else { return [] }
        let package = review.receipt
        let shop = review.shop
        var fields = [
            title + "  ·  " + review.version, review.identifier,
            package.revision.source.url, "Owner \(package.ownerID)    Repository \(package.repositoryID)",
            "Branch  " + package.revision.branch, "Commit  " + package.revision.commit,
        ]
        if let tag = package.tag { fields.append("Release  " + tag.name) }
        if let path = package.pin?.subdirectory { fields.append("Folder  " + path) }
        fields += [
            "Shop  " + shop.revision.source.url, "Owner \(shop.ownerID)    Repository \(shop.repositoryID)",
            "Branch  " + shop.revision.branch, "Commit  " + shop.revision.commit,
        ]
        if let tag = shop.tag { fields.append("Release  " + tag.name) }
        var result = [String]()
        for field in fields {
            var remaining = field[...]
            while !remaining.isEmpty {
                let part = remaining.prefix(72)
                result.append(String(part))
                remaining = remaining.dropFirst(part.count)
            }
        }
        return result
    }
    var pageCount: Int { max(1, (lines.count + 10) / 11) }
}

@MainActor
extension ShopStore {
    var padEnabled: Bool {
        current?.reviewed.map { controllerAccess.enabled(for: $0) } == true
    }

    var controllerReview: ShopControllerAccess.Review? {
        guard padEnabled, let shop = current?.subscription, let item = selected,
            !installed(item), let release = item.release
        else { return nil }
        return try? ShopControllerAccess.Review(
            subscription: shop, entry: item, release: release, runningVersion: Resources.version)
    }

    var approvedForPad: Bool {
        !saveBlocked && controllerReview.map { controllerAccess.allows($0) } == true
    }

    /// Store only source and approval fingerprints. Never carry a grant
    /// over to another library, even on the same Mac.
    @discardableResult
    func savePermissions() -> Bool {
        if let bytes = try? JSONEncoder().encode(controllerAccess) {
            defaults.set(bytes, forKey: controllerKey)
            if defaults.data(forKey: controllerKey) == bytes { return true }
        }
        controllerAccess = ShopControllerAccess()
        defaults.removeObject(forKey: controllerKey)
        tell("Couldn’t save individual controller approvals.")
        return false
    }

    func editPermission(_ action: ShopAction, pad: Bool) {
        guard !pad, inputPlayer == nil, let window = desktop, let console, !console.software.reviewing,
            let shop = current, let remote = shop.reviewed, restriction(action) == nil,
            (action == .permissions && page == .manage) || (action == .approve && page == .detail)
        else {
            tell("Use a keyboard or mouse in a normal window to change permissions.")
            return
        }
        let approval = action == .approve ? controllerReview : nil
        if action == .approve && approval == nil { return }
        // Revocation never needs GitHub or an available preview.
        if action == .permissions && padEnabled {
            invalidateConsent()
            controllerAccess.revoke(remote)
            if savePermissions() { tell("Individual approvals for this shop were removed.") }
            return
        }
        if let approval, controllerAccess.allows(approval) {
            invalidateConsent()
            controllerAccess.revoke(approval)
            if savePermissions() { tell("Controller approval removed") }
            return
        }
        guard canUseNetwork, shop.subscription != nil, !saveBlocked, !loading else {
            tell("Refresh this shop before reviewing permissions.")
            return
        }

        stopNetwork()
        let generation = serial
        let login = console.software.useLogin
        let library = library
        let package = selected?.release
        func check() throws {
            guard !Task.isCancelled, desktop === window, serial == generation, current?.reviewed == remote,
                current?.catalog?.manifestDigest == shop.catalog?.manifestDigest,
                !saveBlocked, !loading, !refreshing.contains(source), console.software.reviewing
            else { throw CancellationError() }
            if let approval {
                guard page == .detail, controllerReview == approval, restriction(.approve) == nil else {
                    throw CancellationError()
                }
            } else if page != .manage || padEnabled {
                throw CancellationError()
            }
        }
        console.software.stop()
        console.software.reviewing = true
        console.hub.releaseInputs()
        Task {
            defer { endReview() }
            do {
                try check()
                let verified = try await lookup(
                    in: window, title: "Checking the shop and its source…", subtitle: remote.revision.source.url
                ) { () async throws -> GitHubRelease? in
                    try await shop.verifyCatalog(in: library, login: login)
                    guard let approval, let package, let pin = approval.receipt.pin else { return nil }
                    let base = try GitHubClient(useGitHubCLI: login)
                    let client = shop.gallerySource ? base.requiringPublicSources() : base
                    let fresh = try await client.pinnedPackage(
                        source: package.revision.source, commit: pin.commit,
                        kind: approval.kind, subdirectory: pin.subdirectory)
                    try fresh.verify(package)
                    return fresh
                }
                try check()
                if let approval {
                    guard let verified, let pin = approval.receipt.pin else { throw CancellationError() }
                    let sheet = RepositoryReview(verified, updating: nil, pin: pin, controllerShop: remote)
                    guard await sheet.confirm(in: window) else { return }
                    try check()
                    try controllerAccess.approve(approval)
                    if savePermissions() { tell("Approved for a controller. Select Install to add this version.") }
                } else {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Allow controller installations from this shop?"
                    alert.informativeText = """
                        \(remote.revision.source.url)
                        Owner ID \(remote.ownerID)  ·  Repository ID \(remote.repositoryID)
                        Branch \(remote.revision.branch)  ·  \(remote.revision.commit)

                        Anyone with a controller can install versions you approve here, even in fullscreen. Games run code and may use the network. Mappings can change your controls.

                        Review each exact version in a window first. This permission covers new installs only. Shop trust for games is a separate choice.
                        """
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Allow Controller Installs")
                    guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn else { return }
                    try check()
                    controllerAccess.enable(remote)
                    if savePermissions() {
                        tell("Choose a pinned listing, then Approve for Pad. Nothing is approved yet.")
                    }
                }
            } catch is CancellationError {
            } catch {
                tell("Couldn’t verify this source. Refresh the shop and review it again.")
            }
        }
    }

    func beginControllerInstall(_ action: ShopAction, decision: ShopDecision) {
        guard let console, let player = inputPlayer, console.hub.isConfirmPress(player),
            let connection = console.hub.connection(for: player),
            console.usingPad, decision.controller, action == (decision.update ? .update : .install),
            controllerPrompt == nil, controllerJob == nil, let item = selected, let shop = current,
            decision.trustedGame != nil || (!decision.update && approvedForPad), restriction(action) == nil
        else {
            tell(restriction(action) ?? "Review this version with a keyboard or mouse in a normal window.")
            return
        }
        console.software.stop()
        stopNetwork()
        console.software.reviewing = true
        console.hub.releaseInputs()
        controllerPrompt = ControllerPrompt(
            decision: decision, review: decision.trustedGame == nil ? controllerReview : nil,
            shopName: shop.name, title: title(item), player: player, connection: connection)
        guard (try? authorize(decision)) != nil else {
            cancelControllerConsent()
            return
        }
        message = nil
        console.updateAudio()
    }

    /// Queued HID reports must not navigate a prompt the player hasn't seen.
    /// Require a new press after presentation, including a return to neutral.
    func presented(_ id: UUID) async {
        do {
            try await Task.sleep(for: .milliseconds(220))
            guard let prompt = controllerPrompt, prompt.id == id, !prompt.working, !prompt.armed else { return }
            try authorize(prompt.decision)
            console?.hub.releaseInputs()
            controllerPrompt?.armed = true
        } catch {
            if !Task.isCancelled && controllerPrompt?.id == id { cancelControllerConsent() }
        }
    }

    func confirmInput(_ input: ConsoleAction, player: Int) {
        guard let prompt = controllerPrompt, inputPlayer == player, let console else { return }
        if prompt.decision.sourceReview != nil, player != prompt.player {
            cancelControllerConsent()
            return
        }
        if input == .back || input == .home {
            cancelControllerConsent()
            return
        }
        guard prompt.player == player, prompt.armed, !prompt.working else { return }
        guard (try? authorize(prompt.decision)) != nil else {
            cancelControllerConsent()
            return
        }
        if input == .details, prompt.review != nil || prompt.move != nil {
            controllerPrompt?.choseInstall = false
            controllerPrompt?.detailsPage = prompt.detailsPage == nil ? 0 : nil
            console.hub.releaseInputs()
            return
        }
        if let page = prompt.detailsPage {
            if input == .left || input == .previous || input == .up {
                controllerPrompt?.detailsPage = max(0, page - 1)
            } else if input == .right || input == .next || input == .down {
                controllerPrompt?.detailsPage = min(prompt.pageCount - 1, page + 1)
            }
            return
        }
        if input == .left || input == .right {
            guard prompt.choseInstall != (input == .right) else { return }
            controllerPrompt?.choseInstall = input == .right
            console.hub.releaseInputs()
            console.audio.play(.move)
            if console.menuHaptics { console.hub.pulse(.tick, player: player, connection: prompt.connection) }
            return
        }
        guard input == .select, console.hub.isConfirmPress(player) else { return }
        guard prompt.choseInstall, let item = selected,
            canUseNetwork || (prompt.move != nil && fixtureClient != nil)
                || (current?.reviewed == nil && item.release == nil)
        else {
            cancelControllerConsent()
            return
        }
        controllerPrompt?.working = true
        console.hub.releaseInputs()
        console.software.installing = prompt.decision.progress ?? "Verifying the shop and approved version…"
        controllerJob = Task {
            defer {
                controllerJob = nil
                controllerPrompt = nil
                endReview()
            }
            do {
                try authorize(prompt.decision)
                if let review = prompt.move {
                    try await finishMove(review, decision: prompt.decision)
                    return
                }
                if let game = prompt.decision.trustedGame {
                    try await installTrustedGame(game, decision: prompt.decision)
                    return
                }
                guard let review = prompt.review, let package = item.release, let pin = review.receipt.pin
                else { throw CancellationError() }
                let login = console.software.useLogin
                let base = try await Task.detached(priority: .userInitiated) {
                    try GitHubClient(useGitHubCLI: login)
                }.value
                try authorize(prompt.decision)
                let client = GameGallery.recognizes(review.shop) ? base.requiringPublicSources() : base
                try await activate(client, release: package, pin: pin, previous: nil, decision: prompt.decision)
            } catch is CancellationError {
                tell(prompt.move == nil ? "Installation canceled" : "Source review canceled")
            } catch {
                if prompt.move != nil {
                    tell(Task.isCancelled ? "Source review canceled" : Self.failure(error))
                    return
                }
                tell(
                    Task.isCancelled
                        ? "Installation canceled"
                        : "Couldn’t install. Refresh the shop and check the listing.")
            }
        }
    }

    func authorizeController(_ decision: ShopDecision) throws {
        guard let console, console.software.reviewing, console.usingPad, console.hub.active,
            let prompt = controllerPrompt, decision == prompt.decision,
            console.hub.connection(for: prompt.player) == prompt.connection, !loading, !refreshing.contains(source)
        else { throw CancellationError() }
        if let request = decision.sourceReview {
            guard request.offer.allowsController, prompt.review == nil,
                prompt.move == nil || prompt.move?.offer == request.offer
            else { throw CancellationError() }
            return
        }
        if decision.trustedGame != nil {
            // authorize(_:) already rechecked the saved trust and exact offer.
            guard prompt.review == nil else { throw CancellationError() }
            return
        }
        guard !decision.update, let review = prompt.review, controllerReview == review, approvedForPad,
            let saved = defaults.data(forKey: controllerKey),
            let grants = try? JSONDecoder().decode(ShopControllerAccess.self, from: saved),
            grants.allows(review)
        else { throw CancellationError() }
    }
}
