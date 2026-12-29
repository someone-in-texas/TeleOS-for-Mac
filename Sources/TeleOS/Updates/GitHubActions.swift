import AppKit
import CartridgeKit

@MainActor
extension Console {
    private var desktopWindow: NSWindow? {
        guard atHome, allowsDesktop, !usingPad, let window = host?.window, window.attachedSheet == nil else {
            return nil
        }
        return window
    }
    var canInstall: Bool { desktopWindow != nil && session == nil && !gallery.writing && software.receiptsValid }

    func configureLogin() {
        guard !software.reviewing, let window = desktopWindow else { return }
        if software.useLogin {
            software.setLogin(false)
            return
        }
        software.reviewing = true
        Task {
            defer { software.reviewing = false }
            let alert = NSAlert()
            alert.messageText = "Use your GitHub CLI login?"
            alert.informativeText =
                "Use your signed-in github.com account to read public and private repositories during checks and installs. This includes automatic checks if enabled. TeleOS asks gh for a token when needed and never saves it. Sign in first with gh auth login --hostname github.com."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Enable Access")
            guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn, desktopWindow === window
            else { return }
            do {
                _ = try await Task.detached { try GitHubClient(useGitHubCLI: true) }.value
                if desktopWindow === window { software.setLogin(true) }
            } catch { present(.problem("GitHub CLI", error.localizedDescription)) }
        }
    }

