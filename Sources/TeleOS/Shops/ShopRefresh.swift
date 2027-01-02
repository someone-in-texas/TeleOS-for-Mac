import CartridgeKit
import Foundation

extension Storefront {
    struct UnpublishedChange: LocalizedError {
        var errorDescription: String? {
            "The shop changed. Its publisher needs to release a newer catalog version."
        }
    }

    /// Linked GitHub packages refresh independently of catalog releases.
    /// Local media, package declarations and theme bytes belong to the shop.
    func matchesCatalog(_ candidate: ShopCatalog) -> Bool {
        guard let catalog, catalog.manifestDigest == candidate.manifestDigest,
            catalog.sourceMovesDigest == candidate.sourceMovesDigest,
            catalog.theme?.background == candidate.theme?.background, catalog.theme?.logo == candidate.theme?.logo,
            catalog.theme?.music == candidate.theme?.music, catalog.entries.count == candidate.entries.count
        else { return false }
        for (saved, live) in zip(catalog.entries, candidate.entries) {
            guard saved.presentation == live.presentation else { return false }
            if case .folder = saved.source {
                guard saved.package?.info == live.package?.info, saved.package?.icon == live.package?.icon,
                    saved.package?.screenshots == live.package?.screenshots
                else { return false }
            }
        }
        return true
    }

    static func saved(in library: ShopLibrary, bundle: URL, includeGallery: Bool = true) -> (
        [Storefront], Bool, Bool
    ) {
        var list = [Storefront]()
        var migrated = false
        var failed = false
        var records = [ShopRegistration]()
        do { records = try library.registrations() } catch { failed = true }
        let cache = library.cache.appendingPathComponent("Catalogs", isDirectory: true)
        for saved in records {
            let shop: Storefront
            if let restored = try? GameGallery.restore(saved.record, in: bundle),
                saved.record.reviewed == restored.reviewed
            {
                shop = Storefront(restored, checked: saved.checked, etag: saved.etag)
            } else {
                shop = Storefront(saved: saved, cache: cache)
            }
            if !saved.record.hasSourceHistory, shop.catalog?.sourceMovesDigest != nil { migrated = true }
            list.append(shop)
        }
        // Don't overwrite a newer subscription, fill a removed slot again
        // or discard any user-managed source to make room for a default.
        if includeGallery, records.count < ShopLibrary.limit,
            !records.contains(where: {
                $0.record.reviewed.map { GameGallery.recognizes($0.revision.source) } == true
            }),
            let gallery = try? GameGallery.bundled(in: bundle)
        {
            list.insert(Storefront(gallery), at: 0)
        }
        #if DEBUG
        if let example = try? ShopSubscription(ShopCatalog(at: bundle.appendingPathComponent("Orbit Arcade"))) {
            list.append(Storefront(example, sample: true))
        }
        #endif
        return (list, failed, migrated)
    }

    static func added(_ source: GitHubSource, library: ShopLibrary, login: Bool) async throws -> Storefront {
        let transfer = try ShopTransfer(cache: library.catalogs(), client: GitHubClient(useGitHubCLI: login))
        let result = try await transfer.fetch(source: source)
        return try Storefront(
            ShopSubscription(result.catalog, reviewed: result.revision), checked: Date(), etag: result.etag)
    }

