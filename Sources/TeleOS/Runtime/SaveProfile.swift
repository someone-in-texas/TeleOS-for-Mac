import AppKit
import CartridgeKit
import WebKit

@MainActor
final class SaveProfile {
    let root: URL
    private var connection: SaveVault?
    init(root: URL) { self.root = root }

    static func directory(testing: Bool, personal: URL) -> URL {
        #if DEBUG
        if testing {
            if CommandLine.arguments.contains("--preview") && CommandLine.arguments.contains("--saves")
                && Bundle.main.bundleIdentifier == "com.someoneintexas.TeleOS.Checks"
            {
                return Resources.project.appendingPathComponent(".build/review-v1", isDirectory: true)
            }
            return personal
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.someoneintexas.TeleOS", isDirectory: true)
    }

    func open() throws -> SaveVault {
        if let connection { return connection }
        let store = try SaveVault(at: root.appendingPathComponent("Progress-v1", isDirectory: true))
        connection = store
        return store
    }

    static func contract(_ game: Cartridge) -> SaveVault.Object? {
        guard let save = game.portableSaves else { return nil }
        let folder = game.manifest.deletingLastPathComponent().standardizedFileURL
        let trusted = StarterLibrary.reviewed(game, resources: Resources.root)
        let source = trusted ? "bundle" : SaveVault.digest(Data(folder.path.utf8))
        var contract: SaveVault.Object = [
            "api":1, "id":game.id, "title":game.title, "version":game.version as Any,
            "source":source, "model":save.model, "slots":save.slots, "schema":save.schema,
            "rules":save.rules
        ]
        if let migration = save.migration { contract["migration"] = migration }
        return contract
    }

    func launch(_ game: Cartridge) throws -> GameSaveLink? {
        guard let declaration = game.portableSaves, let c = Self.contract(game) else {
            let path = root.appendingPathComponent("Progress-v1/progress.sqlite")
            if connection != nil || FileManager.default.fileExists(atPath: path.path) {
                guard try open().call(["op":"snapshot","id":game.id]) is NSNull else { throw SaveError("DOWNGRADE") }
            }
            return nil
        }
        return try GameSaveLink(game: game, store: open(), declaration: declaration, contract: c)
    }
}

@MainActor
final class GameSaveLink {
    struct Options: Encodable {
        let session: String
        let model: String
        let capacity: Int
        let schema: Int
    }

    let options: Options
    private let store: SaveVault
    private let contract: SaveVault.Object
    private let game: Cartridge
    private var page: String?
    private var generation = 0
    private var live = true
    private var frozen = false
    private var prompting = false
    var canConfirm: () -> Bool = { false }
    var warning: () -> Void = {}
    var imported: (Int) -> Void = { _ in }
    #if DEBUG
    var decisionForChecks: ((SaveVault.Object) -> Bool)?
    #endif

    init(game: Cartridge, store: SaveVault, declaration: SaveDeclaration, contract: SaveVault.Object) throws {
        self.game = game
        self.store = store
        self.contract = contract
        options = Options(session: UUID().uuidString.lowercased(), model: declaration.model,
                          capacity: declaration.slots, schema: declaration.schema)
        try begin()
    }

    private func begin() throws {
        try store.call(["op":"begin","id":game.id,"c":contract,"session":options.session])
    }

    func documentChanged() {
        guard live else { return }
        page = nil
        generation += 1
        if generation > 1 {
            do {
                try store.call(["op":"end","session":options.session])
                try begin()
            } catch {
                live = false
                warning()
            }
        }
    }

    func finish(crash: Bool = false) {
        guard live else { return }
        live = false
        generation += 1
        do { try store.call(["op":"end","session":options.session,"crash":crash]) }
        catch { warning() }
    }

