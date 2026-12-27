import AppKit
import CartridgeKit
import CryptoKit
import UniformTypeIdentifiers
import WebKit

/// One live document, kept mounted behind the native home screen while suspended.
/// All of the console's entry points (mouse, keyboard and controller) use this
/// same pause path. Navigation, media and data stay within this session.
@MainActor
final class GameSession: NSObject {
    let game: Cartridge
    let view: WKWebView
    let textFocus = WebTextFocus()
    private(set) var suspended = false
    private(set) var ready = false
    private(set) var immersive: Bool
    private(set) var access: GamepadAccess
    private var closing = false
    let saves: GameSaveLink?
    private var draining = false
    private var drained = [() -> Void]()
    private var latest: [GamepadFrame?]
    private var sent: [GamepadFrame?] = []
    private let inputEncoder = JSONEncoder()
    var didLoad: (() -> Void)?
    var showHome: ((Bool) -> Void)?
    var playerCountChanged: ((Int) -> Void)?
    var playRumble: ((Int, UUID, RumbleEffect, @escaping (Bool) -> Void) -> Void)?
    var failed: ((String) -> Void)?

    private struct Options: Encodable {
        let id: String
        let saves: GameSaveLink.Options?
        let panel: String?
        let windowedOnly: String?
        let immersive: Bool
        let managed: Bool
        let rawHoripad: Bool
        let maxPlayers: Int
        let maxRumbleTime = RumbleEffect.maxTime
        let switchRumbleMagnitudes = SwitchPad.rumbleMagnitudes
        let frames: [GamepadFrame?]
    }