    func updated(in library: ShopLibrary, login: Bool) async throws -> Storefront {
        var record = registration.record
        var candidate: ShopCatalog
        var remote: ShopRevision?
        var etag: String?
        if let previous = record.reviewed {
            let transfer = try ShopTransfer(cache: library.catalogs(), client: GitHubClient(useGitHubCLI: login))
            let result = try await transfer.fetch(
                source: previous.revision.source, previous: previous, policy: record.policy,
                etag: registration.etag,
                reusing: previous == GameGallery.seed ? subscription : nil,
                recovering: subscription == nil ? record : nil
            )
            candidate = result.catalog
            remote = result.revision
            etag = result.etag
            if subscription == nil, remote == previous {
                let restored = try record.recovering(candidate, reviewed: remote)
                return Storefront(restored, sample: sample, checked: Date(), etag: etag)
            }
            if subscription == nil, record.needsEarlierSnapshot(for: candidate) {
                do { record = try await transfer.priorRecord(record) } catch is CancellationError {
                    throw CancellationError()
                } catch { throw ShopSourceError.evidence }
            }
        } else if let folder = record.local {
            candidate = try ShopCatalog(at: folder)
        } else {
            throw CartridgeError("Review this shop’s original source again.")
        }
        try Task.checkCancellation()
        if let shop = subscription, shop.reviewed == remote, shop.catalog.manifestDigest == candidate.manifestDigest
        {
            guard matchesCatalog(candidate) else { throw UnpublishedChange() }
            return Storefront(shop, sample: sample, checked: Date(), etag: etag)
        }
        // An existing source changing its pin must first prove the same
        // identity. Unrelated new items can wait until their shelf is visible.
        let changed = try record.offers(candidate, reviewed: remote) ? record.changedPins(in: candidate) : []
        if !changed.isEmpty {
            let base = try GitHubClient(useGitHubCLI: login)
            let client = gallerySource ? base.requiringPublicSources() : base
            let cache = try library.previews(for: id)
            for entry in changed {
                try Task.checkCancellation()
                let card = try await ShopPreview.load(entry, in: cache, client: client, details: false)
                try await record.checkChangedPin(entry, release: card.release, using: client)
                try candidate.attach(card.package, release: card.release, to: entry.id)
            }
        }
        let replacement: ShopSubscription
        if var shop = subscription {
            let accepted = try shop.refresh(candidate, reviewed: remote, recheckedTag: record.reviewed?.tag)
            replacement = shop
            if !accepted {
                etag = registration.etag
                if let remote, remote != shop.reviewed {
                    try? ShopTransfer.prune(remote, in: library.catalogs())
                }
                guard matchesCatalog(candidate) else { throw UnpublishedChange() }
            }
        } else {
            replacement = try record.recovering(candidate, reviewed: remote)
        }
        return Storefront(replacement, sample: sample, checked: Date(), etag: etag)
    }
}

@MainActor
extension ShopStore {
    /// Boot never waits for the disk or GitHub. A cached first shelf is
    /// decoded before optional network work. Screenshots wait for Details.
    func startup() {
        guard firstLoad == nil else { return }
        let library = library
        let bundle = Resources.shops
        let includeGallery = !defaults.bool(forKey: galleryRemovedKey)
        firstLoad = Task { [weak self] in
            let (saved, failed, migrated) = await Task.detached(priority: .utility) {
                Storefront.saved(in: library, bundle: bundle, includeGallery: includeGallery)
            }.value
            guard let self, !Task.isCancelled else { return }
            shops = saved
            saveBlocked = failed
            // Reopening an exact snapshot can add retained evidence, but
            // does not replace any catalog. Retire version approvals only
            // when refresh actually changes the corresponding source.
            if migrated && !failed { persist() }
            if failed { tell("Couldn’t read the subscription list. Your saved files are unchanged.") }
            if current == nil { source = saved.first?.id ?? "" }
            cursor = saved.firstIndex { $0.id == self.source } ?? 0
            loading = false
            if active { console?.updateAudio() }
            console?.software.shopsChanged()
            console?.objectWillChange.send()
            warm()
        }
    }

    /// Serialize atomic writes. Never replace an unreadable registry with an
    /// empty one. A save racing a visit cannot overwrite a newer selection.
    @discardableResult
    func persist(_ next: [Storefront]? = nil, pruning previous: ShopRevision? = nil) -> Task<Bool, Never> {
        guard !saveBlocked else { return Task { false } }
        let records = (next ?? shops).filter { !$0.sample }.map(\.registration)
        let library = library
        let prior = saveJob
        saveSequence += 1
        let stamp = saveSequence
        let job = Task { [weak self] in
            defer { if self?.saveSequence == stamp { self?.saveJob = nil } }
            _ = await prior?.value
            do {
                try await Task.detached(priority: .utility) {
                    try library.save(records)
                    if let previous, !records.contains(where: { $0.record.reviewed == previous }) {
                        try? ShopTransfer.prune(previous, in: library.catalogs())
                    }
                }.value
                return true
            } catch {
                self?.tell("Couldn’t save subscriptions. Check MyShops and available space.")
                return false
            }
        }
        saveJob = job
        return job
    }

