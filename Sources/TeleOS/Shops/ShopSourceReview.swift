import AppKit
import CartridgeKit

struct SourceRequest: Equatable, Sendable {
    let offer: ShopSourceOffer
    let login: Bool
    let permissions: Data?
    let localManifest: URL?
}

extension ShopSourceReview {
    var button: String { offer.replacing ? "Update & Switch" : "Accept New Source" }

    var scope: String {
        if offer.replacing {
            return
                "Replace this game and switch future updates to the new source. The old copy is kept for recovery. The game handles save compatibility."
        }
        return "This changes the shop listing only. Your installed game and its update source stay as they are."
    }

    var ownership: String {
        offer.change.sameOwner ? "Same verified GitHub owner" : "GitHub owner changes along this route"
    }

    var versionLine: String {
        let from =
            offer.replacing ? offer.installed?.displayVersion ?? previous.displayVersion : previous.displayVersion
        return "v\(from) → v\(destination.displayVersion)  ·  "
            + (destination.info.allowsHTTPS ? "Requests HTTPS access" : "Plays offline")
    }

    var explanation: String? { offer.change.steps.compactMap(\.reason).last }

    var details: [String] {
        let shop = offer.shop
        var lines = [
            offer.name + "  ·  v" + offer.version, shop.revision.source.url,
            "Shop owner \(shop.ownerID)  ·  Repository \(shop.repositoryID)",
            "Branch  " + shop.revision.branch, "Commit  " + shop.revision.commit,
            "Catalog SHA-256  " + offer.catalog, "Moves SHA-256  " + offer.declarations,
            "Game  " + destination.info.title + "  ·  " + offer.change.id, ownership,
        ]
        if let tag = shop.tag { lines += ["Shop release  " + tag.name] }
        func describe(_ endpoint: ShopEndpoint, _ heading: String) {
            lines += [
                heading + "  " + endpoint.source.url,
                "Path  " + (endpoint.subdirectory ?? "Repository root"),
                "Owner \(endpoint.identity.owner)  ·  Repository \(endpoint.identity.repository)",
            ]
        }
        func package(_ release: GitHubRelease) {
            lines += [
                "Branch  " + release.revision.branch, "Commit  " + release.revision.commit,
                "Manifest SHA-256  " + release.info.digest,
                "v" + release.displayVersion + "  ·  " + (release.info.allowsHTTPS ? "HTTPS" : "Offline")
                    + "  ·  " + (release.info.updatePolicy?.rawValue ?? "Default policy"),
            ]
            if let tag = release.tag { lines += ["Release  " + tag.name] }
            if let minimum = release.info.minimumTeleOSVersion { lines += ["Requires TeleOS " + minimum] }
        }
        describe(offer.change.from, "Previous source")
        package(previous)
        for (index, step) in offer.change.steps.enumerated() {
            describe(step.to, step.to == offer.change.to ? "New source" : "Intermediate source")
            if intermediate.indices.contains(index) {
                lines += ["Branch  " + intermediate[index].branch, "Tip  " + intermediate[index].commit]
            }
            if let reason = step.reason { lines += ["Shop’s explanation  “" + reason + "”"] }
        }
        package(destination)
        if let installed = offer.installed {
            lines += ["Installed  " + installed.displayVersion, installed.source.url]
            if let pin = installed.pin {
                lines += ["Installed commit  " + pin.commit, "Path  " + (pin.subdirectory ?? "Repository root")]
            }
        }
        if let access = offer.access {
            lines += ["Separate access review  " + access.purpose.title, access.destination.absoluteString]
        }
        lines.append(scope)
        return lines
    }
}

/// Plain-text system sheet. These are the only outbound links. They are
/// constructed from verified GitHub endpoints and run only on a button press.
@MainActor
final class SourceReviewWindow: NSObject {
    let review: ShopSourceReview
    let alert = NSAlert()
    static let acknowledgement = "I reviewed both sources and understand this change."
    let check = NSButton(
        checkboxWithTitle: SourceReviewWindow.acknowledgement,
        target: nil, action: nil)
    let accept: NSButton

