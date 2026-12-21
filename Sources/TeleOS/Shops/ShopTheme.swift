import CartridgeKit
import SwiftUI

/// Never place dark text on a dark scrim. Keep the curator's hue, lifting
/// a dark choice toward white only as far as the native controls require.
struct ShopPalette {
    struct RGB {
        let r: Double
        let g: Double
        let b: Double

        init(_ hex: String?, fallback: Int, minimum: Double) {
            let value =
                hex.flatMap { text in
                    text.first == "#" && text.count == 7 ? Int(text.dropFirst(), radix: 16) : nil
                } ?? fallback
            let red = Double((value >> 16) & 255) / 255
            let green = Double((value >> 8) & 255) / 255
            let blue = Double(value & 255) / 255
            var lift = 0.0
            var result: Self
            repeat {
                result = Self(red + lift * (1 - red), green + lift * (1 - green), blue + lift * (1 - blue))
                lift = min(1, lift + 0.05)
            } while result.luminance < minimum && lift < 1
            self = result
        }

        private init(_ red: Double, _ green: Double, _ blue: Double) {
            r = red
            g = green
            b = blue
        }
        var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
    }

    let accent: RGB
    let text: RGB
    init(_ theme: ShopCatalog.Theme?, highContrast: Bool) {
        accent = RGB(theme?.accentColor, fallback: 0x70F5DE, minimum: highContrast ? 0.80 : 0.62)
        text = RGB(highContrast ? nil : theme?.textColor, fallback: 0xF6FAFF, minimum: 0.82)
    }
}

/// Only light is animated. Geometry uses the center aspect-fill crop of the
/// bundled ringed planet. A new curator background never inherits these
/// lights at positions that may no longer correspond to the artwork.
struct GalleryLights: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Lights() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Lights: NSView {
        private let scene = CALayer()
        private let size = CGSize(width: 1672, height: 941)
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            scene.anchorPoint = .zero
            scene.bounds = CGRect(origin: .zero, size: size)
            layer?.addSublayer(scene)
            let sea = NSColor(srgbRed: 0.23, green: 1, blue: 0.91, alpha: 1)
            let gold = NSColor(srgbRed: 1, green: 0.79, blue: 0.57, alpha: 1)
            let lilac = NSColor(srgbRed: 0.86, green: 0.79, blue: 1, alpha: 1)
            // Short highlights drift along the lit side of the rings. Each
            // segment of the aurora follows the horizon at a different rate.
            pulse(1195, 220, 88, 88, gold, seconds: 6.2, strength: 0.21)
            pulse(1188, 378, 142, 18, gold, seconds: 4.7, strength: 0.34, angle: 0.20, drift: 34)
            pulse(1430, 307, 136, 11, lilac, seconds: 6.5, strength: 0.23, angle: 0.36, drift: 42)
            pulse(990, 663, 310, 54, sea, seconds: 8.1, strength: 0.17, angle: 0.41, drift: 30)
            pulse(1206, 594, 292, 38, sea, seconds: 6.9, strength: 0.21, angle: 0.27, drift: 26)
            pulse(1421, 533, 300, 54, sea, seconds: 9.3, strength: 0.25, angle: 0.30, drift: 35)
            pulse(1576, 502, 230, 28, sea, seconds: 5.9, strength: 0.18, angle: 0.2, drift: 18)
            for (i, star) in [
                (695, 73), (1649, 107), (318, 151), (822, 206), (240, 64), (932, 203), (765, 503),
                (613, 210), (1116, 33), (902, 120), (441, 182), (831, 75), (308, 462), (62, 51),
                (496, 590), (61, 261), (347, 296), (1010, 106), (450, 40), (804, 413),
            ].enumerated() {
                pulse(
                    star.0, star.1, i % 3 == 1 ? 8 : 5, 5, .white, seconds: 2.8 + Double(i % 7) * 0.56,
                    strength: 0.65)
            }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func pulse(
            _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ tint: NSColor,
            seconds: Double, strength: Float, angle: CGFloat = 0, drift: CGFloat = 0
        ) {
            let glow = CAGradientLayer()
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            glow.colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor]
            glow.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            glow.position = CGPoint(x: CGFloat(x), y: size.height - CGFloat(y))
            glow.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            glow.opacity = 0.08
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 0.04
            breathe.toValue = strength
            breathe.duration = seconds
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breathe.timeOffset = Double(x % 17)
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            glow.add(breathe, forKey: "glow")
            if drift > 0 {
                let motion = CABasicAnimation(keyPath: "position")
                let dx = drift * cos(angle)
                let dy = drift * sin(angle)
                motion.fromValue = CGPoint(x: glow.position.x - dx, y: glow.position.y - dy)
                motion.toValue = CGPoint(x: glow.position.x + dx, y: glow.position.y + dy)
                motion.duration = seconds * 1.65
                motion.timingFunction = breathe.timingFunction
                motion.timeOffset = Double(y % 13)
                motion.autoreverses = true
                motion.repeatCount = .infinity
                glow.add(motion, forKey: "drift")
            }
            scene.addSublayer(glow)
        }

        override func layout() {
            super.layout()
            let scale = max(bounds.width / size.width, bounds.height / size.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scene.position = CGPoint(
                x: (bounds.width - size.width * scale) / 2, y: (bounds.height - size.height * scale) / 2)
            scene.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            CATransaction.commit()
        }
    }
}
