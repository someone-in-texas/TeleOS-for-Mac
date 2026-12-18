import SwiftUI

/// The artwork stays still. Core Animation moves only the translucent light
/// layers, so no display timer needs to redraw the shelf or the backdrop.
struct Starlight: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { StarView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class StarView: NSView {
        private let stars = (0..<54).map { _ in CALayer() }
        private let glow = CALayer()
        private let art = CGSize(width: 1672, height: 941)
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            glow.anchorPoint = .zero
            glow.bounds = CGRect(origin: .zero, size: art)
            layer?.addSublayer(glow)
            illuminate()
            for (i, star) in stars.enumerated() {
                star.backgroundColor = NSColor.white.cgColor
                star.shadowColor = NSColor.cyan.cgColor
                star.shadowOpacity = 1
                star.shadowOffset = .zero
                star.shadowRadius = 4
                star.opacity = 0.3
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.05
                pulse.toValue = 0.5 + Double(i % 6) * 0.08
                pulse.autoreverses = true
                pulse.duration = 1.9 + 0.47 * Double(i % 11)
                pulse.timeOffset = Double(i % 17)
                pulse.repeatCount = .infinity
                star.add(pulse, forKey: "twinkle")
                layer?.addSublayer(star)
            }
        }
        required init?(coder: NSCoder) { nil }
        // Artwork coordinates are measured down from the top of Twilight.png.
        private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: art.height - y) }

        private func illuminate() {
            let cyan = NSColor(srgbRed: 0.37, green: 0.96, blue: 1, alpha: 1)
            let lilac = NSColor(srgbRed: 0.92, green: 0.70, blue: 1, alpha: 1)
            // Moving light along the front of the ring and its distant arc.
            let near = CGMutablePath()
            near.move(to: point(1190, 497))
            near.addCurve(to: point(1480, 362), control1: point(1292, 464), control2: point(1380, 412))
            near.addCurve(to: point(1676, 251), control1: point(1552, 326), control2: point(1630, 279))
            glint(on: near, seconds: 23, phase: 9)
            let far = CGMutablePath()
            far.move(to: point(1519, 163))
            far.addQuadCurve(to: point(1677, 126), control: point(1617, 128))
            glint(on: far, seconds: 29, phase: 4)
            // Separate slow cycles on the planet rim, aurora and cloud tops.
            breathe(point(1253, 205), 166, 140, lilac, 0.065, 12, drift: 0)
            breathe(point(908, 628), 490, 106, cyan, 0.084, 17, drift: 31)
            breathe(point(1457, 596), 330, 193, lilac, 0.072, 14, drift: -17)
            breathe(point(1282, 741), 295, 119, cyan, 0.055, 19, drift: 14)
        }

        private func light(_ color: NSColor, width: CGFloat, height: CGFloat) -> CAGradientLayer {
            let gradient = CAGradientLayer()
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.colors = [color.cgColor, color.withAlphaComponent(0.0).cgColor]
            gradient.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            glow.addSublayer(gradient)
            return gradient
        }

        private func breathe(
            _ center: CGPoint, _ width: CGFloat, _ height: CGFloat, _ color: NSColor,
            _ peak: Float, _ seconds: Double, drift: CGFloat
        ) {
            let haze = light(color, width: width, height: height)
            haze.position = center
            haze.opacity = peak * 0.55
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.005
            pulse.toValue = peak
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.duration = seconds
            pulse.timeOffset = seconds.truncatingRemainder(dividingBy: 7) * 3
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            haze.add(pulse, forKey: "light")
            guard drift != 0 else { return }
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = center.x - drift
            move.toValue = center.x + drift
            move.duration = seconds * 1.4
            move.autoreverses = true
            move.repeatCount = .infinity
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            haze.add(move, forKey: "cloud")
        }

        private func glint(on path: CGPath, seconds: Double, phase: Double) {
            let spot = light(.white, width: 39, height: 39)
            spot.colors = [
                NSColor.white.cgColor, NSColor.cyan.withAlphaComponent(0.32).cgColor,
                NSColor.cyan.withAlphaComponent(0).cgColor,
            ]
            spot.locations = [0, 0.22, 1]
            spot.opacity = 0
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            move.calculationMode = .paced
            move.duration = seconds
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.keyTimes = [0, 0.15, 0.48, 0.80, 1]
            fade.values = [0, 0.04, 0.32, 0.14, 0]
            fade.duration = seconds
            let trail = CAAnimationGroup()
            trail.animations = [move, fade]
            trail.timeOffset = phase
            trail.duration = seconds + 5
            trail.repeatCount = .infinity
            spot.add(trail, forKey: "ring")
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Match the trailing, aspect-fill placement used by HomeScreen.
            let scale = max(bounds.width / art.width, bounds.height / art.height)
            glow.position = CGPoint(
                x: bounds.width - scale * art.width, y: (bounds.height - scale * art.height) / 2)
            glow.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            for (i, star) in stars.enumerated() {
                let d = CGFloat(1 + (i * 7) % 3) * bounds.width / 1600
                let x = CGFloat((347 * i + 7) % 1013) / 1013
                let y = 0.28 + 0.72 * CGFloat((573 * i * i + 31) % 1087) / 1087
                star.frame = CGRect(x: x * bounds.width, y: y * bounds.height, width: d, height: d)
                star.cornerRadius = d / 2
            }
            CATransaction.commit()
        }
    }
}
