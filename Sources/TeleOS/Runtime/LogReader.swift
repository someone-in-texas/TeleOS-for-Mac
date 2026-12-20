import AppKit
import CartridgeKit
import WebKit

/// A second, ephemeral view keeps the log and its media independent of any
/// suspended game. Open the current on-disk HTML on every visit.
@MainActor
final class LogReader: NSObject, ObservableObject, WKNavigationDelegate {
    let game: Cartridge
    let view: WKWebView
    let textFocus = WebTextFocus()
    private let scheme: CartridgeScheme
    private var history: NSKeyValueObservation?
    var readsSource: Bool { scheme.logFiles != nil }
    @Published private(set) var loading = true
    @Published private(set) var error: String?
    @Published private(set) var canGoBack = false
    var play: ((String?) -> Void)?
    var dismiss: (() -> Void)?

    init(game: Cartridge) {
        self.game = game
        let config = WKWebViewConfiguration()
        textFocus.install(in: config)
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        scheme = CartridgeScheme(game: game)
        config.setURLSchemeHandler(scheme, forURLScheme: Cartridge.scheme)
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        history = view.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.canGoBack = self.view.canGoBack
            }
        }
        view.allowsBackForwardNavigationGestures = true
        view.underPageBackgroundColor = .windowBackgroundColor
    }

    func reload() {
        guard let url = game.logURL else { return }
        scheme.logFiles = try? game.logSource?.resolve(in: game)
        error = nil
        loading = true
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func close() {
        history?.invalidate()
        view.pauseAllMediaPlayback(completionHandler: nil)
        view.stopLoading()
        view.navigationDelegate = nil
        view.removeFromSuperview()
    }

    func resize(to size: CGSize) {
        let scale = max(1, min(3, size.width / 1440))
        if abs(view.pageZoom - scale) > 0.001 { view.pageZoom = scale }
    }

    func handle(_ action: ConsoleAction) {
        switch action {
        case .home: dismiss?()
        case .back:
            view.evaluateJavaScript(
                """
                (() => {
                    const dialog = document.querySelector('dialog[open]')
                    if (dialog) { dialog.close(); return true }
                    return false
                })()
                """
            ) { [weak self] result, _ in
                guard let self, result as? Bool != true else { return }
                if view.canGoBack { view.goBack() } else { dismiss?() }
            }
        case .up, .down:
            let delta = action == .up ? "-0.55" : "0.55"
            view.evaluateJavaScript(
                """
                (document.querySelector('dialog[open]') || window).scrollBy({
                    top: innerHeight * \(delta), behavior: 'smooth'
                })
                """)
        case .left, .right:
            let delta = action == .left ? -1 : 1
            view.evaluateJavaScript(
                """
                (() => {
                    const root = document.querySelector('dialog[open]') || document
                    const items = Array.from(root.querySelectorAll('a[href],button:enabled,video[controls],audio[controls],input:enabled,summary'))
                        .filter(el => el.getClientRects().length && !el.closest('[hidden],[inert]'))
                    if (!items.length) return
                    const i = items.indexOf(document.activeElement)
                    const next = items[((i < 0 && \(delta) < 0 ? 0 : i) + \(delta) + items.length) % items.length]
                    next.focus({preventScroll:true})
                    next.scrollIntoView({block:'nearest'})
                })()
                """)
        case .select:
            view.evaluateJavaScript(
                """
                (() => {
                    const el = document.activeElement
                    if (el instanceof HTMLMediaElement) el.paused ? el.play() : el.pause()
                    else if (el && el !== document.body) el.click()
                    else document.querySelector('a[href],button:enabled')?.focus()
                })()
                """)
        case .details: reload()
        default: break
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url, game.owns(url) else {
            decisionHandler(.cancel)
            return
        }
        if url.path == "/" || url.path == game.startURL.path {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { play?(url.fragment) }
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { view.load(action.request) }
        } else {
            decisionHandler(action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        canGoBack = webView.canGoBack
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        if (error as? URLError)?.code == .cancelled { return }
        loading = false
        self.error = "The developer log couldn’t load. Check the cartridge files and try again."
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        error = "The reader stopped. Reload the latest log to continue."
    }
}
