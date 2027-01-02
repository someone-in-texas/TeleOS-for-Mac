import AppKit
import CartridgeKit
import ScreenCaptureKit
import SwiftUI
import WebKit

extension Panel {
    // Labels describe the visible TeleOS screen. Never use the selected
    // cartridge, paths, diagnostic strings or controller IDs as metadata.
    var captureLabel: String {
        switch self {
        case .library: return "All Games"
        case .addGame: return "Add Game"
        case .libraryGame: return "Game Actions"
        case .gameStats: return "Game Stats"
        case .details: return "Game Details"
        case .controllers: return "Controllers"
        case .controllerTypes, .controllerProblem: return "Controller Types"
        case .profile: return "Controller Profile"
        case .player: return "Player"
        case .testPad: return "Test Controls"
        case .order: return "Change Order"
        case .paired: return "Paired Controllers"
        case .settings: return "Settings"
        case .saveData: return "Save Data"
        case .about: return "TeleOS for Mac"
        case .keyboardMouse: return "Keyboard & Mouse"
        case .updates, .updateItem, .packageChecks: return "Updates"
        case .help: return "Controls & AirPlay"
        case .teleOSLog: return "TeleOS Developer Log"
        case .stats: return "Play Stats"
        case .gallery: return "Gallery"
        case .shops: return HomeTool.shops.name
        case .power: return "Power Off"
        case .closeGame: return "Close Game"
        case .problem: return "Message"
        }
    }
}

@MainActor
extension ConsoleWindow {
    var canCapture: Bool {
        guard let window, console.testing || window.isKeyWindow, window.attachedSheet == nil,
            !window.isMiniaturized, !console.changingMode, !console.poweringOff, !console.installing,
            !console.software.reviewing, !console.browsingShops,
            console.state != .home || ProcessInfo.processInfo.systemUptime >= console.shops.captureAfter
        else { return false }
        return console.state == .home || console.state == .playing
    }