    func markVisited() {
        guard let i = shops.firstIndex(where: { $0.id == source }), let subscription = shops[i].subscription
        else { return }
        clearReminder(source)
        guard subscription.hasArrivals else { return }
        shops[i].subscription?.markVisited()
        shops[i].sync()
        if !shops[i].sample { persist() }
        console?.objectWillChange.send()
    }

    func stopNetwork() {
        warmJob?.cancel()
        warmJob = nil
        for job in refreshJobs.values { job.cancel() }
        refreshJobs.removeAll()
        refreshing.removeAll()
        client = nil
        stopArt()
    }

    func stopArt() {
        artGeneration += 1
        artJob?.cancel()
        artJob = nil
        working.removeAll()
    }

    func warm() {
        guard !loading, let console, console.atHome, !active, warmJob == nil else { return }
        let automatic = canUseNetwork && console.software.automaticShops
        let due = lastWarm.map { Date().timeIntervalSince($0) >= 86400 } ?? true
        guard due else { return }
        let target = current.flatMap { $0.sample ? nil : $0 } ?? shops.first { !$0.sample }
        guard let target else { return }
        let first = Array((target.catalog?.collections.first?.members ?? []).prefix(4))
        let lookup = Dictionary(uniqueKeysWithValues: (target.catalog?.entries ?? []).map { ($0.id, $0) })
        let items = first.compactMap { lookup[$0] }
        warmJob = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { warmJob = nil } }
            await cards(items, shop: target.id, details: false, online: false, force: false)
            guard !Task.isCancelled, !active else { return }
            guard automatic else {
                lastWarm = Date()
                return
            }
            // An upgrade can bring forward a daily check. Keep the usual
            // idle delay and the limit of two shops per Home pass.
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            for shop in automaticChecks(target: target, now: Date()) {
                guard mayWarm else { return }
                if console.suspended && dueAfterUpgrade(shop, automatic: automatic) { continue }
                refresh(shop.id, manual: false)
                await refreshJobs[shop.id]?.value
            }
            guard mayWarm, let live = shops.first(where: { $0.id == target.id }),
                let shelf = live.catalog?.collections.first
            else { return }
            let next = shelf.members.prefix(4).compactMap { id in live.catalog?.entries.first { $0.id == id } }
            await cards(next, shop: live.id, details: false, online: true, force: false)
            if mayWarm { lastWarm = Date() }
        }
    }

    private var mayWarm: Bool {
        !Task.isCancelled && !active && console?.atHome == true && console?.software.automaticShops == true
            && console?.software.reviewing == false
    }

    func refresh(_ id: String, manual: Bool) {
        guard let existing = shops.first(where: { $0.id == id }), !refreshing.contains(id),
            let console, !console.software.reviewing, console.atHome,
            existing.reviewed == nil || canUseNetwork
        else { return }
        let login = console.software.useLogin
        let library = library
        if manual {
            client = nil
            stopArt()
        }
        // Mark an attempt, including a cancelled one. Reopening Discover
        // must not create a loop of automatic network requests.
        noteCheck(existing)
        refreshing.insert(id)
        refreshJobs[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    refreshing.remove(id)
                    refreshJobs[id] = nil
                }
            }
            do {
                let work = Task.detached(priority: manual ? .userInitiated : .utility) {
                    try await existing.updated(in: library, login: login)
                }
                let updated = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled, console.atHome, !console.software.reviewing,
                    let i = shops.firstIndex(where: { $0.id == id })
                else { return }
                let changed =
                    updated.catalog?.manifestDigest != existing.catalog?.manifestDigest
                    || updated.reviewed != existing.reviewed
                var next = updated
                if var last = shops[i].subscription {
                    if changed, let catalog = updated.catalog {
                        try last.refresh(catalog, reviewed: updated.reviewed, recheckedTag: last.reviewed?.tag)
                    }
                    next.subscription = last
                    next.sync()
                }
                shops[i] = next
                if changed {
                    invalidateConsent()
                    // Rehydrating an evicted snapshot of the exact same commit
                    // restores the UI, but the player hasn't changed their trust.
                    let recovered = existing.catalog == nil && existing.reviewed == updated.reviewed
                    if !recovered, let remote = existing.reviewed, controllerAccess.enabled(for: remote) {
                        controllerAccess.forgetReviews(for: remote)
                        savePermissions()
                    }
                    previews = previews.filter { !$0.key.hasPrefix(id + "/") }
                    errors = errors.filter { !$0.key.hasPrefix(id + "/") }
                    console.software.shopsChanged()
                }
                if !next.sample { persist(pruning: existing.reviewed != next.reviewed ? existing.reviewed : nil) }
                console.objectWillChange.send()
                if active, id == source {
                    if changed {
                        if page == .picture || page == .text {
                            page = .detail
                            text = nil
                        }
                        if selected == nil && page == .detail { page = .browse }
                        if page == .detail, row?.entries.contains(where: { $0.id == self.focus.item }) != true,
                            let next = rows.first(where: {
                                $0.entries.contains(where: { $0.id == self.focus.item })
                            })
                        {
                            focus.shelf = next.id
                            focus.choices[next.id] = focus.item
                        }
                        restoreFocus()
                        photo = 0
                        preferredAction = nil
                        rememberAction()
                        console.updateAudio()
                    }
                    if manual { tell(changed ? "Catalog updated" : "Catalog is current") }
                    loadVisible(force: manual)
                }
            } catch {
                guard !Task.isCancelled, let i = shops.firstIndex(where: { $0.id == id }) else { return }
                let text =
                    (error as? Storefront.UnpublishedChange)?.localizedDescription
                    ?? (existing.reviewed == nil ? "Check this shop’s local folder." : Self.failure(error))
                shops[i].error = text
                if manual {
                    tell(text)
                    loadVisible(localOnly: true)
                }
            }
        }
    }

    static func failure(_ error: Error) -> String {
        if let source = error as? ShopSourceError { return source.localizedDescription }
        if error.localizedDescription.hasPrefix("Conflicting package ID ") {
            return ShopSourceError.history.localizedDescription
        }
        if error is GitHubUnavailable { return "Private or unavailable. Check GitHub access and retry." }
        if error.localizedDescription.contains("limit") { return "GitHub limit reached. Try later." }
        if error.localizedDescription.contains("offline") || error is URLError {
            return "Offline. Showing saved items."
        }
        return "Couldn’t verify the source. Check access and retry."
    }

    func loadVisible(force: Bool = false, localOnly: Bool = false) {
        stopArt()
        guard active, let row else { return }
        let detail = [.detail, .picture, .text].contains(page)
        guard detail || page == .browse else { return }
        let start = cardStart
        var entries = Array(row.entries.dropFirst(start).prefix(5))
        if detail { entries = selected.map { [$0] } ?? [] }
        let shop = source
        let online = canUseNetwork && !localOnly
        artJob = Task { [weak self] in
            guard let self else { return }
            await cards(entries, shop: shop, details: detail, online: online, force: force)
        }
    }

    private func cards(_ items: [ShopEntry], shop: String, details: Bool, online: Bool, force: Bool) async {
        // Keep a shelf scroll or automatic refresh from contacting an
        // unaccepted destination. Its catalog artwork is still available.
        let moves = Set(shops.first { $0.id == shop }?.catalog?.pendingSources.map(\.newEntryID) ?? [])
        let entries = items.filter {
            guard details || !moves.contains($0.id) else { return false }
            if case .repository = $0.source { return true }
            return false
        }
        guard !entries.isEmpty else { return }
        let generation = artGeneration
        let library = library
        guard
            let cache = await Task.detached(
                priority: active ? .userInitiated : .utility,
                operation: {
                    try? library.previews(for: shop)
                }
            ).value, !Task.isCancelled, generation == artGeneration
        else { return }
        for item in entries {
            guard !Task.isCancelled, generation == artGeneration else { return }
            let saved = previews[key(item, in: shop)]
            guard saved == nil || (details && saved?.detailsDate == nil) else { continue }
            let cached = await Task.detached(priority: .userInitiated) { () -> ShopPreview? in
                if let cached = try? ShopPreview.cached(item, in: cache, details: details) { return cached }
                return details ? try? ShopPreview.cached(item, in: cache, details: false) : nil
            }.value
            guard !Task.isCancelled, generation == artGeneration else { return }
            if let cached { adopt(cached, item: item, shop: shop) }
        }
        guard online, !Task.isCancelled, generation == artGeneration else { return }
        let pending = entries.filter { entry in
            guard entry.access == nil || details else { return false }
            if force { return true }
            let card = previews[key(entry, in: shop)]
            let checked = details ? card?.detailsDate : card?.date
            return checked.map { Date().timeIntervalSince($0) >= 86400 } ?? true
        }
        guard !pending.isEmpty else { return }
        // A fast flick across a shelf shouldn't issue a request per highlight.
        if !force {
            do { try await Task.sleep(for: .milliseconds(details ? 80 : 180)) } catch { return }
        }
        let login = console?.software.useLogin == true
        do {
            if client == nil {
                let fresh = try await Task.detached(priority: .utility) { try GitHubClient(useGitHubCLI: login) }
                    .value
                guard !Task.isCancelled, generation == artGeneration else { return }
                client = fresh
            }
            guard let base = client else { return }
            let official = shops.first { $0.id == shop }?.gallerySource == true
            for offset in stride(from: 0, to: pending.count, by: 2) {
                guard !Task.isCancelled, generation == artGeneration else { return }
                let pair = pending.dropFirst(offset).prefix(2)
                await withTaskGroup(of: (ShopEntry, Result<ShopPreview, Error>).self) { group in
                    for item in pair {
                        working.insert(key(item, in: shop))
                        let client = official || moves.contains(item.id) ? base.requiringPublicSources() : base
                        group.addTask {
                            do {
                                return (
                                    item,
                                    .success(
                                        try await ShopPreview.load(
                                            item, in: cache, client: client, details: details))
                                )
                            } catch { return (item, .failure(error)) }
                        }
                    }
                    for await (item, result) in group {
                        guard !Task.isCancelled, generation == artGeneration else {
                            group.cancelAll()
                            break
                        }
                        let id = key(item, in: shop)
                        working.remove(id)
                        switch result {
                        case .success(let card): adopt(card, item: item, shop: shop)
                        case .failure(let error): errors[id] = Self.failure(error)
                        }
                    }
                }
            }
        } catch {
            if !Task.isCancelled { for item in pending { errors[key(item, in: shop)] = Self.failure(error) } }
        }
    }

    /// A refreshed unpinned package may have fewer pictures than the cached
    /// release. Keep the nearest still, or return to details if none remain.
    func reconcilePictures(_ count: Int, item: ShopEntry, shop: String) {
        guard source == shop, focus.item == item.id else { return }
        if photo >= count { photo = max(0, count - 1) }
        if count == 0, page == .picture {
            page = .detail
            changedPage()
        }
    }

    func adopt(_ card: ShopPreview, item: ShopEntry, shop: String) {
        guard let index = shops.firstIndex(where: { $0.id == shop }),
            var sub = shops[index].subscription,
            sub.catalog.entries.contains(where: { $0.previewKey == item.previewKey })
        else { return }
        let id = key(item, in: shop)
        do {
            var fresh = card
            if let old = previews[id], old.detailsDate != nil, card.detailsDate == nil, old.release == card.release
            {
                fresh = try old.refreshingCover(card)
            }
            try sub.attach(fresh.package, release: fresh.release, to: item.id)
            shops[index].subscription = sub
            shops[index].sync()
            errors[id] = nil
            previews[id] = fresh
            if let accepted = sub.catalog.entries.first(where: { $0.id == item.id }) {
                reconcilePictures(accepted.pictures.count, item: accepted, shop: shop)
            }
            if !shops[index].sample { persist() }
            rememberAction()
        } catch {
            errors[id] = "Package identity changed or media limits exceeded. Review the shop again."
        }
    }
}
