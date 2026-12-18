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

private struct HintCard: View {
    let index: Int
    let battery: Bool

    var body: some View {
        GeometryReader { area in
            let s = area.size.width / 454
            let shape = RoundedRectangle(cornerRadius: 22 * s, style: .continuous)
            HStack(spacing: 17 * s) {
                VStack(spacing: 8 * s) {
                    Image(systemName: battery ? "battery.0percent" : "gamecontroller.fill")
                        .font(.system(size: 33 * s)).foregroundStyle(
                            battery ? Color.orange : Color.padColors[index])
                    PlayerIndicators(index: index, scale: s)
                }
                VStack(alignment: .leading, spacing: 5 * s) {
                    Text("Player \(index + 1)  ·  " + (battery ? "Battery critical" : "Switch to Player 1"))
                        .font(.system(size: 21 * s, weight: .bold, design: .rounded))
                    HStack(spacing: 9 * s) {
                        if battery {
                            Text("Plug in this controller to charge it.")
                        } else {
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
        }
    }
}

/// An in-window, click-through overlay. It never takes focus from a game.
@MainActor
final class PlayerHint: NSView {
    private let card: NSHostingView<HintCard>
    private let battery: Bool
    private(set) var player: Int?
    private var lastShown = [Int: TimeInterval]()
    private var ticket = 0

    init(frame: NSRect, battery: Bool = false) {
        self.battery = battery
        card = NSHostingView(rootView: HintCard(index: 0, battery: battery))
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
        let scale = min(area.width / 1440, area.height / 810)
        let size = NSSize(width: 454 * scale, height: 90 * scale)
        frame =
            NSRect(
                x: battery ? area.maxX - size.width - 28 * scale : area.midX - size.width / 2,
                y: battery ? area.maxY - size.height - 28 * scale : area.height * 0.066,
                width: size.width, height: size.height
            ).integral
    }

    func show(_ index: Int, reduced: Bool, dismissed: (() -> Void)? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        guard player != index, battery || now - (lastShown[index] ?? -.infinity) >= 7 else { return }
        lastShown[index] = now
        player = index
        ticket += 1
        let current = ticket
        card.rootView = HintCard(index: index, battery: battery)
        isHidden = false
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
            self.player = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animate ? 0.25 : 0
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.ticket == current else { return }
                    self.isHidden = true
                    dismissed?()
                }
            }
        }
    }

    func clear() {
        ticket += 1
        isHidden = true
        player = nil
        lastShown.removeAll()
    }
}
