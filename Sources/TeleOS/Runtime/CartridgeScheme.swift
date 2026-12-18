import CartridgeKit
import WebKit

/// WKURLSchemeTask is invalid after WebKit calls stop. Only interact with a
/// live task on the main actor, including after asynchronous file reads.
@MainActor
final class CartridgeScheme: NSObject, WKURLSchemeHandler {
    private let game: Cartridge
    var logFiles: LogFiles?
    private var active: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(game: Cartridge) { self.game = game }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        let request = task.request
        let game = self.game
        let files = logFiles
        active[id] = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Asset.load(request, game: game, log: files) }
            }.value
            guard !Task.isCancelled, self?.active[id] != nil else { return }
            defer { self?.active[id] = nil }
            do {
                let asset = try result.get()
                guard let url = request.url,
                    let response = HTTPURLResponse(
                        url: url, statusCode: asset.status, httpVersion: "HTTP/1.1",
                        headerFields: asset.headers)
                else {
                    throw URLError(.badServerResponse)
                }
                task.didReceive(response)
                guard !Task.isCancelled else { return }
                if !asset.data.isEmpty { task.didReceive(asset.data) }
                if !Task.isCancelled { task.didFinish() }
            } catch {
                #if DEBUG
                print("Cartridge could not load", request.url?.path ?? "", error.localizedDescription)
                #endif
                task.didFailWithError(URLError(.resourceUnavailable))
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        active.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
