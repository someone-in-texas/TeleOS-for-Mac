import WebKit

/// The first responder is the web view for both gameplay and typing. Watch
/// focus in an isolated world and pass only a boolean, never text or keys.
@MainActor
final class WebTextFocus: NSObject, WKScriptMessageHandler {
    private(set) var editing = false

    func install(in config: WKWebViewConfiguration) {
        let controller = config.userContentController
        controller.add(self, contentWorld: .defaultClient, name: "editing")
        controller.addUserScript(
            WKUserScript(
                source: """
                    (() => {
                        const editable = element => element?.isContentEditable ||
                            element?.matches?.('textarea:read-write, [role="textbox"]') ||
                            (element instanceof HTMLInputElement && !element.disabled && !element.readOnly &&
                                ['text','search','tel','url','email','password','number'].includes(element.type))
                        // WebKit can remove a focused field without firing
                        // focusout. Observe removals only while editing.
                        let field
                        const observer = new MutationObserver(() => {
                            if (!field?.isConnected || !editable(field)) report(document.activeElement)
                        })
                        function report(element) {
                            observer.disconnect()
                            field = editable(element) ? element : null
                            if (field) {
                                observer.observe(document, {childList: true, subtree: true})
                                observer.observe(field, {attributes: true})
                            }
                            window.webkit.messageHandlers.editing.postMessage(!!field)
                        }
                        document.addEventListener('focusin', e => report(e.composedPath()[0]), true)
                        document.addEventListener('focusout', e => report(e.relatedTarget), true)
                        window.addEventListener('pageshow', () => report(document.activeElement))
                    })()
                    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard message.frameInfo.isMainFrame, let value = message.body as? Bool else { return }
        editing = value
    }
}
