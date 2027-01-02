import AppKit
import CartridgeKit

extension UpdatePolicy {
    var reminderLabel: String {
        switch self {
        case .commit: return "Each commit"
        case .version: return "Newer versions"
        case .release: return "Published releases"
        }
    }
}

extension InstalledPackage {
    var reminderLabel: String {
        updatePolicy?.reminderLabel ?? (revision == nil ? "Shared copy default" : "Each commit (default)")
    }
}

@MainActor
extension Console {
    func offerPackageChecks() {
        guard !testing, atHome, panel == nil, session == nil, !software.reviewing, software.receiptsValid,
            software.checks.shouldAsk(version: Resources.version)
        else { return }
        // Back, dismissal and quitting all mean Not now. Only an explicit
        // answer can grant access or suppress future invitations.
        software.checks.deferPackages(version: Resources.version)
        present(.packageChecks)
        row = choices.firstIndex { $0.id == "laterChecks" } ?? 0
    }

    var packageCheckQuestion: String {
        let access = software.useLogin ? " Your enabled GitHub CLI login applies." : ""
        return "Would you like TeleOS to check for game and controller updates daily on Home? "
            + "GitHub receives repository names." + access + " Nothing installs automatically."
    }

    var packageCheckChoices: [Choice] {
        [
            Choice("checkmark", "Yes", detail: "Turn on daily checks.", id: "enableChecks") {
                guard case .packageChecks = self.panel else { return }
                self.dismissPanel()
                self.software.setAutomatic(true)
                self.notify("Game and controller checks are on")
            },
            Choice("clock", "Not now", detail: "Ask again after the next TeleOS upgrade.", id: "laterChecks") {
                self.dismissPanel()
            },
            Choice("xmark", "No", detail: "Keep checks off and don’t ask again.", id: "declineChecks") {
                guard case .packageChecks = self.panel else { return }
                self.dismissPanel()
                self.software.setAutomatic(false)
                self.present(.problem(
                    "Game and controller checks",
                    "These checks are off. We won’t ask again. To turn them on, go to Settings → Updates → Review updates → Game and controller checks."
                ))
            },
        ]
    }

    var updateSummary: String {
        if let work = software.checking { return work }
        if let message = software.message { return message }
        if session != nil { return "Close your suspended game before installing. You can check for updates now." }
        let checked =
            software.lastCheck.map { "Last checked " + $0.formatted(date: .abbreviated, time: .shortened) + "." }
            ?? "Check GitHub for new versions."
        return checked + " Open an item to see when it alerts you."
    }

    var updateChoices: [Choice] {
        let busy = software.checking != nil
        var items = [
            Choice(
                busy ? "stop.circle" : "arrow.clockwise", busy ? "Stop Checking" : "Check Now",
                detail: "Checks TeleOS, games and controllers that have a GitHub source.", id: "checkNow",
                enabled: software.receiptsValid
            ) {
                if busy { self.software.stop() } else { self.software.refresh(online: true) }
            },
            Choice(
                "desktopcomputer", "TeleOS checks",
                detail: Resources.updateCheckout == nil ? "A linked checkout is required." :
                    "Check GitHub daily on Home. Nothing installs automatically.",
                value: software.consoleAutomatic ? "On" : "Off", id: "consoleChecks"
            ) {
                self.software.setConsoleAutomatic(!self.software.consoleAutomatic)
            },
            Choice(
                "calendar", "Game and controller checks",
                detail: "Check GitHub daily on Home. Nothing installs automatically.",
                value: software.automatic ? "On" : "Off", id: "automatic"
            ) {
                self.software.setAutomatic(!self.software.automatic)
            },
            Choice(
                "key", "GitHub CLI access", detail: "Use your existing login for private repositories.",
                value: software.useLogin ? "On" : "Off", id: "login", enabled: allowsDesktop && !busy,
                desktopOnly: true
            ) {
                self.configureLogin()
            },
        ]
        for item in software.packages {
            let symbol: String
            switch item.kind {
            case .controller: symbol = "gamecontroller"
            case .game: symbol = "play.rectangle"
            case .system: symbol = "desktopcomputer"
            }
            var subtitle = item.kind.label + "  ·  " + item.displayVersion
            if software.muted(item) {
                subtitle += "  ·  Muted"
            } else if software.hidden(item) {
                subtitle += "  ·  Hidden on Home"
            } else if software.detail(item) != nil {
                subtitle += "  ·  Check availability"
            }
            items.append(
                Choice(
                    software.version(item) != nil ? "arrow.down.circle.fill" : symbol,
                    item.title, detail: subtitle, value: software.status(item), id: item.id
                ) {
                    self.present(.updateItem(item.id))
                })
        }
        if !software.issues.isEmpty {
            items.append(
                Choice("folder", "Managed Locally", value: String(software.issues.count)) {
                    self.present(
                        .problem("Managed Locally", self.software.issues.prefix(3).joined(separator: "\n")))
                })
        }
        if software.packages.isEmpty && !busy {
            items.append(
                Choice("info.circle", "Where are my updates?", id: "local") {
                    self.present(
                        .problem(
                            "Local installations",
                            "A normal GitHub checkout or a repository URL in a shared package enables updates. Comet Run updates separately. Built-in controllers update with TeleOS. A portable app has no linked checkout."
                        ))
                })
        }
        return items
    }