    typealias Reply = @MainActor @Sendable (Any?, String?) -> Void
    func receive(_ message: WKScriptMessage, view: WKWebView, reply: @escaping Reply) {
        guard live, !frozen, !prompting, message.webView === view, message.frameInfo.isMainFrame,
            let url = message.frameInfo.request.url, game.owns(url), url.path == game.startURL.path,
            let pair = message.body as? [String], pair.count == 2,
            pair[0].utf8.count <= 64, pair[1].utf8.count <= 64 * 1024 * 1024
        else { reply(#"{"error":"BUSY"}"#, nil); return }
        let serial = generation
        let deliver: (String?) -> Void = { [weak self, weak view] token in
            guard let self, let view, self.live, !self.frozen, !self.prompting, self.generation == serial,
                let token, !token.isEmpty, token == pair[0], view.url?.path == self.game.startURL.path
            else { reply(#"{"error":"STALE"}"#, nil); return }
            self.page = token
            self.handle(pair[1], reply: reply)
        }
        if let page { deliver(page) }
        else {
            view.evaluateJavaScript("window.__teleos?.saveDocument") { token, _ in deliver(token as? String) }
        }
    }

    private func handle(_ text: String, reply: @escaping Reply) {
        do {
            var command: SaveVault.Object = ["op":"message","session":options.session,"text":text]
            let raw = try store.raw(command, currentSource: game.saveInputsMatch)
            // Only the host sees this receipt, after commit and readback.
            // Keep ordinary game payloads byte-for-byte intact.
            if raw.hasPrefix(#"{"value":true,"imported":"#) {
                guard let receipt = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? SaveVault.Object,
                      let count = receipt["imported"] as? Int, (1...options.capacity).contains(count)
                else { throw SaveError() }
                reply(#"{"value":true}"#, nil)
                imported(count)
                return
            }
            guard raw.hasPrefix(#"{"ask":"#) else { reply(raw, nil); return }
            guard let prompt = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? SaveVault.Object,
                  let action = prompt["ask"] as? String else { throw SaveError() }
            prompting = true
            defer { prompting = false }
            let serial = generation
            let pages = prompt["pages"] as? [SaveVault.Object] ?? [prompt]
            let accepted = !pages.isEmpty && pages.allSatisfy { page in
                guard live, !frozen, serial == generation else { return false }
                #if DEBUG
                if let decisionForChecks, Bundle.main.bundleIdentifier == "com.someoneintexas.TeleOS.Checks",
                   CommandLine.arguments.contains("--smoke") {
                    return decisionForChecks(page)
                }
                #endif
                return canConfirm() && Self.alert(page) && canConfirm()
            }
            guard live, !frozen, serial == generation else { throw SaveError("STALE") }
            if !accepted {
                guard canConfirm() else { throw SaveError("DESKTOP") }
                let explicit = action == "adopt" && canConfirm()
                reply(try store.raw(["op":"cancel","session":options.session,"legacy":explicit]), nil)
                return
            }
            command["confirmed"] = true
            let result = try store.raw(command)
            if action == "erase" { _ = try? store.call(["op":"prune","id":game.id]) }
            reply(result, nil)
        } catch {
            let code = (error as? SaveError)?.code ?? "IO"
            reply("{\"error\":\"\(code)\"}", nil)
        }
    }

    static func alert(_ prompt: SaveVault.Object) -> Bool {
        reviewAlert(prompt).runModal() == .alertSecondButtonReturn
    }

    static func reviewAlert(_ prompt: SaveVault.Object) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = prompt["title"] as? String ?? "Review this change"
        alert.informativeText = prompt["reason"] as? String ?? ""
        let cancel = alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: prompt["accept"] as? String ?? "Continue")
        // AppKit can change the initial responder when a long message
        // wraps on first layout. Choose Cancel after it lays out the buttons.
        alert.layout()
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
        alert.window.initialFirstResponder = cancel
        return alert
    }

    func drain(_ view: WKWebView, suspending: Bool, done: @escaping () -> Void) {
        guard live, !frozen else { done(); return }
        frozen = true
        let serial = generation
        var completed = false
        let complete = { [self] (value: String?, failed: Bool) in
            guard !completed else { return }
            completed = true
            defer { done() }
            guard live, generation == serial else { return }
            do {
                guard !failed else { throw SaveError() }
                try store.call(["op":"checkpoint","session":options.session,"text":value as Any])
            } catch {
                _ = try? store.call(["op":"failure","session":options.session])
                warning()
            }
        }
        do {
            let active = try store.call(["op":"freeze","session":options.session]) as? Bool == true
            guard active else { complete(nil,false); return }
            // Keep the last frame and the checkpoint in the same WebKit turn.
            let script = suspending
                ? "(() => { try { return window.__teleos.saveCheckpoint() } finally { window.__teleos.suspend() } })()"
                : "window.__teleos.saveCheckpoint()"
            view.evaluateJavaScript(script) { value,error in
                complete(value as? String, error != nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { complete(nil,true) }
        } catch { complete(nil,true) }
    }

    func resume() {
        guard live, frozen else { return }
        do {
            try store.call(["op":"resume","session":options.session])
            frozen = false
        } catch { warning() }
    }
}