    // A stable, independent WebKit store per cartridge, including when two
    // games use the same storage keys or are moved between library folders.
    static func storeID(for id: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(("teleos.cartridge." + id).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    init(game: Cartridge, frames: [GamepadFrame?], immersive: Bool, store: WKWebsiteDataStore? = nil,
         profile: SaveProfile) throws {
        self.game = game
        self.immersive = immersive
        access = GamepadAccess(maximum: game.players.upperBound)
        latest = frames
        let config = WKWebViewConfiguration()
        textFocus.install(in: config)
        config.websiteDataStore = store ?? WKWebsiteDataStore(forIdentifier: Self.storeID(for: game.id))
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = false
        config.setURLSchemeHandler(CartridgeScheme(game: game), forURLScheme: Cartridge.scheme)
        #if DEBUG
        if store?.isPersistent == false && CommandLine.arguments.contains("--offscreen") {
            ConsoleChecks.installTestClock(config)
        }
        #endif
        let template = try String(contentsOf: Resources.root.appendingPathComponent("Bridge.js"), encoding: .utf8)
        let extensionJS = try String(contentsOf: Resources.root.appendingPathComponent("SaveBridge.js"), encoding: .utf8)
        saves = try profile.launch(game)
        let options = Options(
            id: game.id, saves: saves?.options, panel: game.controllerPanel, windowedOnly: game.windowedOnly, immersive: immersive,
            managed: game.managed,
            rawHoripad: game.rawHoripad, maxPlayers: access.maximum, frames: access.visible(frames))
        let encoded = String(decoding: try JSONEncoder().encode(options), as: UTF8.self)
        let bridge = template.replacingOccurrences(of: "__TELEOS_OPTIONS__", with: encoded)
        config.userContentController.addUserScript(
            WKUserScript(
                source: "(() => {\n\(extensionJS)\n;\n\(bridge)\n})()", injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.underPageBackgroundColor = .black
        view.allowsBackForwardNavigationGestures = false
        view.navigationDelegate = self
        view.uiDelegate = self
        let receiver = Receiver()
        receiver.session = self
        config.userContentController.add(receiver, name: "consoleHost")
        config.userContentController.addScriptMessageHandler(receiver, contentWorld: .page, name: "gamepadRumble")
        if saves != nil {
            config.userContentController.addScriptMessageHandler(receiver, contentWorld: .page, name: "progress")
        }
    }

    func load(fragment: String? = nil) {
        var parts = URLComponents(url: game.startURL, resolvingAgainstBaseURL: false)
        parts?.fragment = fragment
        view.load(URLRequest(url: parts?.url ?? game.startURL, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func setImmersive(_ value: Bool) {
        immersive = value
        if ready && !closing {
            view.evaluateJavaScript("window.__teleos?.displayMode(\(value))", completionHandler: nil)
        }
    }

    func resize(to size: CGSize, tvScale: Bool) {
        let width = min(size.width, size.height * 16 / 9)
        let zoom = tvScale && game.viewportWidth != nil ? max(1, min(4, width / CGFloat(game.viewportWidth!))) : 1
        if abs(view.pageZoom - zoom) >= 0.001 { view.pageZoom = zoom }
    }

    func input(_ frames: [GamepadFrame?]) {
        latest = frames
        guard ready, !suspended, !draining, !closing else { return }
        let allowed = access.visible(frames)
        guard allowed != sent else { return }
        // Single-device reports are the hot path. Leave the other immutable
        // gamepad snapshots alone, including their timestamps and actuators.
        // Connection or seat-count changes can still replace all four at once.
        if sent.count == allowed.count, let i = allowed.indices.first(where: { allowed[$0] != sent[$0] }),
            allowed.indices.allSatisfy({ $0 == i || allowed[$0] == sent[$0] }),
            let bytes = try? inputEncoder.encode(allowed[i])
        {
            sent[i] = allowed[i]
            let message = "window.__teleos?.inputAt(\(i),\(String(decoding: bytes, as: UTF8.self)))"
            view.evaluateJavaScript(message, completionHandler: nil)
            return
        }
        sent = allowed
        view.evaluateJavaScript("window.__teleos?.input(\(payload))", completionHandler: nil)
    }

    private func setPlayerCount(_ count: Int) {
        let old = access.count
        guard access.setCount(count) else { return }
        playerCountChanged?(min(old, count))
        input(latest)
    }

    private var payload: String {
        guard let data = try? inputEncoder.encode(sent) else { return "[null,null,null,null]" }
        return String(decoding: data, as: UTF8.self)
    }

    private func drain(_ then: @escaping () -> Void) {
        guard let saves else { then(); return }
        drained.append(then)
        guard !draining else { return }
        draining = true
        saves.drain(view, suspending:suspended && !closing) { [self] in
            let callbacks = drained
            drained.removeAll()
            draining = false
            callbacks.forEach { $0() }
        }
    }

    func suspend() {
        guard !suspended, !closing else { return }
        suspended = true
        // Home → Resume → Home can finish before the first checkpoint.
        // Settle on the latest request and never wake a game left on Home.
        guard !draining else { return }
        drain { [self] in
            view.evaluateJavaScript("window.__teleos?.suspend()", completionHandler: nil)
            view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            if !suspended && !closing { resumeDocument() }
        }
    }

    func resume(frames: [GamepadFrame?]) {
        guard suspended, !closing else { return }
        suspended = false
        latest = frames
        if !draining { resumeDocument() }
    }

    private func resumeDocument() {
        saves?.resume()
        sent = access.visible(latest)
        view.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        view.evaluateJavaScript("window.__teleos?.resume(\(payload))", completionHandler: nil)
        beginSaves()
    }

    private func beginSaves() {
        guard saves != nil, ready, !closing, !suspended else { return }
        view.evaluateJavaScript("window.__teleos?.beginSaves?.()", completionHandler: nil)
    }

    /// Give pagehide and teleos:close handlers time to write. A crashed renderer
    /// must not prevent quitting the app.
    func close(completion: @escaping () -> Void) {
        guard !closing else { return }
        closing = true
        var finished = false
        let finish = { [self] in
            guard !finished else { return }
            finished = true
            saves?.finish()
            if saves != nil {
                view.configuration.userContentController.removeScriptMessageHandler(forName: "progress")
            }
            view.configuration.userContentController.removeScriptMessageHandler(forName: "consoleHost")
            view.configuration.userContentController.removeScriptMessageHandler(forName: "gamepadRumble")
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.stopLoading()
            view.removeFromSuperview()
            completion()
        }
        drain { [self] in
            view.evaluateJavaScript("window.__teleos?.close()") { _, _ in finish() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { finish() }
        }
    }

    private struct RumbleRequest: Decodable {
        let index: Int
        let id: UUID
        let effect: RumbleEffect
    }

    private final class Receiver: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        weak var session: GameSession?

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
            replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
        ) {
            if message.name == "progress" {
                guard let session, !session.closing, !session.suspended, !session.draining, let saves = session.saves else {
                    replyHandler(#"{"error":"BUSY"}"#, nil)
                    return
                }
                saves.receive(message, view: session.view, reply: replyHandler)
                return
            }
            guard let session, session.ready, !session.closing, !session.suspended,
                message.frameInfo.isMainFrame, let url = message.frameInfo.request.url, session.game.owns(url),
                let body = message.body as? String, body.utf8.count <= 1024,
                let request = try? JSONDecoder().decode(RumbleRequest.self, from: Data(body.utf8)),
                (0..<session.access.count).contains(request.index), session.sent.indices.contains(request.index),
                session.sent[request.index]?.rumble?.id == request.id, let play = session.playRumble
            else {
                replyHandler("preempted", nil)
                return
            }
            play(request.index, request.id, request.effect) { completed in
                replyHandler(completed ? "complete" : "preempted", nil)
            }
        }

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            guard let session, !session.closing, message.frameInfo.isMainFrame,
                let url = message.frameInfo.request.url, session.game.owns(url),
                let name = message.body as? String
            else { return }
            switch name {
            case "script-error":
                session.failed?("A startup script couldn’t load. Check the game build and its local assets.")
            case "home", "controllers":
                if !session.suspended { session.showHome?(name == "controllers") }
            default:
                if name.hasPrefix("players:"), let count = Int(name.dropFirst("players:".count)) {
                    session.setPlayerCount(count)
                }
            }
        }
    }
}

extension GameSession: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        if action.shouldPerformDownload {
            let allowed = (url.scheme == "blob" || game.owns(url)) && !suspended && !immersive
            decisionHandler(allowed ? .download : .cancel)
        } else {
            decisionHandler(game.owns(url) && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        saves?.documentChanged()
        let replacingDocument = ready
        ready = false
        sent = []
        // Retire the previous document's inputs and any delayed rumble.
        if replacingDocument { playerCountChanged?(0) }
        setPlayerCount(access.maximum)
        if suspended { view.evaluateJavaScript("window.__teleos?.suspend()", completionHandler: nil) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !closing else { return }
        ready = true
        setImmersive(immersive)
        if suspended {
            view.evaluateJavaScript("window.__teleos?.suspend()", completionHandler: nil)
        } else {
            input(latest)
        }
        didLoad?()
        beginSaves()
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        if !closing && (error as? URLError)?.code != .cancelled { failed?(error.localizedDescription) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        saves?.finish(crash: true)
        if !closing { failed?("The game stopped running. Open it again to return to your last save.") }
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        guard !immersive, !suspended, frame.isMainFrame, let window = view.window, window.attachedSheet == nil
        else {
            completionHandler(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { result in completionHandler(result == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse,
        suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void
    ) {
        guard !immersive, !suspended, let window = view.window, window.attachedSheet == nil else {
            completionHandler(nil)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (suggestedFilename as NSString).lastPathComponent
        panel.beginSheetModal(for: window) { result in completionHandler(result == .OK ? panel.url : nil) }
    }
}