    /// Capture only our own content, not the desktop, other applications,
    /// window decorations or the transient confirmation from a previous shot.
    func takeScreenshot() {
        guard canCapture else { return }
        let date = Date()
        if console.state == .playing, let game = console.session {
            console.gallery.capture(origin: PhotoOrigin(game: game.game), at: date) { [view = game.view] in
                try await Self.snapshot(view)
            }
            return
        }

        // A suspended game still owns a web view underneath Home. Only the
        // foreground state above can attach a cartridge ID to a capture.
        guard console.state == .home else { return }
        let log = console.reader
        let shopGeneration = console.shops.serial
        let label = log != nil ? "Developer Log" : console.panel?.captureLabel ?? "Home"
        let origin = PhotoOrigin(screen: label, version: Resources.version)
        homeView.layoutSubtreeIfNeeded()
        let area = homeView.bounds
        guard let log, log.error == nil, !log.view.bounds.isEmpty else {
            captureNotice.isHidden = true
            console.gallery.capture(origin: origin, at: date) { [self] in
                @MainActor func stillHere() -> Bool {
                    canCapture && console.shops.serial == shopGeneration && console.state == .home
                        && console.reader === log
                        && (log != nil || (console.panel?.captureLabel ?? "Home") == label)
                        && homeView.bounds == area
                }
                guard stillHere() else { throw CartridgeError("Screen changed during capture.") }
                // Another controller can request a shot while this one is
                // pending. Fall back to the bare menu if a hint appeared.
                if #available(macOS 14.4, *), log == nil, overlaysHidden,
                    let image = try? await windowImage(area), overlaysHidden
                {
                    guard stillHere() else { throw CartridgeError("Screen changed during capture.") }
                    return image
                }
                guard stillHere(), let image = menuPixels(area) else {
                    throw CartridgeError("Couldn’t capture this screen.")
                }
                return image
            }
            return
        }
        guard let image = menuPixels(area) else {
            captureNotice.show("Couldn’t capture screen", nil, false)
            return
        }

        // WebKit draws the reader document out of process. Composite it
        // into the native reader frame, leaving the TeleOS toolbar intact.
        var rect = homeView.convert(log.view.bounds, from: log.view)
        if homeView.isFlipped { rect.origin.y = area.height - rect.maxY }
        let box = rect.applying(
            CGAffineTransform(
                scaleX: CGFloat(image.width) / area.width,
                y: CGFloat(image.height) / area.height)
        ).integral
        console.gallery.capture(origin: origin, at: date) { [view = log.view] in
            let page = try await Self.snapshot(view)
            guard
                let canvas = CGContext(
                    data: nil, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else {
                throw CartridgeError("Couldn’t capture the reader.")
            }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            canvas.draw(page, in: box)
            guard let result = canvas.makeImage() else { throw CartridgeError("Couldn’t capture the reader.") }
            return result
        }
    }

    private var overlaysHidden: Bool {
        captureNotice.isHidden && batteryHint.isHidden && playerHint.isHidden
    }

    /// Ask the compositor only for the TeleOS window owned by this process.
    /// Never enumerate all windows or fall back to a display-wide capture.
    @available(macOS 14.4, *)
    func currentWindowImage(_ area: CGRect) async throws -> CGImage? {
        guard let window else { return nil }
        let winID = CGWindowID(window.windowNumber)
        let size = homeView.convertToBacking(area).size
        let identity = ProcessInfo.processInfo.processIdentifier
        let mine = try await SCShareableContent.currentProcess
        guard
            let own = mine.windows.first(where: {
                $0.windowID == winID && $0.owningApplication?.processID == identity
            }), !homeView.isHidden || console.testing, window.attachedSheet == nil
        else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.showsCursor = false
        config.ignoreGlobalClipSingleWindow = true
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard image.width == config.width, image.height == config.height else { return nil }
        return image
    }

    @available(macOS 14.4, *)
    func windowImage(_ area: CGRect) async throws -> CGImage? {
        guard let window, !homeView.isHidden, let image = try await currentWindowImage(area), !homeView.isHidden
        else { return nil }
        let size = homeView.convertToBacking(area).size
        if window.styleMask.contains(.fullScreen) { return image }

        // Full-size content extends beneath the title-bar controls and into
        // the rounded corners. Restore just those pixels from the native view.
        guard let layer = homeView.layer,
            let canvas = CGContext(
                data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        canvas.draw(image, in: CGRect(origin: .zero, size: size))
        if homeView.isFlipped {
            canvas.translateBy(x: 0, y: size.height)
            canvas.scaleBy(x: 1, y: -1)
        }
        canvas.scaleBy(x: size.width / area.width, y: size.height / area.height)
        let view = layer.presentation() ?? layer
        let inset: CGFloat = 24
        let chrome = CGRect(x: 0, y: homeView.isFlipped ? 0 : area.height - 32, width: 80, height: 32)
        let bottom = homeView.isFlipped ? area.height - inset : 0
        for rect in [
            chrome, CGRect(x: 0, y: bottom, width: inset, height: inset),
            CGRect(x: area.width - inset, y: 0, width: inset, height: inset),
            CGRect(x: area.width - inset, y: area.height - inset, width: inset, height: inset),
        ] {
            canvas.saveGState()
            canvas.clip(to: rect)
            view.render(in: canvas)
            canvas.restoreGState()
        }
        return canvas.makeImage()
    }

    // Also handles early Sonoma, an unavailable compositor and the reader
    // toolbar. This draws only the native TeleOS view.
    private func menuPixels(_ area: CGRect) -> CGImage? {
        guard let bitmap = homeView.bitmapImageRepForCachingDisplay(in: area) else { return nil }
        homeView.cacheDisplay(in: area, to: bitmap)
        return bitmap.cgImage
    }

    private static func snapshot(_ view: WKWebView) async throws -> CGImage {
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = false
        let shot = try await view.takeSnapshot(configuration: config)
        guard let pixels = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CartridgeError("Couldn’t capture the current frame.")
        }
        return pixels
    }
}

private struct CaptureCard: View {
    var title = ""
    var image: CGImage?
    var success = true
    var detail: String?
    var body: some View {
        GeometryReader { area in
            let s = area.size.width / 350
            let shape = RoundedRectangle(cornerRadius: 18 * s, style: .continuous)
            HStack(spacing: 15 * s) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(width: 87 * s, height: 52 * s)
                        .clipShape(RoundedRectangle(cornerRadius: 6 * s))
                } else {
                    Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 26 * s)).foregroundStyle(success ? Color.ice : .amber)
                }
                VStack(alignment: .leading, spacing: 3 * s) {
                    Text(title).font(.system(size: 21 * s, weight: .semibold, design: .rounded))
                    if let detail {
                        Text(detail).font(.system(size: 17 * s, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.mist)
                    }
                }.lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15 * s)
            .frame(width: area.size.width, height: area.size.height)
            .background(Color.night.opacity(0.96), in: shape)
            .overlay(shape.strokeBorder(Color.ice.opacity(0.52), lineWidth: 1.2 * s))
        }
    }
}

/// A short, click-through receipt outside both captured views.
@MainActor
final class CaptureNotice: NSView {
    private let card = NSHostingView(rootView: CaptureCard())
    private var ticket = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        card.sizingOptions = []
        card.frame = bounds
        card.autoresizingMask = [.width, .height]
        addSubview(card)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in area: NSRect) {
        let s = min(area.width / 1440, area.height / 810)
        frame = NSRect(x: area.minX + 28 * s, y: area.maxY - 104 * s, width: 350 * s, height: 78 * s).integral
    }

    func showImport(_ count: Int) {
        show(count == 1 ? "1 save imported" : "\(count) saves imported", nil, true,
             detail: count == 1 ? "Original kept" : "Originals kept")
    }

    func dismissImport() {
        if card.rootView.detail != nil { isHidden = true }
    }

    func show(_ text: String, _ image: CGImage?, _ success: Bool, detail: String? = nil) {
        ticket += 1
        let current = ticket
        card.rootView = CaptureCard(title: text, image: image, success: success, detail: detail)
        isHidden = false
        let announcement = detail.map { text + ". " + $0 } ?? text
        setAccessibilityLabel(announcement)
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [
                .announcement: announcement, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        let duration = detail != nil ? 4 : (success ? 1.6 : 3)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.ticket == current else { return }
            self.isHidden = true
            self.card.rootView = CaptureCard()
        }
    }
}