    func chooseSource(_ kind: PackageKind, local: @escaping @MainActor () -> Void) {
        guard kind != .system, !software.reviewing, let window = desktopWindow else { return }
        software.reviewing = true
        Task {
            var selected: GitHubSource?
            defer {
                software.reviewing = false
                if let selected { reviewGitHub(selected, kind: kind) }
            }
            let alert = NSAlert()
            alert.messageText = kind == .game ? "Add Game" : "Import Controller"
            alert.informativeText =
                kind == .game
                ? "Open a trusted local cartridge or install a ready-to-play game from GitHub."
                : "Choose a local mapping or import Controller.xml from GitHub."
            alert.addButton(withTitle: "Choose Local…")
            alert.addButton(withTitle: "From GitHub…")
            alert.addButton(withTitle: "Cancel")
            let method = await alert.beginSheetModal(for: window)
            guard desktopWindow === window else { return }
            if method == .alertFirstButtonReturn {
                software.reviewing = false
                local()
                return
            }
            guard method == .alertSecondButtonReturn else { return }
            if !software.receiptsValid, let issue = software.message {
                present(.problem("Check installation records", issue))
                return
            }
            guard canInstall else {
                present(
                    .problem(
                        "Finish your session",
                        "Close any suspended game and let screenshots finish saving before installing."))
                return
            }
            let source = NSAlert()
            source.messageText = "Install from GitHub"
            source.informativeText =
                "Enter a GitHub repository with \(kind.manifest) at its root. TeleOS will read its metadata so you can review the owner and commit before installing. Never paste a token."
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 430, height: 26))
            field.placeholderString = "https://github.com/OWNER/REPOSITORY"
            field.setAccessibilityLabel("GitHub repository URL")
            field.lineBreakMode = .byTruncatingHead
            source.accessoryView = field
            source.addButton(withTitle: "Check Repository")
            source.addButton(withTitle: "Cancel")
            source.window.initialFirstResponder = field
            guard await source.beginSheetModal(for: window) == .alertFirstButtonReturn, desktopWindow === window
            else { return }
            do {
                selected = try GitHubSource(field.stringValue)
            } catch { present(.problem("Check the repository address", error.localizedDescription)) }
        }
    }

    func reviewGitHub(_ source: GitHubSource, kind: PackageKind, updating item: InstalledPackage? = nil) {
        guard !software.reviewing, canInstall, let window = desktopWindow else { return }
        software.stop()
        software.reviewing = true
        let login = software.useLogin
        Task {
            defer {
                software.reviewing = false
                if !installing { software.refresh(online: false) }
            }
            do {
                #if DEBUG
                let fixture = testing ? software.fixture : nil
                #endif
                let pin = item.flatMap { shops.approvedPin($0) }
                let lookup = Task.detached(priority: .userInitiated) {
                    () throws -> (GitHubClient, GitHubRelease, GitHubRelease?) in
                    #if DEBUG
                    if let fixture {
                        try await Task.sleep(for: .milliseconds(200))
                        return (try GitHubClient(), fixture, fixture)
                    }
                    #endif
                    let client = try GitHubClient(useGitHubCLI: login)
                    if let item {
                        let check = try await client.checkedUpdate(for: item, pin: pin)
                        return (client, check.release, check.reminder)
                    }
                    return (client, try await client.newPackage(source: source, kind: kind), nil)
                }
                let loading = NSAlert()
                loading.messageText = "Checking GitHub…"
                loading.informativeText = source.url
                loading.addButton(withTitle: "Cancel")
                let completed = await withCheckedContinuation { continuation in
                    loading.beginSheetModal(for: window) { response in
                        if response != .OK { lookup.cancel() }
                        continuation.resume(returning: response == .OK)
                    }
                    Task {
                        _ = await lookup.result
                        if window.attachedSheet === loading.window {
                            window.endSheet(loading.window, returnCode: .OK)
                        }
                    }
                }
                guard completed, canInstall else { return }
                let (client, release, reminder) = try await lookup.value
                if let item {
                    let available = try await Task.detached { try reminder != nil && item.available(release) }.value
                    try software.record(reminder ?? release, for: item, available: available)
                    guard canInstall else { return }
                    guard available else {
                        present(.problem("Already up to date", "Your local version is current."))
                        return
                    }
                } else if (kind == .game && games.contains(where: { $0.id == release.info.id }))
                    || (kind == .controller && hub.catalog.profiles.contains(where: { $0.id == release.info.id }))
                {
                    present(
                        .problem(
                            "Already installed",
                            "Another item uses this ID. Check Settings → Updates for a new version."))
                    return
                }
                if release.info.requiresUpgrade(from: Resources.version),
                    let minimum = release.info.minimumTeleOSVersion
                {
                    present(
                        .problem(
                            "TeleOS update required",
                            "Requires TeleOS \(minimum) or later. Update TeleOS in Settings → Updates, then try again."
                        ))
                    return
                }
                let review = RepositoryReview(release, updating: item, pin: pin)
                guard await review.confirm(in: window), canInstall else { return }
                if let item, pin != shops.approvedPin(item) { return }
                let confirmed: Bool
                if kind == .system {
                    confirmed = await RepositoryReview.confirmBuild(in: window, release: release)
                    guard confirmed, canInstall else { return }
                } else {
                    confirmed = false
                }
                let installer = GitHubInstaller(
                    client: client, personal: personal, games: games, controllers: hub.catalog,
                    application: Resources.bundled && !testing ? Bundle.main.bundleURL : nil,
                    teleOSVersion: Resources.version)
                software.installing = "Preparing \(kind.label.lowercased())…"
                hub.releaseInputs()
                let outcome = try await installer.install(
                    release, updating: item, confirmedNativeBuild: confirmed, pin: pin,
                    authorize: { [shops] in
                        if let item, let pin { try await shops.checkPinnedUpdate(item, pin: pin) }
                    },
                    progress: { [weak self] text in
                        Task { @MainActor [weak self] in
                            if let self, self.installing { self.software.installing = text }
                        }
                    })
                try await completeInstall(outcome, release: release, previous: item)
            } catch is CancellationError {
                software.installing = nil
            } catch {
                software.installing = nil
                if let item { software.unavailable(item, error: error) }
                if error is GitHubUnavailable {
                    present(
                        .problem(
                            "Repository unavailable",
                            "This repository may be private. You can use a local copy or enable GitHub CLI access in Settings → Updates if you’ve been invited."
                        ))
                } else {
                    present(.problem("Installation paused", error.localizedDescription))
                }
            }
        }
    }

    private func completeInstall(_ result: UpdateResult, release: GitHubRelease, previous: InstalledPackage?)
        async throws
    {
        software.installed(result, release: release)
        if let replacement = result.application {
            software.installing = "Restarting TeleOS…"
            _ = await shops.saveJob?.value
            defaults.synchronize()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            try await ApplicationRestart.launch(replacement, using: config)
            software.installing = nil
            restartingForUpdate = true
            NSApp.terminate(nil)
            return
        }
        software.installing = nil
        if release.info.kind == .game {
            panel = nil
            usePersonalCopy(of: previous)
            reloadLibrary(focus: release.info.id)
            guard selected?.id == release.info.id else {
                throw CartridgeError("The package was installed. Refresh All Games to check the library.")
            }
            notify(release.info.title + " is ready to play")
        } else {
            hub.refreshProfiles()
            present(.controllerTypes)
            row = choices.firstIndex { $0.id == release.info.id } ?? 0
        }
        audio.play(.select)
    }
}
