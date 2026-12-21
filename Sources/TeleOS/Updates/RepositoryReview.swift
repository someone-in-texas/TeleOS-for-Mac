import AppKit
import CartridgeKit

/// This sheet is deliberately separate from the pad-navigable update list.
/// The URL has its own plain text field. No Markdown, links or repository
/// content can replace the address or change the consent button.
@MainActor
final class RepositoryReview: NSObject {
    let alert = NSAlert()
    let accept: NSButton
    let consent: NSButton
    let address: NSTextField

    init(
        _ release: GitHubRelease, updating old: InstalledPackage?, pin: ShopPin? = nil,
        controllerShop: ShopRevision? = nil
    ) {
        let kind = release.info.kind
        let revision = release.revision
        var heading: String
        var action: String
        var risk: String
        switch kind {
        case .game:
            heading = old == nil ? "Add this game?" : "Update this game?"
            action = old == nil ? "Install Game" : "Install Update"
            risk = "Games run the author’s HTML and JavaScript when opened. They can change their saved data."
            risk +=
                release.info.allowsHTTPS
                ? " This game requests HTTPS network access." : " This game is marked offline."
            if old?.checkout != nil {
                risk += " TeleOS will fast-forward the existing checkout."
            } else {
                risk += " TeleOS will install a copy in MyCartridges."
                if old != nil { risk += " The original folder will be kept for recovery." }
            }
        case .controller:
            heading = old == nil ? "Import this controller?" : "Update this controller?"
            action = old == nil ? "Import Controller" : "Install Update"
            risk =
                "Controller.xml changes how TeleOS reads your controller. A bad mapping can interfere with input. "
            risk +=
                old?.checkout == nil
                ? "Only the mapping is copied into MyControllers."
                : "TeleOS will fast-forward the whole checkout. Only the mapping is used."
        case .system:
            heading = "Review the TeleOS source"
            action = "Continue…"
            risk =
                "This version includes native code and build scripts. Only continue if you trust the owner and the changes in this commit."
        }
        let version = (old.map { $0.displayVersion + " → " } ?? "") + release.displayVersion
        let changesPolicy = old != nil && old?.updatePolicy != release.info.updatePolicy
        var details = "\(release.info.title)    \(version)\n\(release.info.id)\nBranch  \(revision.branch)"
        if let minimum = release.info.minimumTeleOSVersion { details += "\nRequires TeleOS \(minimum) or later" }
        if let tag = release.tag { details += "\nRelease  \(tag.name)" }
        details +=
            "\nCommit  \(revision.commit)\nOwner ID  \(release.ownerID)    Repository ID  \(release.repositoryID)"
        if let pin {
            if let folder = pin.subdirectory { details += "\nPackage folder  \(folder)" }
            details += "\nFuture alerts  Reviewed shop versions"
        } else if kind != .system {
            let next = release.info.updatePolicy?.reminderLabel ?? "Each commit (default)"
            if changesPolicy, let old {
                risk +=
                    " Future update alerts will change from \(old.reminderLabel.lowercased()) to \(next.lowercased())."
            } else if release.info.updatePolicy == .version {
                risk += " This checks a branch. It may include work in progress."
            }
            details += "\nFuture alerts  \(next)"
        }
        if let controllerShop, pin != nil, kind != .system, old == nil {
            heading = "Approve this version for controller installation?"
            action = "Approve for Controller"
            risk =
                "This saves approval without installing. Anyone with a controller can then install this exact version. "
                + risk
            details +=
                "\nShop  \(controllerShop.revision.source.url)\nCatalog  \(controllerShop.revision.branch)  ·  \(controllerShop.revision.short)"
        }
        alert.messageText = heading
        alert.informativeText = risk
        alert.alertStyle = .warning
        address = NSTextField(wrappingLabelWithString: revision.source.url)
        address.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        address.isSelectable = true
        address.lineBreakMode = .byCharWrapping
        let data = NSTextField(wrappingLabelWithString: details)
        data.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        data.isSelectable = true
        data.lineBreakMode = .byCharWrapping
        let box = NSStackView(views: [address, data])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 10
        for field in [address, data] {
            field.preferredMaxLayoutWidth = 438
            field.widthAnchor.constraint(equalToConstant: 438).isActive = true
        }
        box.frame.size = box.fittingSize
        alert.accessoryView = box
        accept = alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        consent = alert.suppressionButton!
        super.init()
        consent.title =
            changesPolicy
            ? "I trust this URL and accept the new update policy"
            : "I reviewed and trust this GitHub repository URL"
        consent.state = .off
        consent.target = self
        consent.action = #selector(consentChanged)
        accept.isEnabled = false
        accept.keyEquivalent = ""
    }

    @objc private func consentChanged() { accept.isEnabled = consent.state == .on }

    func confirm(in window: NSWindow) async -> Bool {
        let result = await alert.beginSheetModal(for: window)
        return result == .alertFirstButtonReturn && consent.state == .on && accept.isEnabled
    }

    static func confirmBuild(in window: NSWindow, release: GitHubRelease) async -> Bool {
        let warning = NSAlert()
        warning.alertStyle = .warning
        warning.messageText = "Build and restart TeleOS?"
        warning.informativeText = """
            \(release.revision.source.url)
            \(release.revision.branch) · \(release.revision.short)

            This will run the repository’s build scripts with your Mac account’s permissions. They can read and change your files. Local signing checks integrity and does not verify the author.

            TeleOS will build a separate copy, fast-forward the checkout, keep your previous app and restart. Save work in other windows first.
            """
        let cancel = warning.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        warning.addButton(withTitle: "Build & Restart")
        return await warning.beginSheetModal(for: window) == .alertSecondButtonReturn
    }
}