    init(_ review: ShopSourceReview) {
        self.review = review
        alert.messageText =
            review.offer.replacing ? "Change the installed game’s update source?" : "Accept a new game source?"
        alert.informativeText = [
            review.destination.info.title + "  ·  " + review.offer.name, review.ownership, review.versionLine,
            review.scope,
        ].joined(separator: "\n")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        accept = alert.addButton(withTitle: review.button)
        accept.isEnabled = false
        accept.keyEquivalent = ""
        super.init()

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 276))
        check.frame = NSRect(x: 0, y: 0, width: 500, height: 20)
        check.state = .off
        check.target = self
        check.action = #selector(toggle)
        view.addSubview(check)
        let buttons = ["Previous repository", "New repository", "Proposed commit"]
        for (index, title) in buttons.enumerated() {
            let link = NSButton(title: title, target: self, action: #selector(openLink(_:)))
            link.tag = index
            link.frame = NSRect(x: 166 * CGFloat(index), y: 28, width: 166, height: 30)
            view.addSubview(link)
        }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 65, width: 500, height: 210))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let change = review.offer.change
        func location(_ endpoint: ShopEndpoint) -> String {
            endpoint.source.url + "  ·  " + (endpoint.subdirectory ?? "Repository root")
        }
        var summary = ["From  " + location(change.from), "To  " + location(change.to)]
        if let reason = review.explanation { summary += ["\(review.offer.name) says  “\(reason)”"] }
        text.string = (summary + [""] + review.details).joined(separator: "\n")
        scroll.documentView = text
        view.addSubview(scroll)
        alert.accessoryView = view
    }

    @objc private func toggle() { accept.isEnabled = check.state == .on }
    @objc private func openLink(_ sender: NSButton) {
        let urls = [review.oldURL, review.newURL, review.commitURL]
        guard urls.indices.contains(sender.tag) else { return }
        NSWorkspace.shared.open(urls[sender.tag])
    }
    func confirm(in window: NSWindow) async -> Bool {
        let result = await alert.beginSheetModal(for: window)
        return result == .alertSecondButtonReturn && accept.isEnabled && check.state == .on
    }
}

@MainActor
extension ShopStore {
    var fixtureClient: GitHubClient? {
        #if DEBUG
        if testing && !canUseNetwork { return simulatedSourceClient }
        #endif
        return nil
    }

    func makeSourceRequest(replacing: Bool) throws -> SourceRequest {
        guard !saveBlocked, !loading, !refreshing.contains(source), let console, let item = selected,
            let shop = current, let subscription = shop.subscription, console.software.receiptsValid
        else { throw ShopSourceError.stale }
        let installed = package(item)
        guard !replacing || installed != nil, console.software.unchangedReceipts(for: installed)
        else { throw ShopSourceError.ineligible }
        let offer = try ShopSourceOffer(
            subscription: subscription, listing: item.id, trusted: trusts(shop), installed: installed,
            replacing: replacing, runningVersion: Resources.version, localManifest: game?.manifest)
        return SourceRequest(
            offer: offer, login: console.software.useLogin,
            permissions: defaults.data(forKey: controllerKey), localManifest: game?.manifest)
    }

    func sourceRestriction(replacing: Bool) -> String? {
        guard let console, let item = selected, let shop = current else { return "Open the listing again." }
        if console.session != nil || console.gallery.writing {
            return "Close the game and let captures finish first."
        }
        if !canUseNetwork && fixtureClient == nil {
            return "Reconnect and refresh this shop to verify both sources."
        }
        if loading || refreshing.contains(source) || working.contains(key(item)) {
            return "Wait for the listing to finish loading."
        }
        if item.release == nil { return "Retry the listing to verify its game and version." }
        guard !saveBlocked, console.software.receiptsValid else {
            return "Check your saved subscriptions and receipts."
        }
        if let info = item.package?.info, info.requiresUpgrade(from: Resources.version) {
            return "Update TeleOS in Settings before accepting this source."
        }
        if replacing {
            guard let installed = package(item), let version = installed.version,
                let before = try? PackageVersion(version),
                let next = try? PackageVersion(item.release?.info.version ?? ""),
                before < next
            else { return "This copy needs a newer compatible release from the same shop." }
        }
        if console.usingPad {
            let move: ShopSourceChange?
            if replacing, let old = package(item), let revision = shop.reviewed {
                move = catalog?.installationChange(for: old, entry: item, shop: revision)
            } else {
                move = catalog?.pendingSource(for: item)
            }
            if trusts(shop), move?.sameOwner == true, item.access == nil { return nil }
        } else if console.allowsDesktop {
            return nil
        }
        return "Review both sources with a keyboard or mouse in a normal window."
    }

