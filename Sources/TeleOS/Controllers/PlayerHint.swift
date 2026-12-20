import AppKit
import SwiftUI

/// Four physical positions. Seat 1 lights one, seat 2 lights two, and so on.
struct PlayerIndicators: View {
    let index: Int
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 4 * scale) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(i <= index ? Color.padColors[index] : Color.white.opacity(0.23))
                    .frame(width: 10 * scale, height: 6 * scale)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(index == 0 ? "One player light" : "\(index + 1) player lights")
    }
}

enum HintContent: Equatable {
    case player(Int)
    case controllerBattery(Int)
    case macBattery(Int)

    var title: String {
        switch self {
        case .player(let index): return "Player \(index + 1)  ·  Switch to Player 1"
        case .controllerBattery(let index): return "Player \(index + 1)  ·  Battery critical"
        case .macBattery(let percent): return "Mac battery low · \(percent)%"
        }
    }
}

private struct HintCard: View {
    let content: HintContent

    var body: some View {
        GeometryReader { area in
            let s = area.size.width / 454
            let shape = RoundedRectangle(cornerRadius: 22 * s, style: .continuous)
            HStack(spacing: 17 * s) {
                switch content {
                case .macBattery:
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 37 * s, weight: .semibold)).foregroundStyle(Color.lowPower)
                        .accessibilityHidden(true)
                case .controllerBattery(let index), .player(let index):
                    VStack(spacing: 8 * s) {
                        let battery = content == .controllerBattery(index)
                        Image(systemName: battery ? "battery.0percent" : "gamecontroller.fill")
                            .font(.system(size: 33 * s)).foregroundStyle(
                                battery ? Color.orange : Color.padColors[index])
                        PlayerIndicators(index: index, scale: s)
                    }
                }
                VStack(alignment: .leading, spacing: 5 * s) {
                    Text(content.title)
                        .font(.system(size: 21 * s, weight: .bold, design: .rounded))
                    HStack(spacing: 9 * s) {
                        switch content {
                        case .macBattery: Text("Connect your Mac to power.")
                        case .controllerBattery: Text("Plug in this controller to charge it.")
                        case .player:
                            Image(systemName: "house.fill")
                            Text("Home")
                            Image(systemName: "chevron.right").imageScale(.small)
                            Text("Controllers")
                            Image(systemName: "chevron.right").imageScale(.small)
                            Text("Change Order")
                        }
                    }
                    .font(.system(size: 17 * s, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.mist)
                }.lineLimit(1).minimumScaleFactor(0.82)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 21 * s)
            .frame(width: area.size.width, height: area.size.height, alignment: .leading)
            .background(Color.night.opacity(0.94), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.38), lineWidth: 1.6 * s))
            .accessibilityElement(children: .combine)
        }
    }
}

/// An in-window, click-through overlay. It never takes focus from a game.
@MainActor
final class PlayerHint: NSView {
    private let card: NSHostingView<HintCard>
    private let battery: Bool
    private(set) var content: HintContent?
    var player: Int? {
        switch content {
        case .controllerBattery(let index), .player(let index): return index
        default: return nil
        }
    }
    private var lastShown = [Int: TimeInterval]()
    private var ticket = 0

    init(frame: NSRect, battery: Bool = false) {
        self.battery = battery
        card = NSHostingView(rootView: HintCard(content: .player(0)))
        super.init(frame: frame)
        isHidden = true
        card.sizingOptions = []
        card.frame = bounds
        card.autoresizingMask = [.width, .height]
        addSubview(card)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in area: NSRect, belowHeader: Bool = false) {
        let scale = min(area.width / 1440, area.height / 810)
        let size = NSSize(width: 454 * scale, height: 90 * scale)
        let top = belowHeader ? area.height * 0.145 : 28 * scale
        frame =
            NSRect(
                x: battery ? area.maxX - size.width - 28 * scale : area.midX - size.width / 2,
                y: battery ? area.maxY - size.height - top : area.height * 0.066,
                width: size.width, height: size.height
            ).integral
    }

    func show(_ index: Int, reduced: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard player != index, now - (lastShown[index] ?? -.infinity) >= 7 else { return }
        lastShown[index] = now
        show(.player(index), reduced: reduced)
    }

    func show(_ hint: HintContent, reduced: Bool, dismissed: (() -> Void)? = nil) {
        content = hint
        ticket += 1
        let current = ticket
        card.rootView = HintCard(content: hint)
        isHidden = false
        if battery {
            NSAccessibility.post(
                element: self, notification: .announcementRequested,
                userInfo: [.announcement: hint.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        let animate = !reduced && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = animate ? 0 : 1
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                animator().alphaValue = 1
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.ticket == current else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animate ? 0.25 : 0
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.ticket == current else { return }
                    self.content = nil
                    self.isHidden = true
                    dismissed?()
                }
            }
        }
    }

    func clear() {
        ticket += 1
        isHidden = true
        content = nil
        lastShown.removeAll()
    }
}