    func packageSummary(_ item: InstalledPackage) -> String {
        var line = "Installed " + item.displayVersion
        if let source = item.revision {
            line += "  ·  " + source.branch + "  ·  " + source.short
        } else {
            line += "  ·  Shared copy"
        }
        if item.kind != .system {
            line += "  ·  " + (item.pin == nil ? item.reminderLabel : "Reviewed shop versions")
        }
        if let detail = software.detail(item) { return line + "\n" + detail }
        if let minimum = software.requiredUpgrade(item) {
            return line
                + "\nThis update needs TeleOS \(minimum) or later. Update TeleOS first in Settings → Updates."
        }
        if let next = software.display(item) {
            line += "\nAvailable " + next + ". Review the repository before installing."
        }
        if session != nil {
            line += "\nClose your game first."
        } else if !allowsDesktop || usingPad {
            line += "\nUse a mouse or keyboard in windowed mode to install."
        }
        return line
    }

    func packageActions(for id: String) -> [Choice] {
        guard let item = software.packages.first(where: { $0.id == id }) else {
            return [Choice("chevron.left", "Back") { self.dismissPanel() }]
        }
        var entries = [Choice]()
        let busy = software.checking != nil
        if let next = software.display(item) {
            let minimum = software.requiredUpgrade(item)
            entries.append(
                Choice(
                    minimum == nil ? "arrow.down.circle.fill" : "lock.fill",
                    minimum.map { "Requires TeleOS \($0)" } ?? "Review & Install…", detail: next,
                    id: "install",
                    enabled: minimum == nil && allowsDesktop && !busy && session == nil && !gallery.writing,
                    desktopOnly: true
                ) {
                    self.reviewGitHub(item.source, kind: item.kind, updating: item)
                })
            entries.append(
                Choice(
                    "eye.slash", software.hidden(item) ? "Show This Version on Home" : "Hide This Version on Home",
                    detail: item.updatePolicy == .commit
                        ? "Later commits can still appear." : "Later versions can still appear.", id: "hide"
                ) {
                    self.software.toggleVersion(item)
                })
        } else {
            entries.append(
                Choice(
                    "arrow.clockwise", busy ? "Stop Checking" : "Check Now", id: "checkNow",
                    enabled: software.receiptsValid
                ) {
                    if busy { self.software.stop() } else { self.software.refresh(online: true, only: item.id) }
                })
        }
        entries.append(
            Choice(
                "bell", software.muted(item) ? "Allow Update Reminders" : "Mute All Updates for This Item",
                detail: "You can always check here.", id: "mute"
            ) {
                self.software.toggleMute(item)
            })
        entries.append(
            Choice("doc.on.doc", "Copy Repository URL", id: "copy", enabled: allowsDesktop, desktopOnly: true) {
                guard self.allowsDesktop, !self.usingPad else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.source.url, forType: .string)
                self.audio.play(.select)
            })
        if let backup = software.backup(item) {
            entries.append(
                Choice(
                    "folder", "Show Previous Copy in Finder", id: "backup", enabled: allowsDesktop,
                    desktopOnly: true
                ) {
                    guard self.allowsDesktop, !self.usingPad else { return }
                    NSWorkspace.shared.activateFileViewerSelecting([backup])
                })
        }
        entries.append(Choice("chevron.left", "Back") { self.dismissPanel() })
        return entries
    }
}