    func requestSource(replacing: Bool, pad: Bool) {
        if let issue = sourceRestriction(replacing: replacing) {
            tell(issue)
            return
        }
        guard let console, !console.software.reviewing, page == .detail, let item = selected,
            let request = try? makeSourceRequest(replacing: replacing),
            var decision = decision(updating: installed(item), pad: pad), decision.trustedGame == nil
        else {
            tell(ShopSourceError.stale.localizedDescription)
            return
        }
        decision.sourceReview = request
        if pad {
            guard request.offer.allowsController, let player = inputPlayer, console.hub.isConfirmPress(player),
                let connection = console.hub.connection(for: player), controllerPrompt == nil, controllerJob == nil
            else { return }
            let prompt = ControllerPrompt(
                decision: decision, review: nil, shopName: request.offer.name, title: title(item),
                player: player, connection: connection, working: true)
            console.software.stop()
            stopNetwork()
            console.software.reviewing = true
            console.hub.releaseInputs()
            message = nil
            controllerPrompt = prompt
            controllerJob = Task {
                defer { controllerJob = nil }
                do {
                    let review = try await checkMove(prompt.decision)
                    try authorize(prompt.decision)
                    controllerPrompt = ControllerPrompt(
                        decision: prompt.decision, review: nil, shopName: prompt.shopName, title: prompt.title,
                        player: player, connection: connection, move: review)
                    console.hub.releaseInputs()
                } catch {
                    controllerPrompt = nil
                    endReview()
                    tell(Task.isCancelled ? "Source review canceled" : Self.failure(error))
                }
            }
            console.updateAudio()
            return
        }
        guard inputPlayer == nil, let window = desktop else { return }
        console.software.stop()
        stopNetwork()
        console.software.reviewing = true
        console.hub.releaseInputs()
        let choice = decision
        Task {
            defer { endReview() }
            do {
                try authorize(choice)
                if replacing, let access = request.offer.access,
                    !(await developerAccess(access, window: window, receipt: choice))
                {
                    return
                }
                tell("Checking both sources…")
                let review = try await checkMove(choice)
                try authorize(choice)
                guard desktop === window, await SourceReviewWindow(review).confirm(in: window) else { return }
                try await finishMove(review, decision: choice)
            } catch is CancellationError {
                tell("Source review canceled")
            } catch {
                tell(Self.failure(error))
            }
        }
    }

    private func checkMove(_ choice: ShopDecision) async throws -> ShopSourceReview {
        try authorize(choice)
        guard let request = choice.sourceReview, let shop = current else { throw ShopSourceError.stale }
        let simulated = fixtureClient
        let base = try await Task.detached { try simulated ?? GitHubClient(useGitHubCLI: request.login) }.value
        try await shop.verifyCatalog(in: library, login: request.login, client: base)
        try authorize(choice)
        // The final package recheck includes the local game's files.
        let live = try await request.offer.verify(using: base)
        try authorize(choice)
        return live
    }

    func finishMove(_ review: ShopSourceReview, decision: ShopDecision) async throws {
        try authorize(decision)
        guard let console, let request = decision.sourceReview, request.offer == review.offer,
            !decision.controller
                || (controllerPrompt?.move == review && controllerPrompt?.working == true
                    && controllerPrompt?.choseInstall == true)
        else { throw ShopSourceError.stale }
        console.software.installing = "Rechecking both sources…"
        if let saveJob, !(await saveJob.value) { throw ShopSourceError.stale }
        let live = try await checkMove(decision)
        let approval = try review.confirmed(
            against: live, controller: decision.controller, acknowledged: !decision.controller)
        try authorize(decision)
        guard saveJob == nil, let index = shops.firstIndex(where: { $0.id == source }),
            var subscription = shops[index].subscription,
            try library.registrations().first(where: { $0.id == source })?.record == subscription.record
        else { throw ShopSourceError.stale }
        if review.offer.replacing {
            let client = try GitHubClient(useGitHubCLI: request.login).requiringPublicSources()
            try await activate(
                client, release: review.destination, pin: review.offer.pin,
                previous: review.offer.installed, decision: decision, migration: approval)
            return
        }
        try subscription.acceptSource(
            approval, trusted: trusts(shops[index]),
            installed: request.offer.installed, runningVersion: Resources.version)
        var next = shops
        next[index].subscription = subscription
        next[index].sync()
        // No suspension between the final live decision and the atomic write.
        // This skips the normal background save queue only after it has drained.
        try library.save(next.filter { !$0.sample }.map(\.registration))
        shops = next
        // Refresh retired all grants for the old catalog. Keep reviews
        // of unrelated listings made since then on this exact revision.
        preferredAction = nil
        rememberAction()
        console.software.shopsChanged()
        tell("New source accepted. Installed games are unchanged.")
    }
}
