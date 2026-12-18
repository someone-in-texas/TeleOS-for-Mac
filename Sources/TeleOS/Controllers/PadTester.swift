import CartridgeKit
import SwiftUI

/// Only this view subscribes to raw button and stick changes. The rest of the
/// home screen doesn't redraw for a moving stick or analog trigger.
struct PadTester: View {
    @ObservedObject var hub: ControllerHub
    let index: Int
    let l: Layout
    let done: () -> Void
    private final class Reading: ObservableObject {
        @Published var frame: GamepadFrame?
    }
    @StateObject private var reading = Reading()
    private var frame: GamepadFrame? { reading.frame }
    private var s: CGFloat { l.s }
    private var player: Player? { hub.players[index] }
    private var accent: Color { Color.padColors[index] }
    private var swapped: Bool { player?.switchLayout == true }
    private var backHeld: Bool { pressed(swapped ? 0 : 1) }

    var body: some View {
        VStack(spacing: 22 * s) {
            Text(player?.name ?? "Disconnected").font(l.font(20, .bold)).foregroundStyle(accent)
            HStack(spacing: 20 * s) {
                key(swapped ? "ZL" : "LT", 6, wide: true)
                key(swapped ? "L" : "LB", 4, wide: true)
                Spacer()
                key(swapped ? "−" : "View", 8, wide: true)
                key(swapped ? "+" : "Menu", 9, wide: true)
                Spacer()
                key(swapped ? "R" : "RB", 5, wide: true)
                key(swapped ? "ZR" : "RT", 7, wide: true)
            }
            HStack(spacing: 0) {
                VStack(spacing: 16 * s) {
                    stick(0)
                    cluster(["↓", "→", "←", "↑"], buttons: [13, 15, 14, 12])
                }
                Spacer()
                VStack(spacing: 10 * s) {
                    Image(systemName: "gamecontroller.fill")
                        .font(l.font(82))
                        .foregroundStyle(accent)
                    PlayerIndicators(index: index, scale: 1.55 * s).opacity(player == nil ? 0 : 1)
                }
                Spacer()
                VStack(spacing: 16 * s) {
                    cluster(swapped ? ["B", "A", "Y", "X"] : ["A", "B", "X", "Y"], buttons: [0, 1, 2, 3])
                    stick(2)
                }
            }.padding(.horizontal, 32 * s)
            Text(
                player == nil
                    ? "Wake a paired controller with a button."
                    : backHeld
                        ? "Keep holding B to finish…" : "Move the sticks and try each button. Hold B to finish."
            )
            .font(l.font(18)).foregroundStyle(Color.mist)
        }
        .onAppear { reading.frame = hub.frames[index] }
        .onReceive(hub.reports) { frames in
            if frame != frames[index] { reading.frame = frames[index] }
        }
        .task(id: backHeld) {
            guard backHeld else { return }
            do {
                try await Task.sleep(for: .seconds(1.1))
                if !Task.isCancelled && backHeld { done() }
            } catch {}
        }
    }

    private func pressed(_ button: Int) -> Bool { (frame?.buttons[button] ?? 0) > 0.5 }

    private func key(_ label: String, _ button: Int, wide: Bool = false) -> some View {
        let down = pressed(button)
        return Text(label)
            .font(l.font(wide ? 18 : 22, .bold))
            .foregroundStyle(down ? Color.night : .white)
            .frame(width: (wide ? 74 : 46) * s, height: 46 * s)
            .background(down ? accent : .white.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1.3 * s))
            .shadow(color: down ? accent.opacity(0.6) : .clear, radius: 8 * s)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(down ? "Pressed" : "Released")
    }

    private func cluster(_ text: [String], buttons: [Int]) -> some View {
        let points = [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1)]
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                key(text[i], buttons[i]).offset(x: points[i].x * 45 * s, y: points[i].y * 45 * s)
            }
        }.frame(width: 140 * s, height: 140 * s)
    }

    private func stick(_ axis: Int) -> some View {
        let x = CGFloat(frame?.axes[axis] ?? 0)
        let y = CGFloat(frame?.axes[axis + 1] ?? 0)
        let distance = max(1, hypot(x, y))
        let down = pressed(axis == 0 ? 10 : 11)
        return ZStack {
            Circle().fill(.black.opacity(0.2))
            Circle().strokeBorder(.white.opacity(0.22), lineWidth: 2 * s)
            Rectangle().fill(.white.opacity(0.18)).frame(width: s)
            Rectangle().fill(.white.opacity(0.18)).frame(height: s)
            Text(axis == 0 ? "L" : "R").font(l.font(19, .bold))
                .frame(width: 51 * s, height: 51 * s)
                .foregroundStyle(down ? Color.night : .white)
                .background(down ? accent : Color.indigo, in: Circle())
                .overlay(Circle().strokeBorder(accent, lineWidth: 2 * s))
                .offset(x: 38 * s * x / distance, y: 38 * s * y / distance)
        }.frame(width: 132 * s, height: 132 * s)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(axis == 0 ? "Left stick" : "Right stick")
            .accessibilityValue("\(Int(x*100)), \(Int(y*100))")
    }
}
