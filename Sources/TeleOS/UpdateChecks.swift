#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkUpdates(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard c.testing, let window = host.window else { throw CartridgeError("Expected isolated test window") }
        let software = c.software
        let sample = try sampleGame(c)
        let url = try GitHubSource("https://github.com/example/Sky-Lab")
        let xml = try String(contentsOf: sample.manifest, encoding: .utf8)
            .replacingOccurrences(of: "</title>", with: "</title><repository>\(url.url)</repository>")
            .replacingOccurrences(of: "</version>", with: "</version><updatePolicy>version</updatePolicy>")
        try xml.write(to: sample.manifest, atomically: true, encoding: .utf8)
        let game = try Cartridge(at: sample.manifest)
        let list = UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "Test", games: [game],
            controllers: c.hub.catalog, receipts: [:])
        guard let item = list.packages.first else { throw CartridgeError("Missing update candidate") }
        func release(_ version: String) throws -> GitHubRelease {
            let data = Data(xml.replacingOccurrences(of: ">1.0<", with: ">\(version)<").utf8)
            return try GitHubRelease(
                repositoryID: 42, ownerID: 7,
                revision: GitRevision(source: url, branch: "main", commit: String(repeating: "a", count: 40)),
                info: ReleaseInfo(kind: .game, data: data))
        }
        let next = try release("1.1")
        try require(!software.automatic && !software.useLogin && software.count == 0, "Access must start off")
        software.replace(with: list)
        try software.record(try release("1.0.0+draft"), for: item)
        try require(software.count == 0 && item.updatePolicy == .version, "Same version raised a badge")
        try software.record(next, for: item)
        try require(software.count == 1 && software.badge == "1 update", "Home reminder missing")
        c.hub.releaseInputs()
        c.home()
        try await pause(0.2)
        try capture(host.homeView, "update-badge")
        c.present(.settings)
        func choose(_ id: String) throws {
            guard let row = c.choices.firstIndex(where: { $0.id == id }) else {
                throw CartridgeError("Missing " + id)
            }
            c.row = row
            c.handle(.select)
        }
        try await pause(0.2)
        try capture(host.homeView, "settings-updates")
        try choose("updates")
        try await pause(0.2)
        try capture(host.homeView, "updates")
        try choose(item.id)
        try await pause(0.2)
        try capture(host.homeView, "update-item")
        try require(c.panel?.captureLabel == "Updates", "A settings screenshot leaked the selected package")
        try choose("hide")
        try require(software.count == 0 && software.hidden(item), "A hidden version still appears")
        let restored = SoftwareUpdates(defaults: c.defaults)
        restored.replace(with: list)
        try restored.record(try release("1.1.0+docs"), for: item)
        try require(restored.count == 0 && restored.hidden(item), "Hidden version lost on restart")
        let newer = try release("1.2")
        try software.record(newer, for: item)
        try require(software.count == 1, "A later release stayed hidden")
        try choose("mute")
        try software.record(try release("1.3"), for: item)
        try require(
            software.count == 0 && software.muted(item) && software.version(item) != nil,
            "Mute removed the manual listing")
        try choose("mute")
        try require(software.count == 1, "Could not restore reminders")
        c.usingPad = true
        c.row = 0
        c.handle(.select, fromController: true)
        try require(
            !c.canInstall && !software.reviewing && window.attachedSheet == nil, "Controller opened installer")
        c.usingPad = false
        c.displayMode(fullscreen: true)
        try require(!c.canInstall && !c.choices[0].enabled, "Fullscreen allowed installation")
        c.displayMode(fullscreen: false)
        try require(c.canInstall, "Couldn’t review a package on desktop")
        let review = RepositoryReview(newer, updating: item)
        try require(
            !review.accept.isEnabled && review.address.stringValue == url.url, "Install enabled before URL review")
        review.consent.performClick(nil)
        try require(review.accept.isEnabled, "Checkbox didn't enable install")
        review.consent.performClick(nil)
        try require(!review.accept.isEnabled, "Revoked consent left the button enabled")
        software.fixture = newer
        func button(_ name: String, _ view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let b = view as? NSButton, b.title == name { return b }
            for sub in view.subviews { if let b = button(name, sub) { return b } }
            return nil
        }
        try choose("install")
        try await wait("review sheet after GitHub lookup") {
            button("Install Update", window.attachedSheet?.contentView) != nil
        }
        guard let sheet = window.attachedSheet, let view = sheet.contentView,
            let install = button("Install Update", view)
        else {
            throw CartridgeError("Missing URL review sheet")
        }
        try require(!install.isEnabled && !host.canCapture, "Bypassed consent or captured sensitive sheet")
        c.handle(.home, fromController: true)
        try require(
            window.attachedSheet === sheet && c.panel?.captureLabel == "Updates", "Pad navigated under review")
        try await pause(0.25)
        try capture(view, "review-source")
        window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        try await wait("cancelled review") { !software.reviewing }
        try require(!c.installing && software.count == 1, "Cancellation changed installation")
        software.unavailable(item, error: GitHubUnavailable())
        try require(
            software.count == 0 && software.status(item) == "Local copy", "Private source treated as failure")
        c.handle(.back)
        try require(c.choices[c.row].id == item.id, "Return from update detail lost focus")
        c.handle(.back)
        try require(c.choices[c.row].id == "updates", "Return to Settings lost focus")
        c.home()
        let stableXML = xml.replacingOccurrences(of: ">version<", with: ">release<")
        try stableXML.write(to: sample.manifest, atomically: true, encoding: .utf8)
        let stableList = try UpdateInventory(
            checkout: nil, installed: nil, systemVersion: "Test", games: [Cartridge(at: sample.manifest)],
            controllers: c.hub.catalog, receipts: [:])
        guard let stable = stableList.packages.first else { throw CartridgeError("Missing release fixture") }
        func tagged(_ letter: Character) throws -> GitHubRelease {
            let commit = String(repeating: letter, count: 40)
            let data = Data(stableXML.replacingOccurrences(of: ">1.0<", with: ">1.4.1<").utf8)
            return try GitHubRelease(
                repositoryID: 42, ownerID: 7, revision: GitRevision(source: url, branch: "main", commit: commit),
                info: ReleaseInfo(kind: .game, data: data), tag: PublishedTag(name: "v1.4.1", commit: commit))
        }
        software.replace(with: stableList)
        let shown = try tagged("b")
        try software.record(shown, for: stable)
        try require(software.count == 1 && stable.updatePolicy == .release, "Missing release alert")
        let changed = RepositoryReview(shown, updating: item)
        try require(
            changed.consent.title.contains("new update policy") && !changed.accept.isEnabled,
            "Update policy changed without consent")
        c.present(.updateItem(stable.id))
        software.fixture = shown
        try choose("install")
        try await wait("published release review") {
            button("Install Update", window.attachedSheet?.contentView) != nil
        }
        guard let tagSheet = window.attachedSheet, let tagView = tagSheet.contentView else {
            throw CartridgeError("Missing published release review")
        }
        try await pause(0.25)
        try capture(tagView, "review-release")
        window.endSheet(tagSheet, returnCode: .alertSecondButtonReturn)
        try await wait("cancelled release review") { !software.reviewing }
        software.fixture = try tagged("c")
        try choose("install")
        try await wait("rejected moved release tag") { !software.reviewing && software.count == 0 }
        try require(
            !c.installing && software.detail(stable)?.contains("moved") == true && window.attachedSheet == nil,
            "A moved tag remained installable")
        try await pause(0.2)
        try capture(host.homeView, "moved-release")
        print("PASS normalized versions, review of update policy change and invalidation of moved release")
        c.home()
        software.fixture = newer
        func editor(_ view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let field = editor(sub) { return field } }
            return nil
        }
        func chooseGitHub(_ action: String) async throws {
            try await wait("local or GitHub") { button("From GitHub…", window.attachedSheet?.contentView) != nil }
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            try await wait("source field") { button("Check Repository", window.attachedSheet?.contentView) != nil }
            guard let sheet = window.attachedSheet, let entry = editor(sheet.contentView) else {
                throw CartridgeError("Missing URL field")
            }
            entry.stringValue = url.url
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            try await wait("consent for " + action) { button(action, window.attachedSheet?.contentView) != nil }
            guard let review = window.attachedSheet else { throw CartridgeError("Missing confirmation") }
            try require(
                software.reviewing && button(action, review.contentView)?.isEnabled == false,
                "Lost consent gate during import")
            window.endSheet(review, returnCode: .alertSecondButtonReturn)
            try await wait("returned from picker") { !software.reviewing }
        }
        c.chooseCartridge()
        try await chooseGitHub("Install Game")
        c.present(.controllerTypes)
        let profile = try Data(
            contentsOf: Resources.project.appendingPathComponent("Examples/Controllers/Arcade Stick/Controller.xml")
        )
        software.fixture = try GitHubRelease(
            repositoryID: 42, ownerID: 7, revision: newer.revision,
            info: ReleaseInfo(kind: .controller, data: profile))
        c.chooseController()
        try await chooseGitHub("Import Controller")
        c.home()
        let plist = try Data(contentsOf: Resources.project.appendingPathComponent("Resources/Info.plist"))
        let os = try GitHubRelease(
            repositoryID: 42, ownerID: 7, revision: newer.revision, info: ReleaseInfo(kind: .system, data: plist))
        let rebuild = Task { await RepositoryReview.confirmBuild(in: window, release: os) }
        try await wait("native confirmation") {
            button("Build & Restart", window.attachedSheet?.contentView) != nil
        }
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
        try require(await rebuild.value == false, "Native confirmation default accepted a build")
        try require(
            !c.installing && !c.games.contains { $0.id == item.itemID } && c.hub.catalog.profiles.count == 2,
            "A cancelled install modified a library")
        print("PASS cancelled new game and controller imports and native rebuild confirmation")
        print(
            "PASS update badge, reminder persistence, private copies, desktop limits, URL consent and cancellation")
    }
}
#endif
